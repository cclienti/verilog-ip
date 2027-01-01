// SPDX-License-Identifier: CERN-OHL-P-2.0
// Copyright (c) 2026 Christophe Clienti
//
// This source describes Open Hardware and is licensed under the CERN-OHL-P v2.
// You may redistribute and modify this file under the terms of the CERN-OHL-P v2
// (https://ohwr.org/cern_ohl_p_v2.txt).
//
// This source is distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY, INCLUDING
// OF MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A PARTICULAR PURPOSE.
// Please see the CERN-OHL-P v2 for applicable conditions.


//-----------------------------------------------------------------------------
// Title         : AXI Stream Ethernet FCS Checker Testbench, 64-bit stream
//-----------------------------------------------------------------------------
// Description :
// Testbench of axi_stream_eth_fcs_check_64b against a byte model. Frames
// of every length from 1 to 160 bytes, FCS included, then random
// lengths, under random tvalid gaps and random backpressure; the lanes
// past the last one held carry random bytes. The FCS is a CRC-32
// computed bit by bit in the bench. Past the sweep, one frame in four is
// damaged -- one bit flipped anywhere, FCS included -- and one in eight
// carries tuser on a random beat.
//
// Every output frame must be the input without its last four bytes,
// byte for byte, damaged or not; tuser must come with tlast on exactly
// the damaged and the flagged frames; every beat but the last must be
// full and the last must hold a run of lanes from lane 0. A frame of
// four bytes or fewer must produce nothing, and not disturb the next.

`timescale 1 ns / 100 ps

module axi_stream_eth_fcs_check_64b_tb;

    localparam int NB_FRAMES = 1500;
    localparam int MAX_BYTES = 256; // per frame, FCS included

    integer errors = 0;

    //----------------------------------------------------------------
    // Clock and reset generation
    //----------------------------------------------------------------
    logic clock;
    logic sreset;

    initial begin
        clock       = 0;
        sreset      = 1;
        #40 sreset  = 0;
    end

    always
        #10 clock = !clock;

    // Bit-serial reference, one byte, LSB first
    function automatic logic [31:0] crc_byte(input logic [31:0] crc, input logic [7:0] b);
        logic [31:0] c;
        c = crc;
        for (int i = 0; i < 8; i++) begin
            c = (c[0] ^ b[i]) ? (c >> 1) ^ 32'hEDB88320 : c >> 1;
        end
        return c;
    endfunction

    //----------------------------------------------------------------
    // DUT
    //----------------------------------------------------------------
    logic [63:0] s_tdata;
    logic [7:0]  s_tkeep;
    logic        s_tuser;
    logic        s_tvalid;
    logic        s_tlast;
    logic        s_tready;
    logic [63:0] m_tdata;
    logic [7:0]  m_tkeep;
    logic        m_tuser;
    logic        m_tvalid;
    logic        m_tlast;
    logic        m_tready;
    logic        ready_always;

    axi_stream_eth_fcs_check_64b
    axi_stream_eth_fcs_check_64b_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .s_axi_tdata  (s_tdata),
        .s_axi_tkeep  (s_tkeep),
        .s_axi_tuser  (s_tuser),
        .s_axi_tvalid (s_tvalid),
        .s_axi_tlast  (s_tlast),
        .s_axi_tready (s_tready),
        .m_axi_tdata  (m_tdata),
        .m_axi_tkeep  (m_tkeep),
        .m_axi_tuser  (m_tuser),
        .m_axi_tvalid (m_tvalid),
        .m_axi_tlast  (m_tlast),
        .m_axi_tready (m_tready)
    );

    always_ff @(posedge clock) begin
        if (sreset) m_tready <= 1'b0;
        else        m_tready <= ready_always || $urandom_range(0, 3) != 0;
    end

    //----------------------------------------------------------------
    // Model: the frames expected out, in order
    //----------------------------------------------------------------
    logic [7:0] exp_byte [0:NB_FRAMES*MAX_BYTES-1];
    integer     exp_len [0:NB_FRAMES-1];
    logic       exp_bad [0:NB_FRAMES-1];
    integer     expected = 0;
    integer     nb_bad = 0;
    integer     nb_runts = 0;

    //----------------------------------------------------------------
    // Driver
    //----------------------------------------------------------------
    // A frame of total bytes, FCS included when it has room for one.
    // flip >= 0 inverts that bit of the frame; flag >= 0 raises tuser
    // on that beat; gaps allows tvalid to drop between beats.
    task automatic send_frame(input integer total, input integer flip, input integer flag,
                              input logic gaps);
        logic [7:0]  frame [0:MAX_BYTES-1];
        logic [31:0] c;
        integer      nbeats;
        integer      held;
        logic [63:0] data;
        logic [7:0]  keep;

        c = 32'hFFFFFFFF;
        for (int i = 0; i < total; i++) begin
            if (total > 4 && i >= total - 4) begin
                frame[i] = c[8*(i - (total - 4)) +: 8];
            end
            else begin
                frame[i] = 8'($urandom);
                c = crc_byte(c, frame[i]);
                if (i == total - 5) c = ~c;
            end
        end
        if (flip >= 0) frame[flip / 8][flip % 8] = !frame[flip / 8][flip % 8];

        if (total > 4) begin
            for (int i = 0; i < total - 4; i++) begin
                exp_byte[expected*MAX_BYTES + i] = frame[i];
            end
            exp_len[expected] = total - 4;
            exp_bad[expected] = flip >= 0 || flag >= 0;
            if (flip >= 0 || flag >= 0) nb_bad = nb_bad + 1;
            expected = expected + 1;
        end
        else begin
            nb_runts = nb_runts + 1;
        end

        nbeats = (total + 7) / 8;
        for (int k = 0; k < nbeats; k++) begin
            held = (k == nbeats-1) ? total - 8*k : 8;
            data = {$urandom, $urandom};
            keep = '0;
            for (int l = 0; l < held; l++) begin
                data[8*l +: 8] = frame[8*k + l];
                keep[l]        = 1'b1;
            end
            // Presented mid-cycle with blocking assignments, tready
            // sampled right after: it follows m_axi_tready, which moves
            // on the edge, and simulators disagree on which side of a
            // posedge a resumed process reads
            @(negedge clock);
            while (gaps && $urandom_range(0, 3) == 0) begin
                s_tvalid = 1'b0;
                @(negedge clock);
            end
            s_tvalid = 1'b1;
            s_tdata  = data;
            // tkeep is read on the last beat only
            s_tkeep  = (k == nbeats-1) ? keep : 8'($urandom);
            s_tlast  = k == nbeats-1;
            s_tuser  = k == flag;
            #1;
            while (s_tready !== 1'b1) begin
                @(negedge clock);
                #1;
            end
            @(posedge clock);
        end
        s_tvalid <= 1'b0;
        s_tlast  <= 1'b0;
        s_tuser  <= 1'b0;
    endtask

    //----------------------------------------------------------------
    // Monitor
    //----------------------------------------------------------------
    logic [7:0] got_byte [0:MAX_BYTES+15];
    integer     got_len = 0;
    integer     checked = 0;
    logic       keep_ok;

    always @(posedge clock) begin
        if (sreset === 1'b0 && m_tvalid === 1'b1 && m_tready === 1'b1) begin
            // A run of lanes from lane 0, all of them before the end
            keep_ok = m_tkeep[0];
            for (int l = 1; l < 8; l++) begin
                if (m_tkeep[l] && !m_tkeep[l-1]) keep_ok = 1'b0;
            end
            if (!m_tlast && m_tkeep !== 8'hFF) keep_ok = 1'b0;
            if (!keep_ok) begin
                errors = errors + 1;
                $error("frame %0d: tkeep %02x, last %b", checked, m_tkeep, m_tlast);
            end
            if (m_tuser === 1'b1 && m_tlast !== 1'b1) begin
                errors = errors + 1;
                $error("frame %0d: tuser without tlast", checked);
            end
            for (int l = 0; l < 8; l++) begin
                if (m_tkeep[l] && got_len < MAX_BYTES + 16) begin
                    got_byte[got_len] = m_tdata[8*l +: 8];
                    got_len = got_len + 1;
                end
            end

            if (m_tlast === 1'b1) begin
                if (checked >= expected) begin
                    errors = errors + 1;
                    $error("frame %0d was never sent", checked);
                end
                else begin
                    if (got_len != exp_len[checked]) begin
                        errors = errors + 1;
                        $error("frame %0d: %0d bytes, expected %0d",
                               checked, got_len, exp_len[checked]);
                    end
                    else begin
                        for (int i = 0; i < got_len; i++) begin
                            if (got_byte[i] !== exp_byte[checked*MAX_BYTES + i]) begin
                                errors = errors + 1;
                                $error("frame %0d byte %0d of %0d: %02x, expected %02x",
                                       checked, i, got_len, got_byte[i],
                                       exp_byte[checked*MAX_BYTES + i]);
                            end
                        end
                    end
                    if (m_tuser !== exp_bad[checked]) begin
                        errors = errors + 1;
                        $error("frame %0d of %0d bytes: tuser %b, expected %b",
                               checked, got_len, m_tuser, exp_bad[checked]);
                    end
                end
                checked = checked + 1;
                got_len = 0;
            end
        end
    end

    //----------------------------------------------------------------
    // Sequence
    //----------------------------------------------------------------
    initial begin : sequence_blk
        integer total;
        integer flip;
        integer flag;

        s_tvalid = 1'b0; s_tdata = '0; s_tkeep = '0; s_tlast = 1'b0; s_tuser = 1'b0;
        ready_always = 1'b0;
        wait (sreset === 1'b0);
        @(posedge clock);

        for (int f = 0; f < NB_FRAMES; f++) begin
            // A line-rate source: no gap, no backpressure, frames back
            // to back -- what a MAC receiver does
            ready_always = f >= 400 && f < 700;

            if (f < 160) begin
                send_frame(f + 1, -1, -1, 1'b1);
            end
            else begin
                total = $urandom_range(0, 15) == 0 ? $urandom_range(1, 4) : $urandom_range(5, 200);
                flip  = -1;
                flag  = -1;
                if ($urandom_range(0, 3) == 0) flip = $urandom_range(0, 8*total - 1);
                if ($urandom_range(0, 7) == 0) flag = $urandom_range(0, (total + 7) / 8 - 1);
                send_frame(total, flip, flag, !ready_always);
            end
        end

        repeat (200) @(posedge clock);
        if (checked != expected) begin
            errors = errors + 1;
            $error("%0d of %0d frames came out", checked, expected);
        end
        // The sequence must have exercised both verdicts and the runts
        if (nb_bad < 100 || expected - nb_bad < 100 || nb_runts < 20) begin
            errors = errors + 1;
            $error("thin coverage: %0d bad, %0d good, %0d runts",
                   nb_bad, expected - nb_bad, nb_runts);
        end

        if (errors == 0)
          $display("axi_stream_eth_fcs_check_64b_tb: ALL TESTS PASSED");
        else
          $display("axi_stream_eth_fcs_check_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // Watchdog: a lost beat parks the driver forever
    initial begin
        #20000000;
        errors = errors + 1;
        $error("watchdog: %0d of %0d frames checked", checked, expected);
        $display("axi_stream_eth_fcs_check_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

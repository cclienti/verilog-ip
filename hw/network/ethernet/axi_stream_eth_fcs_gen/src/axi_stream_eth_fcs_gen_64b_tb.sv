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
// Title         : AXI Stream Ethernet FCS Generator Testbench, 64-bit stream
//-----------------------------------------------------------------------------
// Description :
// Testbench of axi_stream_eth_fcs_gen_64b against a byte model. Four
// instances sweep MIN_FRAME_BYTES: 60 (the padded frame ends on a full
// beat), 0 (no padding), 64 (the pad beat is full, its FCS always in a
// beat of its own) and 13 (a pad beat of five lanes). Each takes every
// frame length from 1 to 150 bytes, then random lengths, under random
// tvalid gaps and random backpressure; the lanes past the last one held
// carry random bytes. The model pads the frame with zeros and appends a
// CRC-32 computed bit by bit in the bench. Every output frame is
// compared byte for byte, every beat but the last must be full, and the
// last must hold a run of lanes from lane 0.
//
// One frame in eight is aborted by tuser on a random beat: it must come
// out as it went in, without padding or FCS, tuser on that same beat,
// and leave the next frame untouched.

`timescale 1 ns / 100 ps

module axi_stream_eth_fcs_gen_64b_tb;

    localparam int NB_FRAMES = 500;
    localparam int MAX_BYTES = 256; // per frame, FCS and padding included

    integer errors = 0;
    integer done = 0;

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

    genvar g;
    generate
        for (g = 0; g < 4; g++) begin : gen_cfg
            localparam int MIN = (g == 0) ? 60 : (g == 1) ? 0 : (g == 2) ? 64 : 13;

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

            axi_stream_eth_fcs_gen_64b
            #(
                .MIN_FRAME_BYTES (MIN)
            )
            dut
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
                else        m_tready <= $urandom_range(0, 3) != 0;
            end

            //--------------------------------------------------------
            // Model: expected bytes and abort beat of every frame
            //--------------------------------------------------------
            logic [7:0] exp_byte [0:NB_FRAMES*MAX_BYTES-1];
            integer     exp_len [0:NB_FRAMES-1];
            integer     exp_abort [0:NB_FRAMES-1]; // beat carrying tuser, -1 for none
            integer     sent = 0;

            //--------------------------------------------------------
            // Driver
            //--------------------------------------------------------
            task automatic send_frame(input integer len, input integer abort_beat);
                logic [31:0] c;
                integer      n;
                integer      nbeats;
                integer      held;
                logic [7:0]  b;
                logic [63:0] data;
                logic [7:0]  keep;

                // The input bytes, then padding and FCS unless aborted
                c = 32'hFFFFFFFF;
                n = 0;
                for (int i = 0; i < len; i++) begin
                    b = 8'($urandom);
                    exp_byte[sent*MAX_BYTES + n] = b;
                    c = crc_byte(c, b);
                    n = n + 1;
                end
                if (abort_beat < 0) begin
                    while (n < MIN) begin
                        exp_byte[sent*MAX_BYTES + n] = 8'h00;
                        c = crc_byte(c, 8'h00);
                        n = n + 1;
                    end
                    c = ~c;
                    for (int i = 0; i < 4; i++) begin
                        exp_byte[sent*MAX_BYTES + n] = c[8*i +: 8];
                        n = n + 1;
                    end
                end
                exp_len[sent]   = n;
                exp_abort[sent] = abort_beat;

                nbeats = (len + 7) / 8;
                for (int k = 0; k < nbeats; k++) begin
                    held = (k == nbeats-1) ? len - 8*k : 8;
                    data = {$urandom, $urandom};
                    keep = '0;
                    for (int l = 0; l < held; l++) begin
                        data[8*l +: 8] = exp_byte[sent*MAX_BYTES + 8*k + l];
                        keep[l]        = 1'b1;
                    end
                    // Presented mid-cycle with blocking assignments, tready
                    // sampled right after: it follows m_axi_tready, which moves
                    // on the edge, and simulators disagree on which side of a
                    // posedge a resumed process reads
                    @(negedge clock);
                    while ($urandom_range(0, 3) == 0) begin
                        s_tvalid = 1'b0;
                        @(negedge clock);
                    end
                    s_tvalid = 1'b1;
                    s_tdata  = data;
                    // tkeep is read on the last beat only
                    s_tkeep  = (k == nbeats-1) ? keep : 8'($urandom);
                    s_tlast  = k == nbeats-1;
                    s_tuser  = k == abort_beat;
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
                sent = sent + 1;
            endtask

            //--------------------------------------------------------
            // Monitor
            //--------------------------------------------------------
            logic [7:0] got_byte [0:MAX_BYTES+15];
            integer     got_len = 0;
            integer     got_beat = 0;
            integer     got_abort = -1;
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
                        $error("min %0d frame %0d beat %0d: tkeep %02x, last %b",
                               MIN, checked, got_beat, m_tkeep, m_tlast);
                    end
                    for (int l = 0; l < 8; l++) begin
                        if (m_tkeep[l] && got_len < MAX_BYTES + 16) begin
                            got_byte[got_len] = m_tdata[8*l +: 8];
                            got_len = got_len + 1;
                        end
                    end
                    if (m_tuser === 1'b1 && got_abort < 0) got_abort = got_beat;
                    if (m_tuser === 1'b1 && got_abort != got_beat) begin
                        errors = errors + 1;
                        $error("min %0d frame %0d: tuser again on beat %0d", MIN, checked, got_beat);
                    end
                    got_beat = got_beat + 1;

                    if (m_tlast === 1'b1) begin
                        if (checked >= sent) begin
                            errors = errors + 1;
                            $error("min %0d: frame %0d was never sent", MIN, checked);
                        end
                        else begin
                            if (got_len != exp_len[checked]) begin
                                errors = errors + 1;
                                $error("min %0d frame %0d: %0d bytes, expected %0d",
                                       MIN, checked, got_len, exp_len[checked]);
                            end
                            else begin
                                for (int i = 0; i < got_len; i++) begin
                                    if (got_byte[i] !== exp_byte[checked*MAX_BYTES + i]) begin
                                        errors = errors + 1;
                                        $error("min %0d frame %0d byte %0d of %0d: %02x, expected %02x",
                                               MIN, checked, i, got_len, got_byte[i],
                                               exp_byte[checked*MAX_BYTES + i]);
                                    end
                                end
                            end
                            if (got_abort != exp_abort[checked]) begin
                                errors = errors + 1;
                                $error("min %0d frame %0d: tuser on beat %0d, expected %0d",
                                       MIN, checked, got_abort, exp_abort[checked]);
                            end
                        end
                        checked   = checked + 1;
                        got_len   = 0;
                        got_beat  = 0;
                        got_abort = -1;
                    end
                end
            end

            //--------------------------------------------------------
            // Sequence
            //--------------------------------------------------------
            initial begin : sequence_blk
                integer len;
                s_tvalid = 1'b0; s_tdata = '0; s_tkeep = '0; s_tlast = 1'b0; s_tuser = 1'b0;
                wait (sreset === 1'b0);
                @(posedge clock);

                for (int f = 0; f < NB_FRAMES; f++) begin
                    len = f < 150 ? f + 1 : $urandom_range(1, 200);
                    // Past the sweep, one frame in eight is aborted
                    if (f >= 150 && $urandom_range(0, 7) == 0)
                        send_frame(len, $urandom_range(0, (len + 7) / 8 - 1));
                    else
                        send_frame(len, -1);
                end

                repeat (200) @(posedge clock);
                if (checked != NB_FRAMES) begin
                    errors = errors + 1;
                    $error("min %0d: %0d of %0d frames came out", MIN, checked, NB_FRAMES);
                end
                done = done + 1;
            end
        end
    endgenerate

    initial begin
        wait (done == 4);
        if (errors == 0)
          $display("axi_stream_eth_fcs_gen_64b_tb: ALL TESTS PASSED");
        else
          $display("axi_stream_eth_fcs_gen_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // Watchdog: a lost beat parks a driver forever
    initial begin
        #20000000;
        errors = errors + 1;
        $error("watchdog: %0d of 4 sequences finished", done);
        $display("axi_stream_eth_fcs_gen_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

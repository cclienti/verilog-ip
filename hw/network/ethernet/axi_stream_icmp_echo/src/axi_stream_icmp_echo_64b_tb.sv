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
// Title         : AXI Stream ICMP Echo Responder Testbench, 64-bit stream
//-----------------------------------------------------------------------------
// Description :
// Testbench of axi_stream_icmp_echo_64b against a byte model. Two
// instances cover LOG2_DEPTH: the default buffer and one of 8 beats, 64
// bytes, which random lengths overflow. Each takes echo requests of
// every length from 8 to 64 bytes -- every lane of the last beat, the
// exact buffer fit of the small one included -- then random ones under
// random tvalid gaps and random backpressure, the side-bands held for
// the frame and the identity right on the first beat only.
//
// Every valid request must come back as one Ethernet frame, byte for
// byte: swapped addresses, TTL 64 and DF, an IP header checksum and an
// ICMP checksum both computed from scratch by the model, identifier,
// sequence and data echoed. Every beat but the last must be full, the
// last a run of lanes from lane 0, tuser low. One request in three is
// spoiled -- another type, a code, another destination than local_ip,
// broadcast included, a length under 8 or over the buffer, tuser on a
// random beat, or a count one byte or one beat off s_length -- and
// must produce nothing, the next request still answered. A few
// requests use addresses chosen so that the IP header sum reaches its
// top bit, or folds with a carry.

`timescale 1 ns / 100 ps

module axi_stream_icmp_echo_64b_tb;

    localparam logic [47:0] LOCAL_MAC = 48'h02_12_34_56_78_9A;
    localparam logic [31:0] LOCAL_IP  = 32'hC0_A8_01_2A;

    localparam int NB_FRAMES = 1500;
    localparam int MAX_BYTES = 256; // per reply frame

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

    // Internet checksum of nbytes bytes of a buffer from start, byte i
    // on bit slice [8*i +: 8]
    function automatic logic [15:0] inet_csum(input logic [8*MAX_BYTES-1:0] buffer,
                                              input integer start, input integer nbytes);
        logic [31:0] sum;
        sum = 0;
        for (int i = 0; i < nbytes; i += 2) begin
            sum = sum + {16'h0, buffer[8*(start + i) +: 8],
                         (i + 1 < nbytes) ? buffer[8*(start + i + 1) +: 8] : 8'h00};
        end
        sum = (sum & 32'hFFFF) + (sum >> 16);
        sum = (sum & 32'hFFFF) + (sum >> 16);
        return ~sum[15:0];
    endfunction

    genvar g;
    generate
        for (g = 0; g < 2; g++) begin : gen_cfg
            localparam int LOG2_DEPTH = (g == 0) ? 8 : 3;
            localparam int CAPACITY   = 8 * (1 << LOG2_DEPTH); // bytes

            logic [47:0] local_mac;
            logic [31:0] local_ip;
            logic [63:0] s_tdata;
            logic [7:0]  s_tkeep;
            logic        s_tuser;
            logic        s_tvalid;
            logic        s_tlast;
            logic        s_tready;
            logic [31:0] s_src_ip;
            logic [31:0] s_dst_ip;
            logic [15:0] s_length;
            logic [47:0] s_src_mac;
            logic [63:0] m_tdata;
            logic [7:0]  m_tkeep;
            logic        m_tuser;
            logic        m_tvalid;
            logic        m_tlast;
            logic        m_tready;

            axi_stream_icmp_echo_64b
            #(
                .LOG2_DEPTH (LOG2_DEPTH)
            )
            dut
            (
                .clock        (clock),
                .sreset       (sreset),
                .local_mac    (local_mac),
                .local_ip     (local_ip),
                .s_axi_tdata  (s_tdata),
                .s_axi_tkeep  (s_tkeep),
                .s_axi_tuser  (s_tuser),
                .s_axi_tvalid (s_tvalid),
                .s_axi_tlast  (s_tlast),
                .s_axi_tready (s_tready),
                .s_src_ip     (s_src_ip),
                .s_dst_ip     (s_dst_ip),
                .s_length     (s_length),
                .s_src_mac    (s_src_mac),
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
            // Model: the replies expected, in order
            //--------------------------------------------------------
            logic [7:0] exp_byte [0:NB_FRAMES*MAX_BYTES-1];
            integer     exp_len [0:NB_FRAMES-1];
            integer     expected = 0;
            integer     nb_silent = 0;

            //--------------------------------------------------------
            // Driver
            //--------------------------------------------------------
            // An echo message announced as len bytes. spoil: 0 none,
            // 1 type, 2 code, 3 destination, 4 tuser on a random beat,
            // 5 one byte short of len, 6 one byte over, 7 a beat short,
            // 8 a beat over. Lengths under 8 or over the buffer are
            // silent on their own. wide: 1 picks a requester address
            // that makes the IP header sum fold with a carry, 2 a local
            // and a requester address that take the sum to its top bit.
            task automatic send_request(input integer len, input integer spoil,
                                        input integer wide);
                // Byte i on bit slice [8*i +: 8]
                logic [8*MAX_BYTES-1:0] msg;
                logic [8*MAX_BYTES-1:0] rep;
                logic [47:0] req_mac;
                logic [31:0] req_ip;
                logic [31:0] dst_ip;
                logic [31:0] my_ip;
                logic [15:0] c;
                integer      actual;
                integer      nbeats;
                integer      held;
                integer      user_beat;
                logic [63:0] data;
                logic [7:0]  keep;

                req_mac = {16'($urandom), $urandom};
                req_ip  = $urandom;
                my_ip   = LOCAL_IP;
                if (wide == 1) begin
                    // The other halfwords sum to a multiple of 0x10000
                    // with the low one, 0xFFFF on top of it
                    c      = 16'h4500 + 16'(20 + len) + 16'h4000 + 16'h4001
                             + LOCAL_IP[31:16] + LOCAL_IP[15:0];
                    req_ip = {16'hFFFF, -c};
                end
                if (wide == 2) begin
                    my_ip  = 32'hFFFE_FFFD;
                    req_ip = 32'hFFFF_FFFC;
                end
                dst_ip  = my_ip;
                if (spoil == 3) dst_ip = $urandom_range(0, 1) == 0 ? 32'hFFFF_FFFF : my_ip ^ 32'h1;

                // The request, with a checksum that verifies
                for (int i = 0; i < len + 8; i++) msg[8*(i) +: 8] = 8'($urandom);
                msg[8*(0) +: 8] = spoil == 1 ? ($urandom_range(0, 1) == 0 ? 8'h00 : 8'h0D) : 8'h08;
                msg[8*(1) +: 8] = spoil == 2 ? 8'($urandom_range(1, 255)) : 8'h00;
                msg[8*(2) +: 8] = 8'h00;
                msg[8*(3) +: 8] = 8'h00;
                if (len >= 4) begin
                    c = inet_csum(msg, 0, len);
                    msg[8*(2) +: 8] = c[15:8];
                    msg[8*(3) +: 8] = c[7:0];
                end

                if (spoil == 0 && len >= 8 && len <= CAPACITY) begin
                    // The reply: Ethernet, IPv4, then the message as type 0
                    for (int i = 0; i < 6; i++) begin
                        rep[8*(i) +: 8]     = req_mac[8*(5-i) +: 8];
                        rep[8*(6 + i) +: 8] = LOCAL_MAC[8*(5-i) +: 8];
                    end
                    rep[8*(12) +: 8] = 8'h08; rep[8*(13) +: 8] = 8'h00;
                    rep[8*(14) +: 8] = 8'h45; rep[8*(15) +: 8] = 8'h00;
                    rep[8*(16) +: 8] = 8'((20 + len) >> 8); rep[8*(17) +: 8] = 8'(20 + len);
                    rep[8*(18) +: 8] = 8'h00; rep[8*(19) +: 8] = 8'h00;
                    rep[8*(20) +: 8] = 8'h40; rep[8*(21) +: 8] = 8'h00;
                    rep[8*(22) +: 8] = 8'd64; rep[8*(23) +: 8] = 8'h01;
                    rep[8*(24) +: 8] = 8'h00; rep[8*(25) +: 8] = 8'h00;
                    for (int i = 0; i < 4; i++) begin
                        rep[8*(26 + i) +: 8] = my_ip[8*(3-i) +: 8];
                        rep[8*(30 + i) +: 8] = req_ip[8*(3-i) +: 8];
                    end
                    c = inet_csum(rep, 14, 20);
                    rep[8*(24) +: 8] = c[15:8]; rep[8*(25) +: 8] = c[7:0];
                    for (int i = 0; i < len; i++) rep[8*(34 + i) +: 8] = msg[8*(i) +: 8];
                    rep[8*(34) +: 8] = 8'h00;
                    rep[8*(36) +: 8] = 8'h00; rep[8*(37) +: 8] = 8'h00;
                    c = inet_csum(rep, 34, len);
                    rep[8*(36) +: 8] = c[15:8]; rep[8*(37) +: 8] = c[7:0];

                    for (int i = 0; i < 34 + len; i++) exp_byte[expected*MAX_BYTES + i] = rep[8*(i) +: 8];
                    exp_len[expected] = 34 + len;
                    expected = expected + 1;
                end
                else begin
                    nb_silent = nb_silent + 1;
                end

                actual = len;
                if (spoil == 5) actual = len - 1;
                if (spoil == 6) actual = len + 1;
                if (spoil == 7) actual = len - 8;
                if (spoil == 8) actual = len + 8;
                nbeats    = (actual + 7) / 8;
                user_beat = spoil == 4 ? $urandom_range(0, nbeats - 1) : -1;

                for (int k = 0; k < nbeats; k++) begin
                    held = (k == nbeats-1) ? actual - 8*k : 8;
                    data = {$urandom, $urandom};
                    keep = '0;
                    for (int l = 0; l < held; l++) begin
                        data[8*l +: 8] = msg[8*(8*k + l) +: 8];
                        keep[l]        = 1'b1;
                    end
                    // Presented mid-cycle with blocking assignments, tready
                    // sampled right after: simulators disagree on which side
                    // of a posedge a resumed process reads
                    @(negedge clock);
                    while ($urandom_range(0, 3) == 0) begin
                        s_tvalid = 1'b0;
                        @(negedge clock);
                    end
                    s_tvalid  = 1'b1;
                    s_tdata   = data;
                    // tkeep is read on the last beat only
                    s_tkeep   = (k == nbeats-1) ? keep : 8'($urandom);
                    s_tlast   = k == nbeats-1;
                    s_tuser   = k == user_beat;
                    // The side-bands hold for the frame, the identity is
                    // read with the first beat
                    s_src_ip  = req_ip;
                    s_dst_ip  = dst_ip;
                    s_length  = 16'(len);
                    s_src_mac = req_mac;
                    local_mac = k == 0 ? LOCAL_MAC : {16'($urandom), $urandom};
                    local_ip  = k == 0 ? my_ip : $urandom;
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

            //--------------------------------------------------------
            // Monitor
            //--------------------------------------------------------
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
                        $error("cfg %0d reply %0d: tkeep %02x, last %b", g, checked, m_tkeep, m_tlast);
                    end
                    if (m_tuser !== 1'b0) begin
                        errors = errors + 1;
                        $error("cfg %0d reply %0d: tuser raised", g, checked);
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
                            $error("cfg %0d: reply %0d to no request", g, checked);
                        end
                        else if (got_len != exp_len[checked]) begin
                            errors = errors + 1;
                            $error("cfg %0d reply %0d: %0d bytes, expected %0d",
                                   g, checked, got_len, exp_len[checked]);
                        end
                        else begin
                            for (int i = 0; i < got_len; i++) begin
                                if (got_byte[i] !== exp_byte[checked*MAX_BYTES + i]) begin
                                    errors = errors + 1;
                                    $error("cfg %0d reply %0d byte %0d of %0d: %02x, expected %02x",
                                           g, checked, i, got_len, got_byte[i],
                                           exp_byte[checked*MAX_BYTES + i]);
                                end
                            end
                        end
                        checked = checked + 1;
                        got_len = 0;
                    end
                end
            end

            //--------------------------------------------------------
            // Sequence
            //--------------------------------------------------------
            initial begin : sequence_blk
                integer len;
                integer spoil;

                s_tvalid = 1'b0; s_tdata = '0; s_tkeep = '0; s_tlast = 1'b0; s_tuser = 1'b0;
                s_src_ip = '0; s_dst_ip = '0; s_length = '0; s_src_mac = '0;
                local_mac = LOCAL_MAC; local_ip = LOCAL_IP;
                wait (sreset === 1'b0);
                @(posedge clock);

                for (int f = 0; f < NB_FRAMES; f++) begin
                    if (f < 57) begin
                        send_request(8 + f, 0, 0);
                    end
                    else if (f < 73) begin
                        // The carries of the IP header checksum
                        send_request(8 + 3 * (f - 57), 0, 1 + f % 2);
                    end
                    else begin
                        // Under 8 or over the small buffer now and then
                        case ($urandom_range(0, 15))
                            0:       len = $urandom_range(2, 7);
                            1:       len = $urandom_range(65, 72);
                            default: len = $urandom_range(8, g == 0 ? 200 : 80);
                        endcase
                        // A beat short needs a beat to lose
                        spoil = $urandom_range(0, 2) == 0 ? $urandom_range(1, 8) : 0;
                        if (spoil == 7 && len < 16) spoil = 5;
                        send_request(len, spoil, 0);
                    end
                    // The reply drains before the next request is taken,
                    // but not before it is offered
                end

                repeat (400) @(posedge clock);
                if (checked != expected) begin
                    errors = errors + 1;
                    $error("cfg %0d: %0d of %0d replies came out", g, checked, expected);
                end
                if (nb_silent < 300 || expected < 500) begin
                    errors = errors + 1;
                    $error("cfg %0d: thin coverage, %0d silent, %0d answered", g, nb_silent, expected);
                end
                done = done + 1;
            end
        end
    endgenerate

    initial begin
        wait (done == 2);
        if (errors == 0)
          $display("axi_stream_icmp_echo_64b_tb: ALL TESTS PASSED");
        else
          $display("axi_stream_icmp_echo_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // Watchdog: a lost beat parks a driver forever
    initial begin
        #100000000;
        errors = errors + 1;
        $error("watchdog: %0d of 2 sequences finished", done);
        $display("axi_stream_icmp_echo_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

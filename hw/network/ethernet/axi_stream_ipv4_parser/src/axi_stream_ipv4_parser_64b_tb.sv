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
// Title         : AXI Stream IPv4 Parser Testbench, 64-bit stream
//-----------------------------------------------------------------------------
// Description :
// Testbench of axi_stream_ipv4_parser_64b against a byte model. Two
// instances cover the parameters: ICMP only, and ICMP plus UDP. Each
// takes packets with every payload length from 0 to 40 bytes, without
// and with Ethernet padding behind total_length -- so every lane of
// the cut, in a beat built with the input and in a beat of the lanes
// held -- then random ones under random tvalid gaps and random
// backpressure.
//
// The model draws, per packet: a destination among the local address,
// limited broadcast and a foreign one; a protocol among ICMP, UDP and
// an unknown one; DF; and one defect in four among a wrong
// version/IHL, the MF bit, a fragment offset, a checksum off by one
// bit and tuser in one of the three header beats. local_ip is only
// right on the first beat. The payload must come out byte for byte from
// lane 0, cut at total_length, every beat but the last full; the
// select, both addresses, the protocol and the length are compared on
// every output beat, a defect showing as the discard code with the
// payload still flowing. One packet in ten is cut short of total_length
// and must end with tuser, its full beats still right, and a last sweep
// cuts every payload length up to 24 bytes after each of its bytes; one
// in ten carries tuser on its last beat, which must reach the last
// output beat. A packet with no payload byte -- total_length of 20, or
// the input ending with or inside the header -- must produce nothing.

`timescale 1 ns / 100 ps

module axi_stream_ipv4_parser_64b_tb;

    localparam logic [31:0] LOCAL_IP = 32'hC0_A8_01_2A;

    localparam int NB_FRAMES = 2500; // of the main sequence
    localparam int NB_SLOTS  = NB_FRAMES + 300;
    localparam int MAX_BYTES = 160; // payload bytes per packet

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

    genvar g;
    generate
        for (g = 0; g < 2; g++) begin : gen_cfg
            localparam int NB_PROTO = g + 1;
            localparam int SEL_W    = $clog2(NB_PROTO + 1);

            logic [31:0]       local_ip;
            logic [63:0]       s_tdata;
            logic [7:0]        s_tkeep;
            logic              s_tuser;
            logic              s_tvalid;
            logic              s_tlast;
            logic              s_tready;
            logic [63:0]       m_tdata;
            logic [7:0]        m_tkeep;
            logic              m_tuser;
            logic              m_tvalid;
            logic              m_tlast;
            logic              m_tready;
            logic [SEL_W-1:0]  m_sel;
            logic [31:0]       m_src_ip;
            logic [31:0]       m_dst_ip;
            logic [7:0]        m_protocol;
            logic [15:0]       m_length;

            axi_stream_ipv4_parser_64b
            #(
                .NB_PROTOCOLS (NB_PROTO),
                .PROTOCOLS    ((NB_PROTO*8)'(16'h11_01)) // UDP is entry 1, when there is one
            )
            dut
            (
                .clock        (clock),
                .sreset       (sreset),
                .local_ip     (local_ip),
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
                .m_axi_tready (m_tready),
                .m_sel        (m_sel),
                .m_src_ip     (m_src_ip),
                .m_dst_ip     (m_dst_ip),
                .m_protocol   (m_protocol),
                .m_length     (m_length)
            );

            always_ff @(posedge clock) begin
                if (sreset) m_tready <= 1'b0;
                else        m_tready <= $urandom_range(0, 3) != 0;
            end

            //--------------------------------------------------------
            // Model: the packets expected out, in order
            //--------------------------------------------------------
            logic [7:0]  exp_byte [0:NB_SLOTS*MAX_BYTES-1];
            integer      exp_len [0:NB_SLOTS-1];   // payload bytes declared
            logic        exp_cut [0:NB_SLOTS-1];   // ends short, with tuser
            logic        exp_user [0:NB_SLOTS-1];  // tuser on the last beat
            integer      exp_sel [0:NB_SLOTS-1];
            logic [31:0] exp_src [0:NB_SLOTS-1];
            logic [31:0] exp_dst [0:NB_SLOTS-1];
            logic [7:0]  exp_proto [0:NB_SLOTS-1];
            integer      expected = 0;
            integer      nb_none = 0;
            integer      nb_discard = 0;
            integer      nb_cut = 0;

            //--------------------------------------------------------
            // Driver
            //--------------------------------------------------------
            // A packet declaring pl payload bytes, followed by pad bytes
            // of padding, the whole cut to actual bytes when actual is
            // not negative. defect: 0 none, 1 version/IHL, 2 MF, 3
            // fragment offset, 4 checksum, 5 to 7 tuser in the first,
            // second or third beat. user_last raises tuser on the last
            // beat.
            task automatic send_packet(input integer pl, input integer pad, input integer actual,
                                       input logic [31:0] dst, input logic [7:0] proto,
                                       input integer defect, input logic user_last);
                logic [7:0]  pkt [0:MAX_BYTES+63];
                logic [31:0] src;
                logic [31:0] sum;
                integer      total;
                integer      nbeats;
                integer      held;
                integer      sel;
                integer      hdr_user;
                logic        good;
                logic [63:0] data;
                logic [7:0]  keep;

                src = $urandom;
                pkt[0]  = defect == 1 ? ($urandom_range(0, 1) == 0 ? 8'h46 : 8'h55) : 8'h45;
                pkt[1]  = 8'($urandom);
                pkt[2]  = 8'((20 + pl) >> 8);
                pkt[3]  = 8'(20 + pl);
                pkt[4]  = 8'($urandom);
                pkt[5]  = 8'($urandom);
                pkt[6]  = $urandom_range(0, 1) == 0 ? 8'h40 : 8'h00; // DF or not
                pkt[7]  = 8'h00;
                if (defect == 2) pkt[6] = pkt[6] | 8'h20;
                if (defect == 3) begin
                    if ($urandom_range(0, 1) == 0) pkt[6] = pkt[6] | 8'(1 << $urandom_range(0, 4));
                    else                           pkt[7] = 8'(1 << $urandom_range(0, 7));
                end
                pkt[8]  = 8'd64;
                pkt[9]  = proto;
                pkt[10] = 8'h00;
                pkt[11] = 8'h00;
                for (int i = 0; i < 4; i++) begin
                    pkt[12 + i] = src[8*(3-i) +: 8];
                    pkt[16 + i] = dst[8*(3-i) +: 8];
                end
                sum = 0;
                for (int i = 0; i < 20; i += 2) sum = sum + {16'h0, pkt[i], pkt[i+1]};
                sum = (sum & 32'hFFFF) + (sum >> 16);
                sum = (sum & 32'hFFFF) + (sum >> 16);
                sum = ~sum;
                if (defect == 4) sum = sum ^ (32'h1 << $urandom_range(0, 15));
                pkt[10] = sum[15:8];
                pkt[11] = sum[7:0];
                for (int i = 0; i < pl + pad; i++) pkt[20 + i] = 8'($urandom);

                total    = actual >= 0 ? actual : 20 + pl + pad;
                nbeats   = (total + 7) / 8;
                hdr_user = -1;
                if (defect >= 5) hdr_user = (defect - 5 < nbeats) ? defect - 5 : nbeats - 1;

                // Something comes out when a payload is declared and one
                // byte of it at least arrives
                if (pl > 0 && total > 20) begin
                    good = defect == 0 && (dst == LOCAL_IP || dst == 32'hFFFF_FFFF);
                    // tuser on the last beat is a header tuser when that
                    // beat is one of the first three
                    if (user_last && nbeats <= 3) good = 1'b0;
                    sel = NB_PROTO;
                    if (proto == 8'h01) sel = 0;
                    if (proto == 8'h11 && NB_PROTO == 2) sel = 1;
                    if (!good) sel = NB_PROTO;
                    if (sel == NB_PROTO) nb_discard = nb_discard + 1;

                    for (int i = 0; i < pl; i++) exp_byte[expected*MAX_BYTES + i] = pkt[20 + i];
                    exp_len[expected]   = pl;
                    exp_cut[expected]   = total < 20 + pl;
                    exp_user[expected]  = user_last || (hdr_user == nbeats - 1);
                    exp_sel[expected]   = sel;
                    exp_src[expected]   = src;
                    exp_dst[expected]   = dst;
                    exp_proto[expected] = proto;
                    if (total < 20 + pl) nb_cut = nb_cut + 1;
                    expected = expected + 1;
                end
                else begin
                    nb_none = nb_none + 1;
                end

                for (int k = 0; k < nbeats; k++) begin
                    held = (k == nbeats-1) ? total - 8*k : 8;
                    data = {$urandom, $urandom};
                    keep = '0;
                    for (int l = 0; l < held; l++) begin
                        data[8*l +: 8] = pkt[8*k + l];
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
                    s_tuser  = k == hdr_user || (user_last && k == nbeats-1);
                    // The identity is read with the first beat
                    local_ip = k == 0 ? LOCAL_IP : $urandom;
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
            logic [7:0] got_byte [0:MAX_BYTES+31];
            integer     got_len = 0;
            integer     got_full = 0;  // bytes of the beats before the last
            integer     checked = 0;
            integer     cmp_len;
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
                        $error("cfg %0d packet %0d: tkeep %02x, last %b", g, checked, m_tkeep, m_tlast);
                    end
                    if (!m_tlast) got_full = got_full + 8;
                    for (int l = 0; l < 8; l++) begin
                        if (m_tkeep[l] && got_len < MAX_BYTES + 32) begin
                            got_byte[got_len] = m_tdata[8*l +: 8];
                            got_len = got_len + 1;
                        end
                    end

                    if (checked >= expected) begin
                        errors = errors + 1;
                        $error("cfg %0d: a beat of packet %0d, never sent", g, checked);
                    end
                    else begin
                        // The side-band holds on every beat of the packet
                        if (32'(m_sel) != exp_sel[checked] || m_src_ip !== exp_src[checked]
                            || m_dst_ip !== exp_dst[checked] || m_protocol !== exp_proto[checked]
                            || m_length !== 16'(exp_len[checked])) begin
                            errors = errors + 1;
                            $error("cfg %0d packet %0d: sel %0d src %08x dst %08x proto %02x length %0d, expected %0d %08x %08x %02x %0d",
                                   g, checked, m_sel, m_src_ip, m_dst_ip, m_protocol, m_length,
                                   exp_sel[checked], exp_src[checked], exp_dst[checked],
                                   exp_proto[checked], exp_len[checked]);
                        end
                        if (!m_tlast && m_tuser !== 1'b0 && !exp_user[checked]) begin
                            errors = errors + 1;
                            $error("cfg %0d packet %0d: tuser before the last beat", g, checked);
                        end

                        if (m_tlast === 1'b1) begin
                            // A packet cut short ends with tuser, and
                            // only its full beats are compared
                            if (exp_cut[checked]) begin
                                cmp_len = got_full;
                                if (m_tuser !== 1'b1) begin
                                    errors = errors + 1;
                                    $error("cfg %0d packet %0d: cut short without tuser", g, checked);
                                end
                                if (got_full >= exp_len[checked]) begin
                                    errors = errors + 1;
                                    $error("cfg %0d packet %0d: cut short, yet %0d bytes of %0d before the last beat",
                                           g, checked, got_full, exp_len[checked]);
                                end
                            end
                            else begin
                                cmp_len = got_len;
                                if (got_len != exp_len[checked]) begin
                                    errors = errors + 1;
                                    $error("cfg %0d packet %0d: %0d bytes, expected %0d",
                                           g, checked, got_len, exp_len[checked]);
                                    cmp_len = 0;
                                end
                                if (m_tuser !== exp_user[checked]) begin
                                    errors = errors + 1;
                                    $error("cfg %0d packet %0d of %0d bytes: tuser %b on the last beat, expected %b",
                                           g, checked, got_len, m_tuser, exp_user[checked]);
                                end
                            end
                            for (int i = 0; i < cmp_len; i++) begin
                                if (got_byte[i] !== exp_byte[checked*MAX_BYTES + i]) begin
                                    errors = errors + 1;
                                    $error("cfg %0d packet %0d byte %0d of %0d: %02x, expected %02x",
                                           g, checked, i, cmp_len, got_byte[i],
                                           exp_byte[checked*MAX_BYTES + i]);
                                end
                            end
                        end
                    end
                    if (m_tlast === 1'b1) begin
                        checked  = checked + 1;
                        got_len  = 0;
                        got_full = 0;
                    end
                end
            end

            //--------------------------------------------------------
            // Sequence
            //--------------------------------------------------------
            initial begin : sequence_blk
                integer      pl;
                integer      pad;
                integer      actual;
                integer      defect;
                logic [31:0] dst;
                logic [7:0]  proto;

                s_tvalid = 1'b0; s_tdata = '0; s_tkeep = '0; s_tlast = 1'b0; s_tuser = 1'b0;
                local_ip = LOCAL_IP;
                wait (sreset === 1'b0);
                @(posedge clock);

                for (int f = 0; f < NB_FRAMES; f++) begin
                    if (f < 41) begin
                        // Every cut point, the packet ending the input
                        send_packet(f, 0, -1, LOCAL_IP, 8'h01, 0, 1'b0);
                    end
                    else if (f < 82) begin
                        // Every cut point, padding behind it
                        send_packet(f - 41, $urandom_range(1, 26), -1, LOCAL_IP, 8'h01, 0, 1'b0);
                    end
                    else if (f < 122) begin
                        // tuser in each header beat, short payloads,
                        // with and without padding
                        send_packet((f - 82) % 10 + 1, f % 2 == 0 ? 0 : 9, -1, LOCAL_IP, 8'h01,
                                    5 + (f - 82) % 3, 1'b0);
                    end
                    else begin
                        pl     = $urandom_range(0, 15) == 0 ? 0 : $urandom_range(1, 120);
                        pad    = $urandom_range(0, 1) == 0 ? 0 : $urandom_range(1, 30);
                        actual = -1;
                        if ($urandom_range(0, 9) == 0) actual = $urandom_range(1, 20 + pl - (pl > 0 ? 1 : 0));
                        defect = $urandom_range(0, 3) == 0 ? $urandom_range(1, 7) : 0;
                        case ($urandom_range(0, 5))
                            0:       dst = 32'hFFFF_FFFF;
                            1:       dst = 32'hC0_A8_01_00 | $urandom_range(43, 254);
                            default: dst = LOCAL_IP;
                        endcase
                        case ($urandom_range(0, 3))
                            0:       proto = 8'h11;
                            1:       proto = 8'h06;
                            default: proto = 8'h01;
                        endcase
                        // tuser on the last beat only where that beat
                        // carries payload, not padding
                        send_packet(pl, pad, actual, dst, proto, defect,
                                    pad == 0 && actual < 0 && $urandom_range(0, 9) == 0);
                    end
                end

                // Every way to cut a packet short of total_length: each
                // payload length up to three beats, the input ending
                // after each of its bytes but the last
                for (int n = 1; n <= 24; n++) begin
                    for (int a = 21; a < 20 + n; a++) begin
                        send_packet(n, 0, a, LOCAL_IP, 8'h01, 0, 1'b0);
                    end
                end

                repeat (200) @(posedge clock);
                if (checked != expected) begin
                    errors = errors + 1;
                    $error("cfg %0d: %0d of %0d packets came out", g, checked, expected);
                end
                if (nb_none < 50 || nb_discard < 300 || nb_cut < 80 || expected - nb_discard < 500) begin
                    errors = errors + 1;
                    $error("cfg %0d: thin coverage, %0d silent, %0d discarded, %0d cut short, %0d routed",
                           g, nb_none, nb_discard, nb_cut, expected - nb_discard);
                end
                done = done + 1;
            end
        end
    endgenerate

    initial begin
        wait (done == 2);
        if (errors == 0)
          $display("axi_stream_ipv4_parser_64b_tb: ALL TESTS PASSED");
        else
          $display("axi_stream_ipv4_parser_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // Watchdog: a lost beat parks a driver forever
    initial begin
        #80000000;
        errors = errors + 1;
        $error("watchdog: %0d of 2 sequences finished", done);
        $display("axi_stream_ipv4_parser_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

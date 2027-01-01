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
// Title         : AXI Stream Ethernet Parser Testbench, 64-bit stream
//-----------------------------------------------------------------------------
// Description :
// Testbench of axi_stream_eth_parser_64b against a byte model. Two
// instances cover the parameters: the default one (two EtherTypes,
// broadcast only) and a sweep one (a single EtherType, an 8-bit length,
// ACCEPT_MULTICAST). Each takes frames with every payload length from 0
// to 40 bytes -- so every lane of the last beat, with and without bytes
// left behind in its two top lanes -- then random lengths, under random
// tvalid gaps and random backpressure. Destinations are drawn among the
// local MAC, broadcast, a multicast group and a foreign unicast,
// EtherTypes among IPv4, ARP and an unknown one, with the promiscuous
// bit random per frame.
//
// The payload must come out byte for byte from lane 0, every beat but
// the last full and the last a run of lanes from lane 0. On every
// output beat the select, both MACs, the EtherType and the length are
// compared with the model. One frame in eight carries tuser on its last
// beat, which must reach the last output beat. Runts -- a tlast inside
// the header, the 14-byte frame included -- must produce nothing and
// leave the next frame unharmed.

`timescale 1 ns / 100 ps

module axi_stream_eth_parser_64b_tb;

    localparam logic [47:0] LOCAL_MAC = 48'h02_12_34_56_78_9A;
    localparam logic [47:0] GROUP_MAC = 48'h01_00_5E_00_00_FB;

    localparam int NB_FRAMES = 1200;
    localparam int MAX_BYTES = 160; // payload bytes per frame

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
            localparam int NB_TYPES = (g == 0) ? 2 : 1;
            localparam int LEN_W    = (g == 0) ? 15 : 8;
            localparam bit MCAST    = (g == 1);
            localparam int SEL_W    = $clog2(NB_TYPES + 1);

            logic              promiscuous;
            logic [63:0]       s_tdata;
            logic [7:0]        s_tkeep;
            logic              s_tuser;
            logic              s_tvalid;
            logic              s_tlast;
            logic              s_tready;
            logic [LEN_W-1:0]  s_length;
            logic [63:0]       m_tdata;
            logic [7:0]        m_tkeep;
            logic              m_tuser;
            logic              m_tvalid;
            logic              m_tlast;
            logic              m_tready;
            logic [SEL_W-1:0]  m_sel;
            logic [47:0]       m_dst_mac;
            logic [47:0]       m_src_mac;
            logic [15:0]       m_ethertype;
            logic [LEN_W-1:0]  m_length;

            axi_stream_eth_parser_64b
            #(
                .NB_ETHERTYPES    (NB_TYPES),
                .ETHERTYPES       ((NB_TYPES*16)'(32'h0806_0800)), // ARP is entry 1, when there is one
                .LENGTH_WIDTH     (LEN_W),
                .ACCEPT_MULTICAST (MCAST)
            )
            dut
            (
                .clock        (clock),
                .sreset       (sreset),
                .local_mac    (LOCAL_MAC),
                .promiscuous  (promiscuous),
                .s_axi_tdata  (s_tdata),
                .s_axi_tkeep  (s_tkeep),
                .s_axi_tuser  (s_tuser),
                .s_axi_tvalid (s_tvalid),
                .s_axi_tlast  (s_tlast),
                .s_axi_tready (s_tready),
                .s_length     (s_length),
                .m_axi_tdata  (m_tdata),
                .m_axi_tkeep  (m_tkeep),
                .m_axi_tuser  (m_tuser),
                .m_axi_tvalid (m_tvalid),
                .m_axi_tlast  (m_tlast),
                .m_axi_tready (m_tready),
                .m_sel        (m_sel),
                .m_dst_mac    (m_dst_mac),
                .m_src_mac    (m_src_mac),
                .m_ethertype  (m_ethertype),
                .m_length     (m_length)
            );

            always_ff @(posedge clock) begin
                if (sreset) m_tready <= 1'b0;
                else        m_tready <= $urandom_range(0, 3) != 0;
            end

            //--------------------------------------------------------
            // Model: the frames expected out, in order
            //--------------------------------------------------------
            logic [7:0]  exp_byte [0:NB_FRAMES*MAX_BYTES-1];
            integer      exp_len [0:NB_FRAMES-1];
            logic        exp_user [0:NB_FRAMES-1];
            integer      exp_sel [0:NB_FRAMES-1];
            logic [47:0] exp_dst [0:NB_FRAMES-1];
            logic [47:0] exp_src [0:NB_FRAMES-1];
            logic [15:0] exp_type [0:NB_FRAMES-1];
            integer      expected = 0;
            integer      nb_runts = 0;
            integer      nb_discard = 0;

            //--------------------------------------------------------
            // Driver
            //--------------------------------------------------------
            // A frame of total bytes: the header, cut short below 14,
            // then the payload
            task automatic send_frame(input integer total, input logic [47:0] dst,
                                      input logic [47:0] src, input logic [15:0] etype,
                                      input logic promisc, input logic user);
                logic [7:0]  frame [0:MAX_BYTES+13];
                integer      nbeats;
                integer      held;
                integer      sel;
                logic        da_ok;
                logic [63:0] data;
                logic [7:0]  keep;

                for (int i = 0; i < 6; i++) begin
                    frame[i]     = dst[8*(5-i) +: 8];
                    frame[6 + i] = src[8*(5-i) +: 8];
                end
                frame[12] = etype[15:8];
                frame[13] = etype[7:0];
                for (int i = 14; i < total; i++) frame[i] = 8'($urandom);

                if (total > 14) begin
                    da_ok = promisc || dst == LOCAL_MAC || (MCAST ? dst[40] : dst == '1);
                    sel   = NB_TYPES;
                    if (etype == 16'h0800) sel = 0;
                    if (etype == 16'h0806 && NB_TYPES == 2) sel = 1;
                    if (!da_ok) sel = NB_TYPES;
                    if (sel == NB_TYPES) nb_discard = nb_discard + 1;

                    for (int i = 14; i < total; i++) begin
                        exp_byte[expected*MAX_BYTES + i - 14] = frame[i];
                    end
                    exp_len[expected]  = total - 14;
                    exp_user[expected] = user;
                    exp_sel[expected]  = sel;
                    exp_dst[expected]  = dst;
                    exp_src[expected]  = src;
                    exp_type[expected] = etype;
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
                    while ($urandom_range(0, 3) == 0) begin
                        s_tvalid = 1'b0;
                        @(negedge clock);
                    end
                    s_tvalid    = 1'b1;
                    s_tdata     = data;
                    // tkeep is read on the last beat only
                    s_tkeep     = (k == nbeats-1) ? keep : 8'($urandom);
                    s_tlast     = k == nbeats-1;
                    s_tuser     = user && k == nbeats-1;
                    // The length rides the first beat, the identity the second
                    s_length    = k == 0 ? LEN_W'(total) : LEN_W'($urandom);
                    promiscuous = k == 1 ? promisc : 1'($urandom);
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
                        $error("cfg %0d frame %0d: tkeep %02x, last %b", g, checked, m_tkeep, m_tlast);
                    end
                    for (int l = 0; l < 8; l++) begin
                        if (m_tkeep[l] && got_len < MAX_BYTES + 16) begin
                            got_byte[got_len] = m_tdata[8*l +: 8];
                            got_len = got_len + 1;
                        end
                    end

                    if (checked >= expected) begin
                        errors = errors + 1;
                        $error("cfg %0d: a beat of frame %0d, never sent", g, checked);
                    end
                    else begin
                        // The side-band holds on every beat of the frame
                        if (32'(m_sel) != exp_sel[checked] || m_dst_mac !== exp_dst[checked]
                            || m_src_mac !== exp_src[checked] || m_ethertype !== exp_type[checked]
                            || m_length !== LEN_W'(exp_len[checked])) begin
                            errors = errors + 1;
                            $error("cfg %0d frame %0d: sel %0d dst %012x src %012x type %04x length %0d, expected %0d %012x %012x %04x %0d",
                                   g, checked, m_sel, m_dst_mac, m_src_mac, m_ethertype, m_length,
                                   exp_sel[checked], exp_dst[checked], exp_src[checked],
                                   exp_type[checked], LEN_W'(exp_len[checked]));
                        end
                        if (!exp_user[checked] && m_tuser !== 1'b0) begin
                            errors = errors + 1;
                            $error("cfg %0d frame %0d: tuser on a clean frame", g, checked);
                        end

                        if (m_tlast === 1'b1) begin
                            if (got_len != exp_len[checked]) begin
                                errors = errors + 1;
                                $error("cfg %0d frame %0d: %0d bytes, expected %0d",
                                       g, checked, got_len, exp_len[checked]);
                            end
                            else begin
                                for (int i = 0; i < got_len; i++) begin
                                    if (got_byte[i] !== exp_byte[checked*MAX_BYTES + i]) begin
                                        errors = errors + 1;
                                        $error("cfg %0d frame %0d byte %0d of %0d: %02x, expected %02x",
                                               g, checked, i, got_len, got_byte[i],
                                               exp_byte[checked*MAX_BYTES + i]);
                                    end
                                end
                            end
                            if (m_tuser !== exp_user[checked]) begin
                                errors = errors + 1;
                                $error("cfg %0d frame %0d of %0d bytes: tuser %b on the last beat, expected %b",
                                       g, checked, got_len, m_tuser, exp_user[checked]);
                            end
                        end
                    end
                    if (m_tlast === 1'b1) begin
                        checked = checked + 1;
                        got_len = 0;
                    end
                end
            end

            //--------------------------------------------------------
            // Sequence
            //--------------------------------------------------------
            initial begin : sequence_blk
                integer      total;
                logic [47:0] dst;
                logic [15:0] etype;

                s_tvalid = 1'b0; s_tdata = '0; s_tkeep = '0; s_tlast = 1'b0; s_tuser = 1'b0;
                s_length = '0; promiscuous = 1'b0;
                wait (sreset === 1'b0);
                @(posedge clock);

                for (int f = 0; f < NB_FRAMES; f++) begin
                    if (f < 41)
                        total = 14 + f;
                    else if ($urandom_range(0, 9) == 0)
                        total = $urandom_range(1, 14);
                    else
                        total = 14 + $urandom_range(1, 120);

                    case ($urandom_range(0, 5))
                        0:       dst = '1;
                        1:       dst = GROUP_MAC;
                        2:       dst = {8'h02, 8'($urandom), $urandom};
                        default: dst = LOCAL_MAC;
                    endcase
                    case ($urandom_range(0, 3))
                        0:       etype = 16'h0806;
                        1:       etype = 16'h88B5;
                        default: etype = 16'h0800;
                    endcase
                    // The length sweep runs clean, to the local MAC
                    if (f < 41)
                        send_frame(total, LOCAL_MAC, {16'($urandom), $urandom}, 16'h0800, 1'b0, 1'b0);
                    else
                        send_frame(total, dst, {16'($urandom), $urandom}, etype,
                                   $urandom_range(0, 3) == 0, $urandom_range(0, 7) == 0);
                end

                repeat (200) @(posedge clock);
                if (checked != expected) begin
                    errors = errors + 1;
                    $error("cfg %0d: %0d of %0d frames came out", g, checked, expected);
                end
                if (nb_runts < 50 || nb_discard < 100 || expected - nb_discard < 300) begin
                    errors = errors + 1;
                    $error("cfg %0d: thin coverage, %0d runts, %0d discarded, %0d routed",
                           g, nb_runts, nb_discard, expected - nb_discard);
                end
                done = done + 1;
            end
        end
    endgenerate

    initial begin
        wait (done == 2);
        if (errors == 0)
          $display("axi_stream_eth_parser_64b_tb: ALL TESTS PASSED");
        else
          $display("axi_stream_eth_parser_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // Watchdog: a lost beat parks a driver forever
    initial begin
        #40000000;
        errors = errors + 1;
        $error("watchdog: %0d of 2 sequences finished", done);
        $display("axi_stream_eth_parser_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

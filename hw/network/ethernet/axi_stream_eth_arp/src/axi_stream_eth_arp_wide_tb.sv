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

// The responder lowered by verilower from axi_stream_eth_arp_wide_lw at
// DATA_WIDTH, against a model of the frames: every learn pulse and every
// reply byte is checked. Beside it, in lockstep on the same inputs, the
// hand-written design of that width, where there is one: at 64 bits
// axi_stream_eth_arp_64b and its own behavioural form lowered,
// axi_stream_eth_arp_64b_lw, at 8 bits the byte-wide axi_stream_eth_arp.
// Their outputs must match the lowered one's on every cycle, the data
// only where it is valid.
//
// Frames: requests and replies, a target IP not ours, a damaged byte,
// tuser on a beat, cut short or padded. The identity changes between
// frames, with the first beat of a frame. Gaps of zero to two cycles
// between beats, random output backpressure.

`timescale 1 ns / 100 ps

module axi_stream_eth_arp_wide_tb;

    parameter int DATA_WIDTH = 64;

    localparam int BYTES  = DATA_WIDTH / 8;
    localparam int FRAMES = 20000;
    localparam int BW     = DATA_WIDTH + BYTES + 2;  // a beat in the queue

    logic                  clock = 1'b0;
    logic                  sreset = 1'b1;
    logic [47:0]           local_mac = 48'h02_00_00_00_00_01;
    logic [31:0]           local_ip = 32'hc0_a8_01_0a;
    logic [DATA_WIDTH-1:0] s_tdata = '0;
    logic [BYTES-1:0]      s_tkeep = '0;
    logic                  s_tuser = 1'b0;
    logic                  s_tvalid = 1'b0;
    logic                  s_tlast = 1'b0;
    logic                  m_tready = 1'b0;

    // Every output of one design
    typedef struct packed {
        logic                  s_tready;
        logic [DATA_WIDTH-1:0] m_tdata;
        logic [BYTES-1:0]      m_tkeep;
        logic                  m_tuser, m_tvalid, m_tlast;
        logic                  learn_valid;
        logic [47:0]           learn_mac;
        logic [31:0]           learn_ip;
    } outs_t;

    outs_t r;                    // the lowered design
    outs_t w;                    // the hand-written design of the width
    outs_t s;                    // the lowered 64-bit form, at 64 bits

    always #5 clock = !clock;

`define ARP_PORTS(X) \
        .clock(clock), .sreset(sreset), .local_mac(local_mac), .local_ip(local_ip), \
        .s_axi_tdata(s_tdata), .s_axi_tuser(s_tuser), .s_axi_tvalid(s_tvalid), \
        .s_axi_tlast(s_tlast), .s_axi_tready(X.s_tready), \
        .m_axi_tdata(X.m_tdata), .m_axi_tuser(X.m_tuser), .m_axi_tvalid(X.m_tvalid), \
        .m_axi_tlast(X.m_tlast), .m_axi_tready(m_tready), \
        .learn_valid(X.learn_valid), .learn_mac(X.learn_mac), .learn_ip(X.learn_ip)

    // The lowered modules have no parameter: one module per width
    if (DATA_WIDTH == 8) begin: lowered_w8
        axi_stream_eth_arp_wide_lw_w8 lw_inst (
            `ARP_PORTS(r), .s_axi_tkeep(s_tkeep), .m_axi_tkeep(r.m_tkeep));
    end
    else if (DATA_WIDTH == 16) begin: lowered_w16
        axi_stream_eth_arp_wide_lw_w16 lw_inst (
            `ARP_PORTS(r), .s_axi_tkeep(s_tkeep), .m_axi_tkeep(r.m_tkeep));
    end
    else if (DATA_WIDTH == 32) begin: lowered_w32
        axi_stream_eth_arp_wide_lw_w32 lw_inst (
            `ARP_PORTS(r), .s_axi_tkeep(s_tkeep), .m_axi_tkeep(r.m_tkeep));
    end
    else begin: lowered_w64
        axi_stream_eth_arp_wide_lw_w64 lw_inst (
            `ARP_PORTS(r), .s_axi_tkeep(s_tkeep), .m_axi_tkeep(r.m_tkeep));
    end

    if (DATA_WIDTH == 8) begin: byte_wide
        axi_stream_eth_arp byte_inst (`ARP_PORTS(w));
        assign w.m_tkeep = r.m_tkeep;
    end
    else if (DATA_WIDTH == 64) begin: fixed_64b
        axi_stream_eth_arp_64b fixed_inst (
            `ARP_PORTS(w), .s_axi_tkeep(s_tkeep), .m_axi_tkeep(w.m_tkeep));
    end
    else begin: no_hand_written
        assign w = r;
    end

    if (DATA_WIDTH == 64) begin: fixed_64b_lw
        axi_stream_eth_arp_64b_lw fixed_lw_inst (
            `ARP_PORTS(s), .s_axi_tkeep(s_tkeep), .m_axi_tkeep(s.m_tkeep));
    end
    else begin: no_fixed_lw
        assign s = r;
    end

`undef ARP_PORTS

    //-------------------------------------------
    // Stimulus
    //-------------------------------------------
    int cycle = 0;

    always @(posedge clock) begin
        cycle    <= cycle + 1;
        sreset   <= cycle < 4;
        m_tready <= ($urandom_range(0, 3) != 0);
    end

    // The beats, oldest first, packed {data, keep, last, user}, and the
    // identity each frame starts with; the driver holds a beat until the
    // lowered design accepts it
    logic [BW-1:0] beats[$];
    logic [79:0]   idents[$];    // {mac, ip}, one per frame
    logic          firsts[$];    // the beat starts a frame
    int            gap = 0;

    always @(posedge clock) begin
        if (!s_tvalid || r.s_tready || sreset) begin
            s_tvalid <= 1'b0;
            if (gap > 0)
                gap <= gap - 1;
            else if (!sreset && beats.size() > 0) begin
                logic [BW-1:0] nb;
                nb = beats.pop_front();
                if (firsts.pop_front())
                    {local_mac, local_ip} <= idents.pop_front();
                {s_tdata, s_tkeep, s_tlast, s_tuser} <= nb;
                s_tvalid <= 1'b1;
                gap      <= $urandom_range(0, 2);
            end
        end
    end

    //-------------------------------------------
    // Frames and their expected outcome
    //-------------------------------------------
    logic [79:0]  exp_learn[$];  // {mac, ip} of each learn pulse
    logic [335:0] exp_reply[$];  // each reply frame, oldest byte in the MSBs
    int           frames = 0;
    int           requests = 0;  // valid requests, a reply expected
    int           replies = 0;   // valid replies, learnt only

    initial begin
        logic [7:0]   f[46];
        logic [47:0]  mac, sha;
        logic [31:0]  ip, spa, tpa;
        logic [7:0]   oper;
        logic [223:0] image;     // the ARP payload, oldest byte in the MSBs
        logic [DATA_WIDTH-1:0] d;
        logic [BYTES-1:0]      k;
        int           len, damaged, user_beat, nbeats;
        logic         user, ok;

        for (int n = 0; n < FRAMES; n++) begin
            mac  = ($urandom_range(0, 9) == 0) ? {8'h02, 40'($urandom_range(0, 3))} : local_mac;
            ip   = ($urandom_range(0, 9) == 0) ? {24'hc0_a8_01, 8'($urandom_range(10, 11))} : 32'hc0_a8_01_0a;
            oper = ($urandom_range(0, 3) == 0) ? 8'h02 : 8'h01;
            tpa  = ($urandom_range(0, 3) == 0) ? {24'hc0_a8_01, 8'($urandom)} : ip;
            sha  = {8'h02, 40'($urandom)};
            spa  = 32'($urandom);
            image = {16'h0001, 16'h0800, 8'd6, 8'd4, 8'h00, oper, sha, spa, 48'h0, tpa};
            damaged = ($urandom_range(0, 3) == 0) ? $urandom_range(0, 27) : -1;
            case ($urandom_range(0, 5))
                0:       len = $urandom_range(1, 27);    // cut short
                1, 2:    len = $urandom_range(29, 46);   // padded
                default: len = 28;
            endcase
            for (int i = 0; i < len; i++) begin
                f[i] = (i < 28) ? image[8*(27 - i) +: 8] : 8'($urandom);
                if (i == damaged)
                    f[i] = f[i] ^ 8'(1 << $urandom_range(0, 7));
            end
            nbeats    = (len + BYTES - 1) / BYTES;
            user_beat = ($urandom_range(0, 19) == 0) ? $urandom_range(0, nbeats - 1) : -1;

            for (int bt = 0; bt < nbeats; bt++) begin
                d = '0;
                k = '0;
                for (int l = 0; l < BYTES; l++) begin
                    if (bt * BYTES + l < len) begin
                        d[8*l +: 8] = f[bt * BYTES + l];
                        k[l]        = 1'b1;
                    end
                end
                beats.push_back({d, k, bt == nbeats - 1, bt == user_beat});
                firsts.push_back(bt == 0);
            end
            idents.push_back({mac, ip});

            // The model
            user = user_beat >= 0;
            ok   = len >= 28 && !user && (f[7] == 8'h01 || f[7] == 8'h02)
                   && {f[0], f[1], f[2], f[3], f[4], f[5], f[6]} == 56'h0001_0800_0604_00
                   && {f[24], f[25], f[26], f[27]} == ip;
            if (ok) begin
                sha = {f[8], f[9], f[10], f[11], f[12], f[13]};
                spa = {f[14], f[15], f[16], f[17]};
                exp_learn.push_back({sha, spa});
                if (f[7] == 8'h01) begin
                    exp_reply.push_back({sha, mac, 16'h0806, 56'h0001_0800_0604_00, 8'h02,
                                         mac, ip, sha, spa});
                    requests += 1;
                end
                else
                    replies += 1;
            end
            frames += 1;
            while (beats.size() > 32) @(posedge clock);
        end
    end

    //-------------------------------------------
    // Checks
    //-------------------------------------------
    int hand_errors = 0;         // cycles where the hand-written design differs
    int fixed_lw_errors = 0;     // cycles where the lowered 64-bit form differs
    int learn_errors = 0;
    int reply_errors = 0;
    int learnt = 0;
    int replied = 0;
    int errors = 0;

    // Two designs' outputs differ, data and keep only where valid
    function automatic bit differs(outs_t x, outs_t y);
        if (!y.m_tvalid) begin
            x.m_tdata = '0;
            y.m_tdata = '0;
            x.m_tkeep = '0;
            y.m_tkeep = '0;
        end
        return x !== y;
    endfunction

    logic [8*48-1:0] rx_frame;   // the reply being received, oldest byte in the MSBs
    int              rx_len = 0;
    logic [DATA_WIDTH-1:0] tx_data;  // the output beat, its fields indexed by lane
    logic [BYTES-1:0]      tx_keep;

    always @(posedge clock) begin
        if (!sreset) begin
            if (differs(w, r)) begin
                if (hand_errors < 10)
                    $display("cycle %0d: hand-written differs, lowered %h, hand-written %h", cycle, r, w);
                hand_errors += 1;
            end
            if (differs(s, r)) begin
                if (fixed_lw_errors < 10)
                    $display("cycle %0d: 64b_lw differs, lowered %h, 64b_lw %h", cycle, r, s);
                fixed_lw_errors += 1;
            end

            if (r.learn_valid) begin
                learnt += 1;
                if (exp_learn.size() == 0 || exp_learn[0] != {r.learn_mac, r.learn_ip}) begin
                    if (learn_errors < 10)
                        $display("cycle %0d: learn %h, expected %h", cycle,
                                 {r.learn_mac, r.learn_ip}, exp_learn.size() ? exp_learn[0] : '0);
                    learn_errors += 1;
                end
                if (exp_learn.size() > 0)
                    void'(exp_learn.pop_front());
            end

            if (r.m_tvalid && m_tready) begin
                tx_data = r.m_tdata;
                tx_keep = r.m_tkeep;
                for (int l = 0; l < BYTES; l++) begin
                    if (tx_keep[l] && rx_len < 48) begin
                        rx_frame = {rx_frame[8*47-1:0], tx_data[8*l +: 8]};
                        rx_len += 1;
                    end
                end
                if (r.m_tlast) begin
                    replied += 1;
                    if (rx_len != 42 || exp_reply.size() == 0 || exp_reply[0] != rx_frame[335:0]) begin
                        if (reply_errors < 10)
                            $display("cycle %0d: reply of %0d bytes %h, expected %h", cycle, rx_len,
                                     rx_frame[335:0], exp_reply.size() ? exp_reply[0] : '0);
                        reply_errors += 1;
                    end
                    if (exp_reply.size() > 0)
                        void'(exp_reply.pop_front());
                    rx_len = 0;
                end
            end
        end
    end

    initial begin
        wait (frames == FRAMES);
        while (beats.size() > 0 || r.m_tvalid) @(posedge clock);
        repeat (64) @(posedge clock);
        $display("axi_stream_eth_arp_wide_tb: %0d bits, %0d frames, %0d requests answered, %0d replies learnt",
                 DATA_WIDTH, frames, replied, learnt - replied);
        $display("  mismatching cycles: hand-written %0d, 64b_lw %0d", hand_errors, fixed_lw_errors);
        $display("  wrong learn pulses %0d, wrong replies %0d, missing learn %0d, missing replies %0d",
                 learn_errors, reply_errors, exp_learn.size(), exp_reply.size());
        errors = hand_errors + fixed_lw_errors + learn_errors + reply_errors
                 + exp_learn.size() + exp_reply.size()
                 + (requests == 0) + (replies == 0) + (learnt != requests + replies);
        if (errors == 0)
            $display("axi_stream_eth_arp_wide_tb: ALL TESTS PASSED");
        else
            $display("axi_stream_eth_arp_wide_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

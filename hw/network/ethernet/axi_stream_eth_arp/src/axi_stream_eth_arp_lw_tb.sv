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
// Title         : ARP responder, lockstep bench
//-----------------------------------------------------------------------------
// File          : axi_stream_eth_arp_lw_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-19
//-----------------------------------------------------------------------------
// Description :
// The hand-written axi_stream_eth_arp and the two variants lowered by
// verilower from their behavioural sources -- axi_stream_eth_arp_lw_roll,
// its byte loops kept, and axi_stream_eth_arp_lw_unr, its byte loops
// unrolled -- receive the same inputs. Every output is compared on every
// cycle out of reset, but m_axi_tdata only while m_axi_tvalid: the lowered
// variants reset the sender address registers, which the hand-written
// design leaves undefined, and the rolled one leaves its reply index past
// the end between replies.
//
// The frames are random: requests and replies for the local address or
// another, each fixed field damaged now and then, frames cut short or
// padded, tuser on any beat. tvalid and tready drop at random, and the
// local identity changes between and within frames. Reset pulses fall
// mid-frame. Valid requests, valid replies and invalid frames must all be
// seen.

`timescale 1 ns / 100 ps

module axi_stream_eth_arp_lw_tb;

    localparam int CYCLES = 1_000_000;

    logic        clock = 1'b0;           // 100 MHz
    logic        sreset = 1'b1;          // synchronous reset, random pulses
    logic [47:0] local_mac = 48'h02_00_00_00_00_01;
    logic [31:0] local_ip = 32'hc0_a8_01_0a;
    logic [7:0]  s_tdata = '0;           // input stream, shared
    logic        s_tuser = 1'b0;
    logic        s_tvalid = 1'b0;
    logic        s_tlast = 1'b0;
    logic        m_tready = 1'b0;        // output backpressure, shared

    // Every output of one side
    typedef struct packed {
        logic        s_tready;
        logic [7:0]  m_tdata;
        logic        m_tuser, m_tvalid, m_tlast;
        logic        learn_valid;
        logic [47:0] learn_mac;
        logic [31:0] learn_ip;
    } outs_t;

    outs_t r;                    // reference, hand-written
    outs_t o;                    // lowered, loops kept
    outs_t u;                    // lowered, loops unrolled

    always #5 clock = !clock;

`define ARP_INST(MOD, INST, X) \
    MOD INST ( \
        .clock(clock), .sreset(sreset), .local_mac(local_mac), .local_ip(local_ip), \
        .s_axi_tdata(s_tdata), .s_axi_tuser(s_tuser), .s_axi_tvalid(s_tvalid), \
        .s_axi_tlast(s_tlast), .s_axi_tready(X.s_tready), \
        .m_axi_tdata(X.m_tdata), .m_axi_tuser(X.m_tuser), .m_axi_tvalid(X.m_tvalid), \
        .m_axi_tlast(X.m_tlast), .m_axi_tready(m_tready), \
        .learn_valid(X.learn_valid), .learn_mac(X.learn_mac), .learn_ip(X.learn_ip));

    `ARP_INST(axi_stream_eth_arp, ref_inst, r)
    `ARP_INST(axi_stream_eth_arp_lw_roll, roll_inst, o)
    `ARP_INST(axi_stream_eth_arp_lw_unr, unr_inst, u)

`undef ARP_INST

    //-------------------------------------------
    // Stimulus
    //-------------------------------------------
    int cycle = 0;

    always @(posedge clock) begin
        cycle    <= cycle + 1;
        sreset   <= (cycle < 4) || ($urandom_range(0, 19999) == 0);
        m_tready <= ($urandom_range(0, 3) != 0);
        if ($urandom_range(0, 999) == 0)
            local_mac <= {8'h02, 40'($urandom_range(0, 3))};
        if ($urandom_range(0, 999) == 0)
            local_ip <= {24'hc0_a8_01, 8'($urandom_range(10, 11))};
    end

    // The beats of the frames, oldest first, and their driver: a beat is
    // held until the reference accepts it, gaps of zero to two cycles
    typedef struct packed {
        logic [7:0] data;
        logic       last, user;
    } beat_t;

    logic [9:0] beats[$];        // beat_t, packed: a queue of structs is not portable
    int    gap = 0;

    always @(posedge clock) begin
        if (!s_tvalid || r.s_tready || sreset) begin
            s_tvalid <= 1'b0;
            if (gap > 0)
                gap <= gap - 1;
            else if (beats.size() > 0) begin
                beat_t b;
                b = beat_t'(beats.pop_front());
                s_tdata  <= b.data;
                s_tlast  <= b.last;
                s_tuser  <= b.user;
                s_tvalid <= 1'b1;
                gap      <= $urandom_range(0, 2);
            end
        end
    end

    int frames = 0;

    initial begin
        logic [7:0]   oper;
        logic [31:0]  tpa;
        logic [223:0] image;     // the ARP payload, oldest byte in the MSBs
        logic [7:0]   b;
        beat_t        nb;
        int          len, damaged, user_at;
        forever begin
            oper    = ($urandom_range(0, 3) == 0) ? 8'h02 : 8'h01;
            tpa     = ($urandom_range(0, 3) == 0) ? {24'hc0_a8_01, 8'($urandom)} : local_ip;
            damaged = ($urandom_range(0, 3) == 0) ? $urandom_range(0, 27) : -1;
            user_at = ($urandom_range(0, 19) == 0) ? $urandom_range(0, 27) : -1;
            image   = {16'h0001, 16'h0800, 8'd6, 8'd4, 8'h00, oper, 8'h02, 40'($urandom),
                       32'($urandom), 48'h0, tpa};
            case ($urandom_range(0, 5))
                0:       len = $urandom_range(1, 27);    // cut short
                1, 2:    len = $urandom_range(29, 46);   // padded
                default: len = 28;
            endcase
            for (int n = 0; n < len; n++) begin
                b = (n < 28) ? image[8*(27 - n) +: 8] : 8'($urandom);
                if (n == damaged)
                    b = b ^ 8'(1 << $urandom_range(0, 7));
                nb.data = b;
                nb.last = (n == len - 1);
                nb.user = (n == user_at);
                beats.push_back(10'(nb));
            end
            frames += 1;
            while (beats.size() > 64) @(posedge clock);
        end
    end

    //-------------------------------------------
    // Comparison
    //-------------------------------------------
    int roll_errors = 0;         // cycles where the rolled variant differs
    int unr_errors = 0;          // cycles where the unrolled variant differs
    int requests = 0;            // valid requests answered by the reference
    int replies = 0;             // valid replies learnt without answer
    int errors = 0;

    // The outputs of a lowered variant differ from the reference's
    function automatic bit differs(outs_t x);
        outs_t a, b;
        a = x;
        b = r;
        if (!r.m_tvalid) begin
            a.m_tdata = '0;
            b.m_tdata = '0;
        end
        return a !== b;
    endfunction

    always @(posedge clock) begin
        if (!sreset) begin
            if (differs(o)) begin
                if (roll_errors < 10)
                    $display("cycle %0d: lw_roll differs, ref %h, lw_roll %h", cycle, r, o);
                roll_errors += 1;
            end
            if (differs(u)) begin
                if (unr_errors < 10)
                    $display("cycle %0d: lw_unr differs, ref %h, lw_unr %h", cycle, r, u);
                unr_errors += 1;
            end
            if (r.learn_valid) begin
                if (ref_inst.in_reply)
                    requests += 1;
                else
                    replies += 1;
            end
        end
    end

    initial begin
        wait (cycle == CYCLES);
        $display("axi_stream_eth_arp_lw_tb: %0d cycles, %0d frames, %0d requests answered, %0d replies learnt",
                 CYCLES, frames, requests, replies);
        $display("  mismatching cycles: lw_roll %0d, lw_unr %0d", roll_errors, unr_errors);
        errors = roll_errors + unr_errors + (requests == 0) + (replies == 0);
        if (errors == 0)
            $display("axi_stream_eth_arp_lw_tb: ALL TESTS PASSED");
        else
            $display("axi_stream_eth_arp_lw_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

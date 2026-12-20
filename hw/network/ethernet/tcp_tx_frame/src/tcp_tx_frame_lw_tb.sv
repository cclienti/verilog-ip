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
// Title         : TCP Transmit Frame Builder, lockstep bench of the lowered
//                 variants
//-----------------------------------------------------------------------------
// File          : tcp_tx_frame_lw_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-19
//-----------------------------------------------------------------------------
// Description :
// The hand-written tcp_tx_frame is the reference. The variants lowered by
// verilower from their behavioural sources receive the same requests:
// tcp_tx_frame_lw_dec, its flags decoded from the state, and
// tcp_tx_frame_lw_reg, its flags registered, count as the reference does,
// and every output bit of each is compared with it on every cycle out of
// reset, the registers none of them resets included: they must hold the
// same values through a reset pulse. tcp_tx_frame_lw_unr sends the header
// without a counter, so it is compared on what the interface defines:
// valid, busy and tuser on every cycle, data and last while valid, and
// pl_addr while the reference reads the payload.
//
// Each instance reads its payload through its own pl_addr, from the same
// byte function of the address, so a wrong address shows as a wrong byte
// too. The stimulus is random: start pulses at any time, busy or not, with
// or without the MSS option, payloads of 0 to 64 bytes, random fields,
// random backpressure and reset pulses mid-frame. The reference's state
// transitions are counted; one never taken is an error.

`timescale 1 ns / 100 ps

module tcp_tx_frame_lw_tb;

    localparam int CYCLES = 1_000_000;

    logic        clock = 1'b0;         // 100 MHz
    logic        sreset = 1'b1;        // synchronous reset, random pulses
    logic        start = 1'b0;         // request pulse, shared input
    logic        with_mss = 1'b0;      // request fields, shared inputs
    logic [15:0] pl_len = 16'd0;
    logic [47:0] dst_mac = 48'h0;
    logic [47:0] src_mac = 48'h0;
    logic [15:0] ip_id = 16'h0;
    logic [31:0] src_ip = 32'h0;
    logic [31:0] dst_ip = 32'h0;
    logic [15:0] src_port = 16'h0;
    logic [15:0] dst_port = 16'h0;
    logic [31:0] seq = 32'h0;
    logic [31:0] ack = 32'h0;
    logic [7:0]  flags = 8'h0;
    logic [15:0] window = 16'h0;
    logic [15:0] mss = 16'h0;
    logic        m_axi_tready = 1'b0;  // frame sink ready, random
    logic [7:0]  salt = 8'h0;          // varies the payload bytes between frames

    // Every output of one side
    typedef struct packed {
        logic [15:0] pl_addr;
        logic [7:0]  tdata;
        logic        tuser, tvalid, tlast, busy;
    } outs_t;

    outs_t r;                    // reference, hand-written
    outs_t d;                    // lowered, decoded flags
    outs_t g;                    // lowered, registered flags
    outs_t u;                    // lowered, header unrolled

    // The payload byte at an address. The salt is an argument: a port
    // expression is evaluated again when its arguments change.
    function automatic logic [7:0] payload_byte(input logic [15:0] addr, input logic [7:0] s);
        return addr[7:0] * 8'd151 ^ addr[15:8] ^ s;
    endfunction

    always #5 clock = !clock;

    tcp_tx_frame ref_inst (
        .clock(clock), .sreset(sreset), .start(start), .with_mss(with_mss), .pl_len(pl_len),
        .dst_mac(dst_mac), .src_mac(src_mac), .ip_id(ip_id), .src_ip(src_ip), .dst_ip(dst_ip),
        .src_port(src_port), .dst_port(dst_port), .seq(seq), .ack(ack), .flags(flags),
        .window(window), .mss(mss),
        .pl_addr(r.pl_addr), .pl_data(payload_byte(r.pl_addr, salt)),
        .m_axi_tdata(r.tdata), .m_axi_tuser(r.tuser), .m_axi_tvalid(r.tvalid),
        .m_axi_tlast(r.tlast), .m_axi_tready(m_axi_tready), .busy(r.busy));

    tcp_tx_frame_lw_dec dec_inst (
        .clock(clock), .sreset(sreset), .start(start), .with_mss(with_mss), .pl_len(pl_len),
        .dst_mac(dst_mac), .src_mac(src_mac), .ip_id(ip_id), .src_ip(src_ip), .dst_ip(dst_ip),
        .src_port(src_port), .dst_port(dst_port), .seq(seq), .ack(ack), .flags(flags),
        .window(window), .mss(mss),
        .pl_addr(d.pl_addr), .pl_data(payload_byte(d.pl_addr, salt)),
        .m_axi_tdata(d.tdata), .m_axi_tuser(d.tuser), .m_axi_tvalid(d.tvalid),
        .m_axi_tlast(d.tlast), .m_axi_tready(m_axi_tready), .busy(d.busy));

    tcp_tx_frame_lw_reg reg_inst (
        .clock(clock), .sreset(sreset), .start(start), .with_mss(with_mss), .pl_len(pl_len),
        .dst_mac(dst_mac), .src_mac(src_mac), .ip_id(ip_id), .src_ip(src_ip), .dst_ip(dst_ip),
        .src_port(src_port), .dst_port(dst_port), .seq(seq), .ack(ack), .flags(flags),
        .window(window), .mss(mss),
        .pl_addr(g.pl_addr), .pl_data(payload_byte(g.pl_addr, salt)),
        .m_axi_tdata(g.tdata), .m_axi_tuser(g.tuser), .m_axi_tvalid(g.tvalid),
        .m_axi_tlast(g.tlast), .m_axi_tready(m_axi_tready), .busy(g.busy));

    tcp_tx_frame_lw_unr unr_inst (
        .clock(clock), .sreset(sreset), .start(start), .with_mss(with_mss), .pl_len(pl_len),
        .dst_mac(dst_mac), .src_mac(src_mac), .ip_id(ip_id), .src_ip(src_ip), .dst_ip(dst_ip),
        .src_port(src_port), .dst_port(dst_port), .seq(seq), .ack(ack), .flags(flags),
        .window(window), .mss(mss),
        .pl_addr(u.pl_addr), .pl_data(payload_byte(u.pl_addr, salt)),
        .m_axi_tdata(u.tdata), .m_axi_tuser(u.tuser), .m_axi_tvalid(u.tvalid),
        .m_axi_tlast(u.tlast), .m_axi_tready(m_axi_tready), .busy(u.busy));

    // Equal on what the interface defines; @p reading when the reference
    // reads the payload
    function automatic bit same_contract(input outs_t a, input outs_t b, input bit reading);
        if (a.tvalid !== b.tvalid || a.busy !== b.busy || a.tuser !== b.tuser) return 1'b0;
        if (a.tvalid && (a.tdata !== b.tdata || a.tlast !== b.tlast)) return 1'b0;
        if (reading && a.pl_addr !== b.pl_addr) return 1'b0;
        return 1'b1;
    endfunction

    //-------------------------------------------
    // Stimulus
    //-------------------------------------------
    int cycle = 0;
    int ready_mode = 0;          // 0: random, 1: always ready, 2: mostly stalled

    always @(posedge clock) begin
        cycle <= cycle + 1;

        // Reset: held for the first cycles, then rare pulses
        sreset <= (cycle < 4) || ($urandom_range(0, 4999) == 0);

        // A request: mostly when the reference is idle, sometimes while busy
        if (!r.busy && $urandom_range(0, 3) == 0 || $urandom_range(0, 199) == 0) begin
            start    <= 1'b1;
            with_mss <= $urandom_range(0, 1);
            pl_len   <= ($urandom_range(0, 3) == 0) ? 16'd0 : 16'($urandom_range(1, 64));
            dst_mac  <= {$urandom, $urandom};
            src_mac  <= {$urandom, $urandom};
            ip_id    <= $urandom;
            src_ip   <= $urandom;
            dst_ip   <= $urandom;
            src_port <= $urandom;
            dst_port <= $urandom;
            seq      <= $urandom;
            ack      <= $urandom;
            flags    <= $urandom;
            window   <= $urandom;
            mss      <= $urandom;
            salt     <= $urandom;
        end
        else begin
            start <= 1'b0;
        end

        // Backpressure, its pattern changing from time to time
        if ($urandom_range(0, 999) == 0) ready_mode <= $urandom_range(0, 2);
        case (ready_mode)
            1:       m_axi_tready <= 1'b1;
            2:       m_axi_tready <= ($urandom_range(0, 7) == 0);
            default: m_axi_tready <= ($urandom_range(0, 1) == 0);
        endcase
    end

    //-------------------------------------------
    // Comparison and coverage
    //-------------------------------------------
    int dec_errors = 0;          // cycles where the decoded-flag variant differs
    int reg_errors = 0;          // cycles where the registered-flag variant differs
    int unr_errors = 0;          // cycles where the unrolled variant differs on the interface
    int errors = 0;              // total, coverage holes included
    int edges [0:3][0:3];        // reference transitions, from state x to y
    int frames = 0;              // frames the reference ended on tlast
    int mss_frames = 0;          // of which with the MSS option
    int payload_frames = 0;      // of which with a payload

    always @(posedge clock) begin
        if (!sreset) begin
            if (d !== r) begin
                if (dec_errors < 10)
                    $display("cycle %0d: lw_dec differs, ref %h, lw_dec %h", cycle, r, d);
                dec_errors = dec_errors + 1;
            end
            if (g !== r) begin
                if (reg_errors < 10)
                    $display("cycle %0d: lw_reg differs, ref %h, lw_reg %h", cycle, r, g);
                reg_errors = reg_errors + 1;
            end
            if (!same_contract(r, u, ref_inst.state == ref_inst.SUM ||
                                     ref_inst.state == ref_inst.PAYLOAD)) begin
                if (unr_errors < 10)
                    $display("cycle %0d: lw_unr differs, ref %h, lw_unr %h", cycle, r, u);
                unr_errors = unr_errors + 1;
            end
            edges[int'(ref_inst.state)][int'(ref_inst.next_state)] += 1;
            if (r.tvalid && r.tlast && m_axi_tready) begin
                frames         += 1;
                mss_frames     += ref_inst.with_mss_q;
                payload_frames += (ref_inst.pl_len_q != 16'd0);
            end
        end
    end

    initial begin
        int holes;
        for (int i = 0; i < 4; i++)
            for (int j = 0; j < 4; j++) edges[i][j] = 0;
        wait (cycle == CYCLES);
        $display("tcp_tx_frame_lw_tb: %0d cycles, %0d frames, %0d with MSS, %0d with payload",
                 CYCLES, frames, mss_frames, payload_frames);
        $display("  mismatching cycles: lw_dec %0d, lw_reg %0d, lw_unr %0d",
                 dec_errors, reg_errors, unr_errors);
        // State 0..3: IDLE, SUM, HEADER, PAYLOAD
        $display("  exits: IDLE>SUM %0d IDLE>HDR %0d SUM>HDR %0d HDR>PL %0d HDR>IDLE %0d PL>IDLE %0d",
                 edges[0][1], edges[0][2], edges[1][2], edges[2][3], edges[2][0], edges[3][0]);
        errors = dec_errors + reg_errors + unr_errors;
        holes = 0;
        if (edges[0][1] == 0 || edges[0][2] == 0 || edges[1][2] == 0 || edges[2][3] == 0 ||
            edges[2][0] == 0 || edges[3][0] == 0 || mss_frames == 0 || payload_frames == 0 ||
            mss_frames == frames)
            holes += 1;
        if (holes != 0) $display("  coverage: %0d hole(s)", holes);
        errors += holes;
        if (errors == 0)
            $display("tcp_tx_frame_lw_tb: ALL TESTS PASSED");
        else
            $display("tcp_tx_frame_lw_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

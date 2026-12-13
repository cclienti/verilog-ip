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
// Title         : TCP Receive Segment Parser, lockstep bench of the lowered
//                 variants
//-----------------------------------------------------------------------------
// File          : tcp_rx_parser_lw_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-12
//-----------------------------------------------------------------------------
// Description :
// The hand-written tcp_rx_parser is the reference. The two variants lowered
// by verilower from their behavioural sources -- tcp_rx_parser_lw_dec, its
// flags decoded from the state, and tcp_rx_parser_lw_reg, its flags
// registered -- receive the same inputs, and every output bit of each is
// compared with the reference on every cycle out of reset, the registers
// none of them resets included: they must hold the same values through a
// reset pulse.
//
// The stimulus is random within the parser's contract -- a segment ends on
// its tlast at or before s_length bytes -- and aims at every path: segments
// shorter than a header, data offsets below 5 or past s_length, option
// bytes drawn from a set that walks NOP, EOL, MSS, short lengths and long
// skips, half the segments with a checksum that verifies, tuser, valid
// gaps, payload backpressure and reset pulses mid-segment. The reference's
// state transitions and option-walk steps are counted; one never taken is
// an error.

`timescale 1 ns / 100 ps

module tcp_rx_parser_lw_tb;

    localparam int CYCLES  = 1_000_000;
    localparam int MAX_SEG = 96;               // longest segment generated

    logic        clock = 1'b0;                 // 100 MHz
    logic        sreset = 1'b1;                // synchronous reset, random pulses
    logic [7:0]  s_axi_tdata = 8'h00;          // segment byte, shared input
    logic        s_axi_tuser = 1'b0;           // segment error, shared input
    logic        s_axi_tvalid = 1'b0;          // byte valid, shared input
    logic        s_axi_tlast = 1'b0;           // last byte, shared input
    logic [31:0] s_src_ip = 32'h0;             // pseudo-header source, per segment
    logic [31:0] s_dst_ip = 32'h0;             // pseudo-header destination, per segment
    logic [15:0] s_length = 16'd0;             // announced length, per segment
    logic        m_pl_tready = 1'b0;           // payload sink ready, random

    // Every output of one side
    typedef struct packed {
        logic        tready;
        logic [7:0]  pl_tdata;
        logic        pl_tvalid, pl_tlast, pl_tuser;
        logic [15:0] src_port, dst_port;
        logic [31:0] seq_num, ack_num;
        logic [7:0]  flags;
        logic [15:0] window, urgent, mss, payload_len;
        logic        hdr_valid, seg_done, seg_ok;
    } outs_t;

    outs_t r;                    // reference, hand-written
    outs_t d;                    // lowered, decoded flags
    outs_t g;                    // lowered, registered flags
    logic  ref_tready;           // the reference's ready, for the driver

    assign ref_tready = r.tready;

    always #5 clock = !clock;

    tcp_rx_parser ref_inst (
        .clock(clock), .sreset(sreset),
        .s_axi_tdata(s_axi_tdata), .s_axi_tuser(s_axi_tuser), .s_axi_tvalid(s_axi_tvalid),
        .s_axi_tlast(s_axi_tlast), .s_axi_tready(r.tready),
        .s_src_ip(s_src_ip), .s_dst_ip(s_dst_ip), .s_length(s_length),
        .m_pl_tdata(r.pl_tdata), .m_pl_tvalid(r.pl_tvalid), .m_pl_tlast(r.pl_tlast),
        .m_pl_tuser(r.pl_tuser), .m_pl_tready(m_pl_tready),
        .src_port(r.src_port), .dst_port(r.dst_port), .seq_num(r.seq_num),
        .ack_num(r.ack_num), .flags(r.flags), .window(r.window), .urgent(r.urgent),
        .mss(r.mss), .payload_len(r.payload_len),
        .hdr_valid(r.hdr_valid), .seg_done(r.seg_done), .seg_ok(r.seg_ok));

    tcp_rx_parser_lw_dec dec_inst (
        .clock(clock), .sreset(sreset),
        .s_axi_tdata(s_axi_tdata), .s_axi_tuser(s_axi_tuser), .s_axi_tvalid(s_axi_tvalid),
        .s_axi_tlast(s_axi_tlast), .s_axi_tready(d.tready),
        .s_src_ip(s_src_ip), .s_dst_ip(s_dst_ip), .s_length(s_length),
        .m_pl_tdata(d.pl_tdata), .m_pl_tvalid(d.pl_tvalid), .m_pl_tlast(d.pl_tlast),
        .m_pl_tuser(d.pl_tuser), .m_pl_tready(m_pl_tready),
        .src_port(d.src_port), .dst_port(d.dst_port), .seq_num(d.seq_num),
        .ack_num(d.ack_num), .flags(d.flags), .window(d.window), .urgent(d.urgent),
        .mss(d.mss), .payload_len(d.payload_len),
        .hdr_valid(d.hdr_valid), .seg_done(d.seg_done), .seg_ok(d.seg_ok));

    tcp_rx_parser_lw_reg reg_inst (
        .clock(clock), .sreset(sreset),
        .s_axi_tdata(s_axi_tdata), .s_axi_tuser(s_axi_tuser), .s_axi_tvalid(s_axi_tvalid),
        .s_axi_tlast(s_axi_tlast), .s_axi_tready(g.tready),
        .s_src_ip(s_src_ip), .s_dst_ip(s_dst_ip), .s_length(s_length),
        .m_pl_tdata(g.pl_tdata), .m_pl_tvalid(g.pl_tvalid), .m_pl_tlast(g.pl_tlast),
        .m_pl_tuser(g.pl_tuser), .m_pl_tready(m_pl_tready),
        .src_port(g.src_port), .dst_port(g.dst_port), .seq_num(g.seq_num),
        .ack_num(g.ack_num), .flags(g.flags), .window(g.window), .urgent(g.urgent),
        .mss(g.mss), .payload_len(g.payload_len),
        .hdr_valid(g.hdr_valid), .seg_done(g.seg_done), .seg_ok(g.seg_ok));

    //-------------------------------------------
    // Segment generation
    //-------------------------------------------
    logic [7:0]  seg [0:MAX_SEG-1];            // bytes of the segment being sent
    int          seg_len = 0;                  // its length, 0 when none is pending
    int          pos = 0;                      // index of the byte on the bus

    // An option byte: NOP, EOL, the MSS kind, its length, short and long
    // lengths, or anything
    function automatic logic [7:0] option_byte();
        int r;
        r = $urandom_range(0, 99);
        if (r < 20) return 8'h01;
        if (r < 30) return 8'h00;
        if (r < 45) return 8'h02;
        if (r < 65) return 8'h04;
        if (r < 75) return 8'($urandom_range(0, 3));
        if (r < 85) return 8'($urandom_range(5, 12));
        return 8'($urandom);
    endfunction

    // Ones'-complement sum of the pseudo-header and the segment bytes
    function automatic logic [15:0] tcp_sum(int len);
        logic [31:0] sum;
        sum = 32'(s_src_ip[31:16]) + 32'(s_src_ip[15:0]) + 32'(s_dst_ip[31:16])
            + 32'(s_dst_ip[15:0]) + 32'd6 + 32'(s_length);
        for (int i = 0; i < len; i += 2)
            sum += 32'({seg[i], (i + 1 < len) ? seg[i + 1] : 8'h00});
        while (sum[31:16] != 0) sum = 32'(sum[15:0]) + 32'(sum[31:16]);
        return sum[15:0];
    endfunction

    // A fresh segment in seg[], s_length and the pseudo-header addresses
    task automatic new_segment();
        int hl, doff;
        seg_len = ($urandom_range(0, 9) == 0) ? $urandom_range(1, 19)
                                              : $urandom_range(20, MAX_SEG);
        s_length <= 16'(seg_len + (($urandom_range(0, 7) == 0) ? $urandom_range(0, 3) : 0));
        s_src_ip <= $urandom;
        s_dst_ip <= $urandom;
        for (int i = 0; i < MAX_SEG; i++) seg[i] = 8'($urandom);
        // Data offset: mostly a header that fits, with options half the time
        if ($urandom_range(0, 4) == 0) doff = $urandom_range(0, 15);
        else if (seg_len >= 24 && $urandom_range(0, 1) == 0)
            doff = $urandom_range(6, (seg_len / 4 < 15) ? seg_len / 4 : 15);
        else doff = 5;
        seg[12] = {4'(doff), seg[12][3:0]};
        hl = doff * 4;
        for (int i = 20; i < hl && i < seg_len; i++) seg[i] = option_byte();
    endtask

    // Patch the checksum field so the segment verifies. Called once the
    // nonblocking s_length/s_*_ip drives have landed.
    task automatic fix_checksum();
        logic [15:0] csum;
        if (seg_len < 18) return;
        seg[16] = 8'h00;
        seg[17] = 8'h00;
        csum    = ~tcp_sum(seg_len);
        seg[16] = csum[15:8];
        seg[17] = csum[7:0];
    endtask

    //-------------------------------------------
    // Driver: inputs change right after the edge, through nonblocking
    // drives, so both sides sample the same values on the next edge. A
    // byte stays on the bus until the reference consumes it.
    //-------------------------------------------
    int  cycle = 0;              // cycles since time 0
    int  gap = 0;                // idle cycles before the next segment
    bit  fix_pending = 0;        // the new segment's checksum is still to patch

    always @(posedge clock) begin
        cycle <= cycle + 1;
        sreset <= (cycle < 4) || ($urandom_range(0, 29_999) == 0);
        m_pl_tready <= ($urandom_range(0, 3) != 0);

        if (sreset) begin
            seg_len = 0;
            s_axi_tvalid <= 1'b0;
        end
        else begin
            if (s_axi_tvalid && ref_tready) begin
                pos = pos + 1;
                if (pos == seg_len) seg_len = 0;
            end
            if (seg_len == 0 && !fix_pending) begin
                new_segment();
                pos = 0;
                fix_pending = ($urandom_range(0, 1) == 0);
                gap = fix_pending ? 1 : $urandom_range(0, 2);
            end
            else if (fix_pending) begin
                fix_checksum();
                fix_pending = 0;
            end
            if (gap > 0) begin
                gap = gap - 1;
                s_axi_tvalid <= 1'b0;
            end
            else if (!fix_pending && seg_len != 0 &&
                     (s_axi_tvalid && !ref_tready || $urandom_range(0, 4) != 0)) begin
                s_axi_tvalid <= 1'b1;
                s_axi_tdata  <= seg[pos];
                s_axi_tlast  <= (pos == seg_len - 1);
                s_axi_tuser  <= ($urandom_range(0, 499) == 0);
            end
            else begin
                s_axi_tvalid <= 1'b0;
            end
        end
    end

    //-------------------------------------------
    // Comparison and coverage
    //-------------------------------------------
    int dec_errors = 0;          // cycles where the decoded-flag variant differs
    int reg_errors = 0;          // cycles where the registered-flag variant differs
    int errors = 0;              // total, coverage holes included
    int edges [0:7][0:7];        // reference transitions, from state x to y
    int opt_steps [0:7];         // option-walk bytes per reference opt_state
    int hdr_valids = 0;          // hdr_valid pulses of the reference
    int seg_oks = 0;             // seg_ok pulses of the reference
    int seg_dones = 0;           // seg_done pulses of the reference
    int mss_seen = 0;            // segments that carried a non-zero MSS at seg_done
    int payload_bytes = 0;       // payload bytes the reference streamed out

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
            edges[int'(ref_inst.state)][int'(ref_inst.next_state)] += 1;
            if (ref_inst.state == ref_inst.OPTIONS && ref_inst.beat)
                opt_steps[int'(ref_inst.opt_state)] += 1;
            hdr_valids    += r.hdr_valid;
            seg_oks       += r.seg_ok;
            seg_dones     += r.seg_done;
            payload_bytes += (r.pl_tvalid && m_pl_tready);
            if (r.seg_done && r.mss != 16'h0) mss_seen += 1;
        end
    end

    initial begin
        int holes;
        for (int i = 0; i < 8; i++) begin
            opt_steps[i] = 0;
            for (int j = 0; j < 8; j++) edges[i][j] = 0;
        end
        wait (cycle == CYCLES);
        $display("tcp_rx_parser_lw_tb: %0d cycles, %0d segments ended, %0d headers, %0d valid, %0d with MSS, %0d payload bytes",
                 CYCLES, seg_dones, hdr_valids, seg_oks, mss_seen, payload_bytes);
        $display("  mismatching cycles: lw_dec %0d, lw_reg %0d", dec_errors, reg_errors);
        // State 0..4: IDLE, HEADER, OPTIONS, PAYLOAD, DROP
        $display("  exits: IDLE>IDLE %0d IDLE>HDR %0d HDR>IDLE %0d HDR>OPT %0d HDR>PL %0d HDR>DROP %0d",
                 edges[0][0], edges[0][1], edges[1][0], edges[1][2], edges[1][3], edges[1][4]);
        $display("         OPT>IDLE %0d OPT>PL %0d PL>IDLE %0d DROP>IDLE %0d",
                 edges[2][0], edges[2][3], edges[3][0], edges[4][0]);
        // opt_state 0..5: TYPE, LEN, SKIP, MSS_HI, MSS_LO, EOL
        $display("  option bytes: TYPE %0d LEN %0d SKIP %0d MSS_HI %0d MSS_LO %0d EOL %0d",
                 opt_steps[0], opt_steps[1], opt_steps[2], opt_steps[3], opt_steps[4], opt_steps[5]);
        errors = dec_errors + reg_errors;
        holes = 0;
        foreach (opt_steps[i]) if (i < 6 && opt_steps[i] == 0) holes += 1;
        if (edges[0][1] == 0 || edges[1][0] == 0 || edges[1][2] == 0 || edges[1][3] == 0 ||
            edges[1][4] == 0 || edges[2][0] == 0 || edges[2][3] == 0 || edges[3][0] == 0 ||
            edges[4][0] == 0 || seg_oks == 0 || hdr_valids == 0 || mss_seen == 0)
            holes += 1;
        if (holes != 0) $display("  coverage: %0d hole(s)", holes);
        errors += holes;
        if (errors == 0)
            $display("tcp_rx_parser_lw_tb: ALL TESTS PASSED");
        else
            $display("tcp_rx_parser_lw_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

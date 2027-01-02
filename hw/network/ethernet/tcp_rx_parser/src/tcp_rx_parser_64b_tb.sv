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
// Title         : TCP Receive Segment Parser, 64-bit stream, testbench
//-----------------------------------------------------------------------------
// File          : tcp_rx_parser_64b_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: Segments built with tcp_model_pkg go in eight bytes a
// beat, with or without gaps, and with or without a cycle between two
// of them. A scoreboard holds what each must produce: the verdict at
// seg_done, the fields and side-bands beside it when the segment is
// valid, the number of hdr_valid pulses so far, and the payload of
// every valid segment, which must come out in order, from lane 0,
// undoomed. A doomed payload frame is dropped and an undoomed one that
// was not expected is an error.
//
// Directed cases: each kind of segment, every header length from 20 to
// 60 bytes against every payload length from 0 to 20, an MSS option
// first and not first, a data offset under 5 and past the segment, a
// damaged byte at every position, tuser on each beat, a stream a byte
// or a beat off s_length with a checksum that still verifies, and
// segments under 20 bytes. Random segments close it.
//
// Reports tcp_rx_parser_64b_tb: ALL TESTS PASSED or N ERROR(S).

`timescale 1 ns / 100 ps

module tcp_rx_parser_64b_tb;
    import tcp_model_pkg::*;

    localparam int MAX_SEGS  = 4096;
    localparam int MAX_BYTES = 400000;
    localparam int NB_RANDOM = 1200;

    logic        clock;
    logic        sreset;

    logic [63:0] s_tdata;
    logic [7:0]  s_tkeep;
    logic        s_tuser, s_tvalid, s_tlast, s_tready;
    logic [31:0] s_src_ip, s_dst_ip;
    logic [15:0] s_length;
    logic [47:0] s_src_mac;

    logic [63:0] pl_tdata;
    logic [7:0]  pl_tkeep;
    logic        pl_tvalid, pl_tlast, pl_tuser;

    logic [15:0] src_port, dst_port, window, urgent, mss, payload_len;
    logic [31:0] seq_num, ack_num, m_src_ip, m_dst_ip;
    logic [47:0] m_src_mac;
    logic [7:0]  flags;
    logic        hdr_valid, seg_done, seg_ok;

    integer errors = 0;
    integer checks = 0;

    tcp_rx_parser_64b dut (
        .clock (clock), .sreset (sreset),
        .s_axi_tdata (s_tdata), .s_axi_tkeep (s_tkeep), .s_axi_tuser (s_tuser),
        .s_axi_tvalid (s_tvalid), .s_axi_tlast (s_tlast), .s_axi_tready (s_tready),
        .s_src_ip (s_src_ip), .s_dst_ip (s_dst_ip), .s_length (s_length), .s_src_mac (s_src_mac),
        .m_pl_tdata (pl_tdata), .m_pl_tkeep (pl_tkeep), .m_pl_tvalid (pl_tvalid),
        .m_pl_tlast (pl_tlast), .m_pl_tuser (pl_tuser),
        .src_port (src_port), .dst_port (dst_port), .seq_num (seq_num), .ack_num (ack_num),
        .flags (flags), .window (window), .urgent (urgent), .mss (mss), .payload_len (payload_len),
        .m_src_ip (m_src_ip), .m_dst_ip (m_dst_ip), .m_src_mac (m_src_mac),
        .hdr_valid (hdr_valid), .seg_done (seg_done), .seg_ok (seg_ok)
    );

    initial clock = 0;
    always #10 clock = !clock;

    task automatic check(input bit ok, input string what);
        checks = checks + 1;
        if (!ok) begin errors = errors + 1; $error("%s", what); end
    endtask

    //----------------------------------------------------------------
    // Scoreboard
    //----------------------------------------------------------------
    logic         e_ok      [0:MAX_SEGS-1];
    integer       e_hv      [0:MAX_SEGS-1]; // hdr_valid pulses up to this segment included
    logic [167:0] e_fields  [0:MAX_SEGS-1]; // ports, seq, ack, flags, window, urgent, mss, length
    logic [111:0] e_side    [0:MAX_SEGS-1]; // source IP, destination IP, source MAC
    integer       nb_sent = 0;
    integer       hv_sent = 0;

    logic [7:0]   gp_mem    [0:MAX_BYTES-1]; // expected payloads, end to end
    integer       gp_off    [0:MAX_SEGS-1];
    integer       gp_len    [0:MAX_SEGS-1];
    integer       gp_sent = 0;
    integer       gp_fill = 0;

    integer       nb_done = 0;
    integer       hv_seen = 0;
    integer       gp_seen = 0;
    integer       nb_doomed = 0;

    logic [7:0]   fbuf [0:8191];
    integer       fn = 0;
    integer       nk;
    logic         open_q = 1'b0;   // hdr_valid went by and seg_done has not
    logic         done_prev = 1'b0;
    logic         in_frame = 1'b0;

    always @(posedge clock) begin
        if (!sreset) begin
            if (hdr_valid) hv_seen = hv_seen + 1;

            if (pl_tvalid) begin
                if (!in_frame && !(open_q || hdr_valid || done_prev)) begin
                    errors = errors + 1; $error("payload ahead of hdr_valid");
                end
                nk = 0;
                for (int l = 0; l < 8; l++) if (pl_tkeep[l]) nk = nk + 1;
                if (!pl_tlast && pl_tkeep != 8'hFF) begin
                    errors = errors + 1; $error("a payload beat that is not the last is not full");
                end
                if (nk == 0 || pl_tkeep != 8'((1 << nk) - 1)) begin
                    errors = errors + 1; $error("payload tkeep %02x is not a run from lane 0", pl_tkeep);
                end
                if (pl_tuser && !pl_tlast) begin
                    errors = errors + 1; $error("payload tuser ahead of the last beat");
                end
                for (int l = 0; l < nk; l++) begin fbuf[fn] = pl_tdata[8*l +: 8]; fn = fn + 1; end
                in_frame = !pl_tlast;
                if (pl_tlast) begin
                    if (!(seg_done || done_prev)) begin
                        errors = errors + 1; $error("last payload beat away from seg_done");
                    end
                    if (pl_tuser) begin
                        nb_doomed = nb_doomed + 1;
                    end
                    else if (gp_seen >= gp_sent) begin
                        errors = errors + 1; $error("a payload nobody expects, %0d bytes", fn);
                    end
                    else begin
                        checks = checks + 1;
                        if (fn != gp_len[gp_seen]) begin
                            errors = errors + 1;
                            $error("payload %0d: %0d bytes, %0d expected", gp_seen, fn, gp_len[gp_seen]);
                        end
                        else begin
                            for (int i = 0; i < fn; i++) begin
                                if (fbuf[i] !== gp_mem[gp_off[gp_seen] + i]) begin
                                    errors = errors + 1;
                                    $error("payload %0d: byte %0d is %02x, %02x expected", gp_seen, i,
                                           fbuf[i], gp_mem[gp_off[gp_seen] + i]);
                                    break;
                                end
                            end
                        end
                        gp_seen = gp_seen + 1;
                    end
                    fn = 0;
                end
            end

            if (seg_ok && !seg_done) begin
                errors = errors + 1; $error("seg_ok without seg_done");
            end
            if (seg_done) begin
                checks = checks + 1;
                if (nb_done >= nb_sent) begin
                    errors = errors + 1; $error("seg_done for a segment that was not sent");
                end
                else begin
                    if (seg_ok !== e_ok[nb_done]) begin
                        errors = errors + 1;
                        $error("segment %0d: seg_ok %0d, %0d expected", nb_done, seg_ok, e_ok[nb_done]);
                    end
                    if (hv_seen != e_hv[nb_done]) begin
                        errors = errors + 1;
                        $error("segment %0d: %0d hdr_valid pulses so far, %0d expected", nb_done,
                               hv_seen, e_hv[nb_done]);
                    end
                    if (e_ok[nb_done]) begin
                        if ({src_port, dst_port, seq_num, ack_num, flags, window, urgent, mss,
                             payload_len} !== e_fields[nb_done]) begin
                            errors = errors + 1;
                            $error("segment %0d: fields %042x, %042x expected", nb_done,
                                   {src_port, dst_port, seq_num, ack_num, flags, window, urgent, mss,
                                    payload_len}, e_fields[nb_done]);
                        end
                        if ({m_src_ip, m_dst_ip, m_src_mac} !== e_side[nb_done]) begin
                            errors = errors + 1; $error("segment %0d: side-bands differ", nb_done);
                        end
                    end
                end
                nb_done = nb_done + 1;
            end

            if (hdr_valid) open_q = 1'b1;
            if (seg_done)  open_q = 1'b0;
            done_prev = seg_done;
        end
    end

    //----------------------------------------------------------------
    // Driver. The bytes of seg go in as they are; announced is
    // s_length, the real size when negative; tuser_at the beat that
    // carries tuser, none when negative. No cycle is left after the
    // last beat: idle() does that.
    //----------------------------------------------------------------
    logic in_gaps = 1'b0;

    task automatic idle();
        @(negedge clock);
        s_tvalid = 1'b0; s_tlast = 1'b0; s_tuser = 1'b0;
        s_src_ip = $urandom; s_dst_ip = $urandom; s_src_mac = {$urandom, 16'($urandom)};
        s_length = 16'($urandom);
    endtask

    task automatic send(input bytes_t seg, input logic [31:0] sip, input logic [31:0] dip,
                        input integer announced, input integer tuser_at);
        integer      nbeats, held, ann, hl, i0;
        logic [47:0] mac;
        bit          sum_ok, ok, hv;
        logic [15:0] e_mss;
        logic [7:0]  b12;

        ann = announced < 0 ? seg.size() : announced;
        mac = {$urandom, 16'($urandom)};

        // What the parser must say
        b12    = seg.size() > 12 ? seg[12] : 8'h00;
        hl     = 4 * int'(b12[7:4]);
        sum_ok = csum_verifies({16'h0, sip[31:16]} + {16'h0, sip[15:0]}
                             + {16'h0, dip[31:16]} + {16'h0, dip[15:0]}
                             + 32'd6 + 32'(ann) + ones_sum(seg, 0, seg.size(), 32'h0));
        hv     = seg.size() >= 20 && hl >= 20 && hl <= ann;
        ok     = hv && sum_ok && tuser_at < 0 && ann == seg.size();
        e_mss  = 16'h0;
        if (hv && hl >= 24 && seg.size() >= 24 && seg[20] == 8'h02 && seg[21] == 8'h04)
            e_mss = {seg[22], seg[23]};

        if (hv) hv_sent = hv_sent + 1;
        e_ok[nb_sent] = ok;
        e_hv[nb_sent] = hv_sent;
        if (ok) begin
            e_fields[nb_sent] = {seg[0], seg[1], seg[2], seg[3], seg[4], seg[5], seg[6], seg[7],
                                 seg[8], seg[9], seg[10], seg[11], seg[13], seg[14], seg[15],
                                 seg[18], seg[19], e_mss, 16'(seg.size() - hl)};
            e_side[nb_sent]   = {sip, dip, mac};
            if (seg.size() > hl) begin
                gp_off[gp_sent] = gp_fill;
                gp_len[gp_sent] = seg.size() - hl;
                for (int i = hl; i < seg.size(); i++) begin gp_mem[gp_fill] = seg[i]; gp_fill = gp_fill + 1; end
                gp_sent = gp_sent + 1;
            end
        end
        nb_sent = nb_sent + 1;

        nbeats = (seg.size() + 7) / 8;
        for (int b = 0; b < nbeats; b++) begin
            @(negedge clock);
            while (in_gaps && $urandom_range(0, 3) == 0) begin
                s_tvalid = 1'b0;
                s_tdata  = {$urandom, $urandom};
                @(negedge clock);
            end
            held = (b == nbeats - 1) ? seg.size() - 8*b : 8;
            s_tvalid = 1'b1;
            for (int l = 0; l < 8; l++) begin
                s_tdata[8*l +: 8] = (l < held) ? seg[8*b + l] : 8'($urandom);
            end
            s_tlast   = (b == nbeats - 1);
            s_tkeep   = s_tlast ? 8'((1 << held) - 1) : 8'($urandom);
            s_tuser   = (b == tuser_at);
            s_src_ip  = sip; s_dst_ip = dip; s_src_mac = mac;
            s_length  = 16'(ann);
            #1;
            if (!s_tready) begin errors = errors + 1; $error("s_axi_tready low"); end
        end
    endtask

    function automatic tcp_hdr_t mkh(input logic [7:0] fl, input logic [15:0] m);
        tcp_hdr_t h = '0;
        h.src_ip   = 32'hc0a85a01;
        h.dst_ip   = 32'hc0a85a2a;
        h.src_port = 16'd51234;
        h.dst_port = 16'd23;
        h.seq      = 32'h1A2B3C4D;
        h.ack      = 32'h00001001;
        h.flags    = fl;
        h.window   = 16'd64240;
        h.urgent   = 16'h0000;
        h.mss      = m;
        return h;
    endfunction

    function automatic bytes_t random_bytes(input int n);
        bytes_t r = new[n];
        for (int i = 0; i < n; i++) r[i] = 8'($urandom);
        return r;
    endfunction

    // A segment with a header of hl bytes: opts after the 20 fixed
    // ones, padded with NOPs, then the payload. The checksum is the one
    // of a segment announced as ann bytes, the real size when negative.
    function automatic bytes_t build_opts(input tcp_hdr_t h, input int hl, input bytes_t opts,
                                          input bytes_t payload, input int ann);
        bytes_t      seg;
        logic [31:0] sum;
        logic [15:0] c;
        h.mss = 16'h0;
        seg = build_tcp(h, bytes_new(0));
        seg = bytes_cat(seg, opts);
        while (seg.size() < hl) seg = bytes_cat(seg, bytes_from_hex("01"));
        seg = bytes_cat(seg, payload);
        seg[12] = {4'(hl / 4), 4'h0};
        seg[16] = 8'h00; seg[17] = 8'h00;
        sum = {16'h0, h.src_ip[31:16]} + {16'h0, h.src_ip[15:0]}
            + {16'h0, h.dst_ip[31:16]} + {16'h0, h.dst_ip[15:0]}
            + 32'd6 + 32'(ann < 0 ? seg.size() : ann) + ones_sum(seg, 0, seg.size(), 32'h0);
        c = csum_fold(sum);
        seg[16] = c[15:8]; seg[17] = c[7:0];
        return seg;
    endfunction

    task automatic settle();
        idle();
        repeat (12) @(posedge clock);
    endtask

    //----------------------------------------------------------------
    // Test sequence
    //----------------------------------------------------------------
    tcp_hdr_t h;
    bytes_t   seg, pl, opts;
    integer   before_err;

    initial begin
        sreset = 1'b1;
        s_tvalid = 1'b0; s_tlast = 1'b0; s_tuser = 1'b0; s_tkeep = '0;
        s_tdata = '0; s_src_ip = 32'h0; s_dst_ip = 32'h0; s_length = 16'h0; s_src_mac = '0;
        repeat (4) @(negedge clock);
        sreset = 1'b0;

        // 1. Each kind
        h = mkh(F_SYN, 16'd1460);        send(build_tcp(h, bytes_new(0)), h.src_ip, h.dst_ip, -1, -1); settle();
        h = mkh(F_ACK, 16'h0);           send(build_tcp(h, bytes_new(0)), h.src_ip, h.dst_ip, -1, -1); settle();
        h = mkh(F_FIN | F_ACK, 16'h0);   send(build_tcp(h, bytes_new(0)), h.src_ip, h.dst_ip, -1, -1); settle();
        h = mkh(F_PSH | F_ACK, 16'h0);   send(build_tcp(h, bytes_from_hex("aa")), h.src_ip, h.dst_ip, -1, -1); settle();
        h = mkh(F_PSH | F_ACK, 16'h0);   send(build_tcp(h, bytes_from_hex("0102030405")), h.src_ip, h.dst_ip, -1, -1); settle();
        h = mkh(F_PSH | F_ACK, 16'h0);   send(build_tcp(h, bytes_pattern(1460, 8'h40)), h.src_ip, h.dst_ip, -1, -1); settle();
        check(nb_done == 6 && gp_seen == 3 && hv_seen == 6, "each kind: six segments, three payloads");

        // 2. A pseudo-header sum that reaches its top bits
        h = mkh(F_PSH | F_ACK, 16'h0);
        h.src_ip = 32'hFFFFFFFF; h.dst_ip = 32'hFFFF55E3;
        send(build_tcp(h, bytes_from_hex("aabbccdd")), h.src_ip, h.dst_ip, -1, -1);
        h.src_ip = 32'hFFFFFFFF; h.dst_ip = 32'hFFFFFFFF;
        send(build_tcp(h, random_bytes(33)), h.src_ip, h.dst_ip, -1, -1);
        settle();

        // 3. Every header length against every payload length, the
        //    options a run of NOPs, an MSS first, or an MSS behind a NOP
        for (int hl = 20; hl <= 60; hl += 4) begin
            for (int n = 0; n <= 20; n++) begin
                h = mkh(F_ACK, 16'h0);
                h.seq = $urandom; h.ack = $urandom;
                // No ternary on byte strings: Icarus cannot generate it
                opts = bytes_new(0);
                if ((hl / 4 + n) % 3 == 1 && hl >= 24) opts = bytes_from_hex("020405b4");
                if ((hl / 4 + n) % 3 == 2 && hl >= 28) opts = bytes_from_hex("01020405b4");
                send(build_opts(h, hl, opts, random_bytes(n), -1), h.src_ip, h.dst_ip, -1, -1);
                if ($urandom_range(0, 1) == 0) idle();
            end
        end
        settle();
        check(errors == 0, "header and payload lengths");

        // 4. A data offset under 5, and one past the segment
        h = mkh(F_PSH | F_ACK, 16'h0);
        seg = build_opts(h, 20, bytes_new(0), bytes_from_hex("aabbccdd"), -1);
        seg[12] = 8'h40;
        seg[16] = seg[16] ^ 8'h10;   // the checksum is corrected for the 0x10 taken off byte 12
        send(seg, h.src_ip, h.dst_ip, -1, -1); settle();
        seg = build_opts(h, 20, bytes_new(0), bytes_from_hex("aabbccdd"), -1);
        seg[12] = 8'h70;             // 28 bytes of header in a 24-byte segment
        seg[16] = seg[16] - 8'h20;
        send(seg, h.src_ip, h.dst_ip, -1, -1); settle();

        // 5. A damaged byte at every position of a 37-byte segment
        for (int at = 0; at < 37; at++) begin
            h = mkh(F_PSH | F_ACK, 16'h0);
            seg = build_opts(h, 24, bytes_from_hex("020405b4"), random_bytes(13), -1);
            seg[at] = seg[at] ^ 8'h01;
            send(seg, h.src_ip, h.dst_ip, -1, -1);
            if (at % 3 == 0) idle();
        end
        settle();

        // 6. tuser on each beat of a five-beat segment
        for (int b = 0; b < 5; b++) begin
            h = mkh(F_PSH | F_ACK, 16'h0);
            send(build_tcp(h, random_bytes(17)), h.src_ip, h.dst_ip, -1, b);
        end
        settle();

        // 7. A stream that does not hold what s_length says, its
        //    checksum made for s_length so that nothing else rejects it
        for (int k = 0; k < 6; k++) begin
            integer real_n, ann_n;
            h = mkh(F_PSH | F_ACK, 16'h0);
            real_n = 20 + 19;
            case (k)
                0: ann_n = real_n + 1;
                1: ann_n = real_n - 1;
                2: ann_n = real_n + 8;
                3: ann_n = real_n - 8;
                4: ann_n = real_n + 3;
                default: ann_n = real_n - 16;
            endcase
            send(build_opts(h, 20, bytes_new(0), random_bytes(19), ann_n), h.src_ip, h.dst_ip, ann_n, -1);
            settle();
        end
        // and a header cut short of what s_length says, at each size
        for (int n = 1; n < 20; n++) begin
            h = mkh(F_ACK, 16'h0);
            seg = build_opts(h, 20, bytes_new(0), random_bytes(8), 28);
            send(bytes_slice(seg, 0, n), h.src_ip, h.dst_ip, 28, -1);
            if (n % 2 == 0) idle();
        end
        settle();

        // 8. Segments under 20 bytes, announced as such
        for (int n = 1; n < 20; n++) begin
            send(random_bytes(n), 32'hc0a85a01, 32'hc0a85a2a, -1, -1);
        end
        settle();
        // the same with a checksum that verifies, its field the two
        // first bytes: only the missing header can reject them
        for (int n = 2; n < 20; n++) begin
            logic [15:0] c;
            seg = random_bytes(n);
            seg[0] = 8'h00; seg[1] = 8'h00;
            c = csum_fold({16'h0, 16'hc0a8} + {16'h0, 16'h5a01} + {16'h0, 16'hc0a8} + {16'h0, 16'h5a2a}
                          + 32'd6 + 32'(n) + ones_sum(seg, 0, n, 32'h0));
            seg[0] = c[15:8]; seg[1] = c[7:0];
            // behind a sound segment: nothing is left set by the one before
            h = mkh(F_ACK, 16'h0);
            send(build_tcp(h, random_bytes(n)), h.src_ip, h.dst_ip, -1, -1);
            send(seg, 32'hc0a85a01, 32'hc0a85a2a, -1, -1);
            if (n % 3 == 0) idle();
        end
        settle();
        h = mkh(F_PSH | F_ACK, 16'h0);
        send(build_tcp(h, bytes_from_hex("1122334455")), h.src_ip, h.dst_ip, -1, -1);
        // a payload that starts like an MSS option is not one
        send(build_tcp(h, bytes_from_hex("020405b4aabb")), h.src_ip, h.dst_ip, -1, -1);
        settle();

        // 9. Random segments, one in eight spoiled
        for (int i = 0; i < NB_RANDOM; i++) begin
            integer hl, n;
            if (i % 40 == 0) in_gaps = 1'($urandom);
            hl = 20 + 4 * ($urandom_range(0, 3) == 0 ? $urandom_range(0, 10) : 0);
            n  = $urandom_range(0, 4) == 0 ? 0 : $urandom_range(1, 150);
            h  = mkh(8'($urandom), 16'h0);
            h.src_ip = $urandom; h.dst_ip = $urandom; h.src_port = 16'($urandom);
            h.dst_port = 16'($urandom); h.seq = $urandom; h.ack = $urandom; h.window = 16'($urandom);
            h.urgent = 16'($urandom);
            opts = bytes_new(0);
            if (hl >= 24 && $urandom_range(0, 1) == 0) opts = bytes_from_hex("0204ffee");
            seg  = build_opts(h, hl, opts, random_bytes(n), -1);
            if (i % 8 == 3) seg[$urandom_range(0, seg.size() - 1)] ^= 8'h40;
            send(seg, h.src_ip, h.dst_ip, -1, -1);
            if ($urandom_range(0, 2) == 0) idle();
        end
        settle();
        repeat (20) @(posedge clock);

        check(nb_done == nb_sent, $sformatf("%0d seg_done for %0d segments", nb_done, nb_sent));
        check(gp_seen == gp_sent, $sformatf("%0d payloads for %0d expected", gp_seen, gp_sent));
        check(hv_seen == hv_sent, $sformatf("%0d hdr_valid for %0d expected", hv_seen, hv_sent));
        check(nb_doomed > 100, "doomed payloads were seen");

        $display("tcp_rx_parser_64b_tb: %0d checks, %0d segments, %0d payloads, %0d doomed",
                 checks, nb_sent, gp_seen, nb_doomed);
        if (errors == 0) $display("tcp_rx_parser_64b_tb: ALL TESTS PASSED");
        else             $display("tcp_rx_parser_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    initial begin
        #200_000_000;
        $display("tcp_rx_parser_64b_tb: watchdog, 1 ERROR(S)");
        $finish;
    end

endmodule

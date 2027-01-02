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
// Title         : TCP Transmit Frame Builder, 64-bit stream, testbench
//-----------------------------------------------------------------------------
// File          : tcp_tx_frame_64b_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: Requests segments of every kind and of random fields
// and payloads, feeds each payload as a stream with gaps, and keeps
// for each the frame tcp_model_pkg.build_frame -- an independent
// stack -- builds from the same fields. A monitor collects what
// leaves under random backpressure and compares it byte for byte with
// the oldest frame owed, then parses it back with parse_frame, which
// verifies both checksums on its own.
//
// Requests are made as soon as ready allows, so that a segment is
// staged while others leave, and with start held against a low ready.
// The fields on the request inputs are scrambled as soon as start is
// taken. Every beat but the last must be full, the last one held from
// lane 0, and a stalled beat must not change. The first payload beat
// is at times presented with the request or before it, as a source
// may: it must be taken once, after the request. Some segments have
// their window and their identification chosen so that the folded
// sums carry, which random fields do once in a thousand frames.
//
// Reports tcp_tx_frame_64b_tb: ALL TESTS PASSED or N ERROR(S).

`timescale 1 ns / 100 ps

module tcp_tx_frame_64b_tb;
    import tcp_model_pkg::*;

    localparam int LOG2_DEPTH = 6;     // 64 beats: payloads up to 512 bytes
    localparam int MAX_PL     = 8 << LOG2_DEPTH;
    localparam int SLOTS      = 16;    // frames owed at once, at most
    localparam int MAX_FRAME  = 1024;

    //----------------------------------------------------------------
    // Signals
    //----------------------------------------------------------------
    logic        clock;
    logic        sreset;

    logic        start;
    logic        ready;
    logic        with_mss;
    logic [15:0] pl_len;
    logic [47:0] dst_mac, src_mac;
    logic [15:0] ip_id;
    logic [31:0] src_ip, dst_ip;
    logic [15:0] src_port, dst_port;
    logic [31:0] seq, ack;
    logic [7:0]  flags;
    logic [15:0] window, mss;
    logic        done;
    logic [63:0] s_tdata;
    logic [7:0]  s_tkeep;
    logic        s_tvalid, s_tlast, s_tready;
    logic [63:0] m_tdata;
    logic [7:0]  m_tkeep;
    logic        m_tuser, m_tvalid, m_tlast, m_tready;

    integer      errors = 0;
    integer      checks = 0;

    //----------------------------------------------------------------
    // DUT
    //----------------------------------------------------------------
    tcp_tx_frame_64b #(
        .LOG2_DEPTH  (LOG2_DEPTH),
        .LOG2_FRAMES (2)
    ) dut (
        .clock        (clock),
        .sreset       (sreset),
        .start        (start),
        .ready        (ready),
        .with_mss     (with_mss),
        .pl_len       (pl_len),
        .dst_mac      (dst_mac),
        .src_mac      (src_mac),
        .ip_id        (ip_id),
        .src_ip       (src_ip),
        .dst_ip       (dst_ip),
        .src_port     (src_port),
        .dst_port     (dst_port),
        .seq          (seq),
        .ack          (ack),
        .flags        (flags),
        .window       (window),
        .mss          (mss),
        .done         (done),
        .s_pl_tdata   (s_tdata),
        .s_pl_tkeep   (s_tkeep),
        .s_pl_tvalid  (s_tvalid),
        .s_pl_tlast   (s_tlast),
        .s_pl_tready  (s_tready),
        .m_axi_tdata  (m_tdata),
        .m_axi_tkeep  (m_tkeep),
        .m_axi_tuser  (m_tuser),
        .m_axi_tvalid (m_tvalid),
        .m_axi_tlast  (m_tlast),
        .m_axi_tready (m_tready)
    );

    //----------------------------------------------------------------
    // Clock and reset
    //----------------------------------------------------------------
    initial begin
        clock      = 0;
        sreset     = 1;
        #40 sreset = 0;
    end

    always #10 clock = !clock;

    task automatic check(input bit ok, input string what);
        checks = checks + 1;
        if (!ok) begin errors = errors + 1; $error("%s", what); end
    endtask

    //----------------------------------------------------------------
    // The frames owed, oldest first
    //----------------------------------------------------------------
    logic [7:0]   exp_mem [0:SLOTS-1][0:MAX_FRAME-1];
    integer       exp_len [0:SLOTS-1];
    logic [159:0] exp_name [0:SLOTS-1];
    integer       exp_wr = 0;
    integer       exp_rd = 0;
    integer       owed   = 0;   // requests made and not yet seen leaving
    integer       frames = 0;   // frames seen
    integer       dones  = 0;   // done pulses
    integer       s_acc  = 0;   // payload beats the builder took
    integer       s_sent = 0;   // payload beats the sender gave

    //----------------------------------------------------------------
    // Output: ready registered off the clock, a monitor on the edge
    //----------------------------------------------------------------
    integer     ready_mode = 0; // 0 always, 1 two in three, 2 one in four
    logic [7:0] cap [0:MAX_FRAME-1];
    integer     capn = 0;
    logic [63:0] st_data;
    logic [7:0]  st_keep;
    logic        st_last;
    logic        st_pending = 1'b0;
    bytes_t      capd;
    tcp_hdr_t    parsed;
    string       perr;
    bit          pok;

    always_ff @(posedge clock) begin
        if (sreset) begin
            m_tready <= 1'b0;
        end
        else begin
            case (ready_mode)
                0:       m_tready <= 1'b1;
                1:       m_tready <= $urandom_range(0, 2) != 0;
                default: m_tready <= $urandom_range(0, 3) == 0;
            endcase
        end
    end

    always @(posedge clock) begin : monitor
        integer nk;
        bit     same;
        if (!sreset) begin
            if (done) dones = dones + 1;
            if (s_tvalid && s_tready) s_acc = s_acc + 1;
            if (st_pending && (!m_tvalid || m_tdata !== st_data || m_tkeep !== st_keep
                               || m_tlast !== st_last)) begin
                errors = errors + 1; $error("a stalled beat changed");
            end
            st_pending <= m_tvalid && !m_tready;
            st_data    <= m_tdata;
            st_keep    <= m_tkeep;
            st_last    <= m_tlast;

            if (m_tvalid && m_tready) begin
                if (m_tuser !== 1'b0) begin errors = errors + 1; $error("tuser is set"); end
                nk = 0;
                for (int l = 0; l < 8; l++) if (m_tkeep[l]) nk = nk + 1;
                if (m_tlast ? (nk == 0 || m_tkeep != 8'((1 << nk) - 1)) : m_tkeep !== 8'hFF) begin
                    errors = errors + 1; $error("tkeep %02x, tlast %0d", m_tkeep, m_tlast);
                end
                for (int l = 0; l < 8; l++) begin
                    if (m_tkeep[l] && capn < MAX_FRAME) begin
                        cap[capn] = m_tdata[8*l +: 8];
                        capn = capn + 1;
                    end
                end
                if (m_tlast) begin
                    frames = frames + 1;
                    if (owed == 0) begin
                        errors = errors + 1; $error("a frame nobody asked for");
                    end
                    else begin
                        same = capn == exp_len[exp_rd];
                        for (int i = 0; i < capn && same; i++)
                            if (cap[i] !== exp_mem[exp_rd][i]) same = 1'b0;
                        capd = new[capn];
                        for (int i = 0; i < capn; i++) capd[i] = cap[i];
                        checks = checks + 1;
                        if (!same) begin
                            errors = errors + 1;
                            $error("%0s: frame %0d differs, %0d bytes for %0d\n  emit %s",
                                   exp_name[exp_rd], frames, capn, exp_len[exp_rd], bytes_hex(capd));
                        end
                        parse_frame(capd, parsed, perr, pok);
                        checks = checks + 1;
                        if (!pok) begin
                            errors = errors + 1;
                            $error("%0s: frame %0d does not parse: %s", exp_name[exp_rd], frames, perr);
                        end
                        exp_rd = (exp_rd + 1) % SLOTS;
                        owed   = owed - 1;
                    end
                    capn = 0;
                end
            end
        end
    end

    //----------------------------------------------------------------
    // One request and its payload
    //   fill: 0 random bytes, 1 all ones (the largest sums), 2 zeros,
    //         3 random, the window and the identification chosen so
    //         that the low half of each sum is all ones: the fold
    //         carries
    //   early: the first payload beat is presented with the request
    //   hold: cycles start is raised before the fields are right,
    //         which a low ready must cover
    //----------------------------------------------------------------
    task automatic scramble;
        with_mss = 1'($urandom());  pl_len = 16'($urandom());
        dst_mac = 48'({$urandom(), $urandom()});  src_mac = 48'({$urandom(), $urandom()});
        ip_id = 16'($urandom());  src_ip = $urandom();  dst_ip = $urandom();
        src_port = 16'($urandom());  dst_port = 16'($urandom());
        seq = $urandom();  ack = $urandom();  flags = 8'($urandom());
        window = 16'($urandom());  mss = 16'($urandom());
    endtask

    task automatic send(input logic [159:0] name, input bit wm, input int n,
                        input logic [7:0] fl, input int fill, input int gaps,
                        input bit early = 1'b0);
        tcp_hdr_t h;
        bytes_t   payload;
        bytes_t   golden;
        integer   guard, sent, k;
        logic [31:0] raw;
        bit       pre;

        h = '0;
        h.dst_mac  = fill == 1 ? '1 : 48'({$urandom(), $urandom()});
        h.src_mac  = 48'({$urandom(), $urandom()});
        h.ip_id    = fill == 1 ? '1 : 16'($urandom());
        h.df       = 1'b1;
        h.ttl      = 8'd64;
        h.src_ip   = fill == 1 ? '1 : $urandom();
        h.dst_ip   = fill == 1 ? '1 : $urandom();
        h.src_port = fill == 1 ? '1 : 16'($urandom());
        h.dst_port = fill == 1 ? '1 : 16'($urandom());
        h.seq      = fill == 1 ? '1 : $urandom();
        h.ack      = fill == 1 ? '1 : $urandom();
        h.flags    = fl;
        h.window   = fill == 1 ? '1 : 16'($urandom());
        h.urgent   = 16'h0000;
        // The option goes with a segment without payload only
        h.mss      = (wm && n == 0) ? (fill == 1 ? 16'hFFFF : 16'($urandom_range(1, 65535))) : 16'h0000;
        if (fill == 2) begin
            h.src_ip = '0; h.dst_ip = '0; h.src_port = '0; h.dst_port = '0;
            h.seq = '0; h.ack = '0; h.window = '0; h.ip_id = '0; h.flags = '0;
        end

        payload = new[n];
        for (int i = 0; i < n; i++)
            payload[i] = fill == 1 ? 8'hFF : (fill == 2 ? 8'h00 : 8'($urandom()));
        golden = build_frame(h, payload);
        if (fill == 3) begin
            // TCP: pseudo-header and segment, but the window and the checksum
            raw = 32'd6 + 32'(golden.size() - 34);
            for (int i = 26; i < golden.size(); i += 2) begin
                if (i != 48 && i != 50)
                    raw = raw + 32'({golden[i], i + 1 < golden.size() ? golden[i+1] : 8'h00});
            end
            h.window = 16'hFFFF - raw[15:0];
            // IPv4 header, but the identification and the checksum
            raw = '0;
            for (int i = 14; i < 34; i += 2) begin
                if (i != 18 && i != 24) raw = raw + 32'({golden[i], golden[i+1]});
            end
            h.ip_id = 16'hFFFF - raw[15:0];
            golden = build_frame(h, payload);
        end

        // No more frames owed than there are slots
        guard = 0;
        while (owed >= SLOTS - 1 && guard < 20000) begin @(posedge clock); guard = guard + 1; end

        @(negedge clock);
        for (int i = 0; i < golden.size(); i++) exp_mem[exp_wr][i] = golden[i];
        exp_len[exp_wr]  = golden.size();
        exp_name[exp_wr] = name;
        exp_wr = (exp_wr + 1) % SLOTS;
        owed   = owed + 1;

        with_mss = wm;  pl_len = 16'(n);
        dst_mac = h.dst_mac;  src_mac = h.src_mac;  ip_id = h.ip_id;
        src_ip = h.src_ip;    dst_ip = h.dst_ip;
        src_port = h.src_port; dst_port = h.dst_port;
        seq = h.seq;  ack = h.ack;  flags = h.flags;  window = h.window;
        mss = (wm && n == 0) ? h.mss : 16'($urandom());
        start = 1'b1;
        pre = early && n != 0;
        if (pre) begin
            k = n >= 8 ? 8 : n;
            s_tvalid = 1'b1;
            s_tlast  = k == n;
            s_tkeep  = s_tlast ? 8'((1 << k) - 1) : 8'($urandom());
            s_tdata  = {$urandom(), $urandom()};
            for (int l = 0; l < k; l++) s_tdata[8*l +: 8] = payload[l];
        end
        // start is taken on the first edge ready is high at
        guard = 0;
        @(posedge clock);
        while (!ready && guard < 20000) begin @(posedge clock); guard = guard + 1; end
        if (guard >= 20000) begin errors = errors + 1; $error("%0s: ready never came", name); end
        @(negedge clock);
        start = 1'b0;
        scramble();
        if (ready) begin errors = errors + 1; $error("%0s: ready right after a request", name); end

        // The payload, a beat of eight bytes at a time
        sent = 0;
        while (sent < n) begin
            if (!pre && gaps != 0 && $urandom_range(0, gaps) != 0) begin
                s_tvalid = 1'b0;
                s_tdata  = {$urandom(), $urandom()};
                @(negedge clock);
            end
            else begin
                k = n - sent >= 8 ? 8 : n - sent;
                if (!pre) begin
                    s_tvalid = 1'b1;
                    s_tlast  = sent + k == n;
                    // tkeep is read on the last beat only
                    s_tkeep  = s_tlast ? 8'((1 << k) - 1) : 8'($urandom());
                    s_tdata  = {$urandom(), $urandom()};
                    for (int l = 0; l < k; l++) s_tdata[8*l +: 8] = payload[sent + l];
                end
                pre = 1'b0;
                s_sent = s_sent + 1;
                guard = 0;
                @(posedge clock);
                while (!s_tready && guard < 20000) begin @(posedge clock); guard = guard + 1; end
                if (guard >= 20000) begin errors = errors + 1; $error("%0s: payload stuck", name); end
                sent = sent + k;
                @(negedge clock);
            end
        end
        s_tvalid = 1'b0;
        s_tlast  = 1'b0;
        if (s_acc != s_sent) begin
            errors = errors + 1;
            $error("%0s: %0d payload beats taken for %0d given", name, s_acc, s_sent);
            s_acc = s_sent;
        end
    endtask

    task automatic drain;
        integer guard;
        guard = 0;
        while (owed != 0 && guard < 200000) begin @(posedge clock); guard = guard + 1; end
        if (owed != 0) begin errors = errors + 1; $error("%0d frame(s) never left", owed); end
        repeat (4) @(posedge clock);
    endtask

    //----------------------------------------------------------------
    // Test sequence
    //----------------------------------------------------------------
    integer n, sent_total;

    initial begin
        start = 1'b0; s_tvalid = 1'b0; s_tlast = 1'b0; s_tdata = '0; s_tkeep = '0;
        scramble();
        sent_total = 0;
        @(negedge sreset);
        repeat (3) @(negedge clock);

        // Every kind, alone
        send("SYN",        1'b1, 0,  8'h02, 0, 0);  drain();
        send("SYN-ACK",    1'b1, 0,  8'h12, 0, 0);  drain();
        send("ACK",        1'b0, 0,  8'h10, 0, 0);  drain();
        send("FIN-ACK",    1'b0, 0,  8'h11, 0, 0);  drain();
        send("RST",        1'b0, 0,  8'h04, 0, 0);  drain();
        send("data",       1'b0, 40, 8'h18, 0, 0);  drain();
        // with_mss is not read when there is a payload
        send("data+mss",   1'b1, 40, 8'h18, 0, 0);  drain();
        sent_total = 7;

        // The largest sums, and the smallest: every carry, and a
        // checksum that comes out as all ones or all zeros
        for (int m = 0; m < 3; m++) begin
            ready_mode = m;
            send("ones",      1'b0, 0,   8'hFF, 1, 0);
            send("ones+mss",  1'b1, 0,   8'hFF, 1, 0);
            send("ones+data", 1'b0, MAX_PL, 8'hFF, 1, 0);
            send("ones+odd",  1'b0, 333, 8'hFF, 1, 1);
            send("zeros",     1'b0, 0,   8'h00, 2, 0);
            send("zeros+data", 1'b0, 64, 8'h00, 2, 0);
            sent_total = sent_total + 6;
        end
        drain();

        // Sums whose fold carries
        for (int i = 0; i < 60; i++) begin
            ready_mode = i % 3;
            send("carry", 1'(i), (i % 4 == 0) ? 0 : $urandom_range(1, 100), 8'($urandom()), 3, 0);
            sent_total = sent_total + 1;
        end
        drain();

        // Every payload length over a few beats, every pace of the
        // output, with and without gaps in the payload
        for (int m = 0; m < 3; m++) begin
            ready_mode = m;
            for (n = 0; n <= 42; n++) begin
                send("len", 1'(n % 2), n, 8'h18, 0, (n + m) % 3, 1'(n / 2));
                sent_total = sent_total + 1;
            end
        end
        drain();

        // Random segments back to back, the payload up to the size
        // of the staging buffer
        for (int i = 0; i < 700; i++) begin
            if (i % 40 == 0) ready_mode = $urandom_range(0, 2);
            case ($urandom_range(0, 5))
                0:       n = 0;
                1:       n = $urandom_range(1, 16);
                2:       n = $urandom_range(MAX_PL - 20, MAX_PL);
                default: n = $urandom_range(1, MAX_PL);
            endcase
            send("random", 1'($urandom()), n, 8'($urandom()), 0, $urandom_range(0, 2), 1'($urandom()));
            sent_total = sent_total + 1;
            if ($urandom_range(0, 9) == 0) drain();
        end
        drain();

        check(frames == sent_total, $sformatf("%0d frames for %0d requests", frames, sent_total));
        check(dones == sent_total, $sformatf("%0d done pulses for %0d requests", dones, sent_total));
        check(!m_tvalid, "a beat is left on the output");

        if (errors == 0) $display("tcp_tx_frame_64b_tb: ALL TESTS PASSED (%0d checks)", checks);
        else             $display("tcp_tx_frame_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    initial begin
        #100_000_000;
        $display("tcp_tx_frame_64b_tb: watchdog, 1 ERROR(S)");
        $finish;
    end

endmodule

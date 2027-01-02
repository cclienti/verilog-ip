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
// Title         : AXI Stream UDP Socket, 64-bit stream, testbench
//-----------------------------------------------------------------------------
// File          : axi_stream_udp_socket_64b_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: m_app wired straight back to s_app, tkeep and address
// fields included, so the socket is a UDP echo server. Datagrams are
// built by udp_model_pkg and the Ethernet frames that come out are
// parsed by the same model. A small receive and transmit buffer (8
// beats, 4 datagrams) makes "does not fit" and "no frame slot"
// reachable with short datagrams and few of them.
//
// Directed cases walk every rejection, then every payload length from
// 1 to 64 bytes with the output always ready, which is the case where
// the header leaves soonest after its checksum. Random round trips
// follow under random input gaps, random output backpressure and a
// randomly stalled application, single and in bursts of two or three
// datagrams without a cycle between them.
//
// Reports axi_stream_udp_socket_64b_tb: ALL TESTS PASSED or N ERROR(S).

`timescale 1 ns / 100 ps

module axi_stream_udp_socket_64b_tb;
    import udp_model_pkg::*;

    localparam logic [47:0] LOCAL_MAC = 48'h02_00_00_00_00_2a;
    localparam logic [31:0] LOCAL_IP  = 32'hc0a85a2a;   // 192.168.90.42
    localparam logic [15:0] LISTEN    = 16'd7;          // the echo port
    localparam logic [47:0] CLI_MAC   = 48'h3c_97_0e_12_34_56;
    localparam logic [31:0] CLI_IP    = 32'hc0a85a01;   // 192.168.90.1
    localparam logic [15:0] CLI_PORT  = 16'd51234;
    localparam logic [47:0] CLI2_MAC  = 48'h00_1b_21_7a_5e_c3;   // a second station
    localparam logic [31:0] CLI2_IP   = 32'hc0a85a07;            // 192.168.90.7
    localparam logic [15:0] CLI2_PORT = 16'd40000;
    localparam logic [31:0] BROADCAST = 32'hFFFFFFFF;

    localparam int NB_RANDOM = 400;
    localparam int NB_BURSTS = 150;

    logic        clock, sreset;
    logic [31:0] local_ip;   // LOCAL_IP but for one case

    logic [63:0] s_tdata;
    logic [7:0]  s_tkeep;
    logic        s_tuser, s_tvalid, s_tlast, s_tready;
    logic [31:0] s_src_ip, s_dst_ip;
    logic [15:0] s_length;
    logic [47:0] s_src_mac;

    logic [63:0] m_tdata;
    logic [7:0]  m_tkeep;
    logic        m_tuser, m_tvalid, m_tlast, m_tready;

    logic [63:0] mapp_tdata;
    logic [7:0]  mapp_tkeep;
    logic        mapp_tvalid, mapp_tlast, mapp_tready;
    logic        sapp_tvalid, sapp_tready;
    logic [7:0]  sapp_tkeep;
    logic [7:0]  keep_noise;
    logic [47:0] mapp_peer_mac; logic [31:0] mapp_peer_ip; logic [15:0] mapp_peer_port;

    logic hold_app;     // the application neither reads nor writes
    logic app_stall;    // the same, at random
    logic always_ready; // the Ethernet output is never stalled
    logic app_random;   // the application stalls at random
    logic in_gaps;      // the input leaves cycles without a beat

    integer errors = 0;
    integer checks = 0;

    // Captured output frames
    logic [7:0] fbuf [0:2047];
    integer     fn;
    logic [7:0] frames [0:2047][0:255];
    integer     flen [0:2047];
    integer     fcount;

    //----------------------------------------------------------------
    // DUT, with the echo loopback m_app -> s_app
    //----------------------------------------------------------------
    axi_stream_udp_socket_64b #(
        .LOG2_RX_DEPTH (3), .LOG2_RX_FRAMES (2),
        .LOG2_TX_DEPTH (3), .LOG2_TX_FRAMES (2)
    ) dut (
        .clock (clock), .sreset (sreset),
        .local_mac (LOCAL_MAC), .local_ip (local_ip), .listen_port (LISTEN),
        .s_axi_tdata (s_tdata), .s_axi_tkeep (s_tkeep), .s_axi_tuser (s_tuser),
        .s_axi_tvalid (s_tvalid), .s_axi_tlast (s_tlast), .s_axi_tready (s_tready),
        .s_src_ip (s_src_ip), .s_dst_ip (s_dst_ip), .s_length (s_length), .s_src_mac (s_src_mac),
        .m_axi_tdata (m_tdata), .m_axi_tkeep (m_tkeep), .m_axi_tuser (m_tuser),
        .m_axi_tvalid (m_tvalid), .m_axi_tlast (m_tlast), .m_axi_tready (m_tready),
        .m_app_tdata (mapp_tdata), .m_app_tkeep (mapp_tkeep), .m_app_tvalid (mapp_tvalid),
        .m_app_tlast (mapp_tlast), .m_app_tready (mapp_tready),
        .m_app_peer_mac (mapp_peer_mac), .m_app_peer_ip (mapp_peer_ip), .m_app_peer_port (mapp_peer_port),
        .s_app_tdata (mapp_tdata), .s_app_tkeep (sapp_tkeep), .s_app_tvalid (sapp_tvalid),
        .s_app_tlast (mapp_tlast), .s_app_tready (sapp_tready),
        .s_app_dst_mac (mapp_peer_mac), .s_app_dst_ip (mapp_peer_ip), .s_app_dst_port (mapp_peer_port)
    );

    // tkeep is read on the last beat only: anything on the others
    assign sapp_tkeep = mapp_tlast ? mapp_tkeep : keep_noise;

    // A stalled application neither reads m_app nor writes s_app
    assign sapp_tvalid = (hold_app || app_stall) ? 1'b0 : mapp_tvalid;
    assign mapp_tready = (hold_app || app_stall) ? 1'b0 : sapp_tready;

    initial clock = 0;
    always #10 clock = !clock;

    always @(posedge clock) begin
        m_tready  <= always_ready || ($urandom_range(0, 2) != 0);
        app_stall <= app_random && ($urandom_range(0, 2) == 0);
        if (!mapp_tvalid || mapp_tready) keep_noise <= 8'($urandom);
    end

    task automatic check(input bit ok, input string what);
        checks = checks + 1;
        if (!ok) begin errors = errors + 1; $error("%s", what); end
    endtask

    //----------------------------------------------------------------
    // Output monitor: collect each Ethernet frame, check its beats
    //----------------------------------------------------------------
    integer nk;

    always @(posedge clock) begin
        if (!sreset && m_tvalid && m_tready) begin
            if (m_tuser) begin errors = errors + 1; $error("m_axi_tuser raised"); end
            nk = 0;
            for (int l = 0; l < 8; l++) if (m_tkeep[l]) nk = nk + 1;
            if (!m_tlast && m_tkeep != 8'hFF) begin
                errors = errors + 1; $error("a beat that is not the last is not full");
            end
            if (nk == 0 || m_tkeep != 8'((1 << nk) - 1)) begin
                errors = errors + 1; $error("tkeep %02x is not a run of lanes from lane 0", m_tkeep);
            end
            for (int l = 0; l < nk; l++) begin
                fbuf[fn] = m_tdata[8*l +: 8]; fn = fn + 1;
            end
            if (m_tlast) begin
                for (int i = 0; i < fn && i < 256; i++) frames[fcount][i] = fbuf[i];
                flen[fcount] = fn;
                fcount = fcount + 1;
                fn = 0;
            end
        end
    end

    // A stalled output beat must not change
    logic [63:0] st_data;
    logic [7:0]  st_keep;
    logic        st_last;
    logic        st_pending = 1'b0;

    always @(posedge clock) begin
        if (sreset) begin
            st_pending <= 1'b0;
        end
        else begin
            if (st_pending && (!m_tvalid || m_tdata !== st_data || m_tkeep !== st_keep || m_tlast !== st_last)) begin
                errors = errors + 1; $error("a stalled output beat changed");
            end
            st_pending <= m_tvalid && !m_tready;
            st_data    <= m_tdata;
            st_keep    <= m_tkeep;
            st_last    <= m_tlast;
        end
    end

    task automatic wait_frame(input integer n, input string what);
        integer g;
        g = 0;
        while (fcount < n && g < 3000) begin @(posedge clock); g = g + 1; end
        if (fcount < n) begin errors = errors + 1; $error("%s: no frame (have %0d want %0d)", what, fcount, n); end
    endtask

    task automatic expect_no_frame(input string what);
        integer start_count;
        start_count = fcount;
        repeat (120) @(posedge clock);
        check(fcount == start_count, {what, ": unexpected frame arrived"});
    endtask

    function automatic bytes_t frame_bytes(input integer idx);
        bytes_t b = new[flen[idx]];
        for (int i = 0; i < flen[idx]; i++) b[i] = frames[idx][i];
        return b;
    endfunction

    //----------------------------------------------------------------
    // Drive one UDP datagram with its side-bands. announced: the
    // value of s_length, the real size when negative. tuser_at: the
    // beat that carries tuser, none when negative. The input has no
    // backpressure: s_axi_tready is checked high on every beat.
    //----------------------------------------------------------------
    task automatic send_dgram_full(input bytes_t seg, input logic [47:0] src_mac,
                                   input logic [31:0] src_ip, input logic [31:0] dst_ip,
                                   input integer announced, input integer tuser_at);
        integer nbeats;
        integer held;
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
            // tkeep is read on the last beat only
            s_tkeep   = s_tlast ? 8'((1 << held) - 1) : 8'($urandom);
            s_tuser   = (b == tuser_at);
            s_src_ip  = src_ip; s_dst_ip = dst_ip; s_src_mac = src_mac;
            s_length  = announced < 0 ? 16'(seg.size()) : 16'(announced);
            #1;
            if (!s_tready) begin errors = errors + 1; $error("s_axi_tready low"); end
        end
        @(negedge clock);
        s_tvalid = 1'b0; s_tlast = 1'b0; s_tuser = 1'b0;
        // The side-bands hold for the datagram and no longer
        s_src_ip = $urandom; s_dst_ip = $urandom; s_src_mac = {$urandom, 16'($urandom)};
        s_length = 16'($urandom);
    endtask

    // The same with no cycle after the last beat: the caller drives
    // the next datagram at once
    task automatic send_dgram(input bytes_t seg, input logic [31:0] src_ip, input logic [31:0] dst_ip);
        send_dgram_full(seg, CLI_MAC, src_ip, dst_ip, -1, -1);
    endtask

    function automatic udp_hdr_t cli_hdr(input logic [15:0] dport, input bit no_csum);
        udp_hdr_t h = '0;
        h.src_ip = CLI_IP; h.dst_ip = LOCAL_IP;
        h.src_port = CLI_PORT; h.dst_port = dport;
        h.no_checksum = no_csum;
        return h;
    endfunction

    function automatic bytes_t random_bytes(input int n);
        bytes_t r = new[n];
        for (int i = 0; i < n; i++) r[i] = 8'($urandom);
        return r;
    endfunction

    // A captured reply: a valid frame from the socket to a station,
    // with the payload it sent
    task automatic check_reply_to(input integer idx, input bytes_t payload, input logic [47:0] pmac,
                                  input logic [31:0] pip, input logic [15:0] pport,
                                  input string what);
        udp_hdr_t p;
        string    err;
        bit       ok;
        bytes_t   f;
        f = frame_bytes(idx);
        parse_frame(f, p, err, ok);
        check(ok, {what, ": reply parses: ", err});
        check(f.size() == 42 + payload.size(),
              $sformatf("%s: reply of %0d bytes, %0d expected", what, f.size(), 42 + payload.size()));
        check(p.dst_mac == pmac && p.dst_ip == pip && p.dst_port == pport,
              $sformatf("%s: reply addressed to %012x %08x:%0d, got %012x %08x:%0d",
                        what, pmac, pip, pport, p.dst_mac, p.dst_ip, p.dst_port));
        check(p.src_mac == LOCAL_MAC && p.src_ip == LOCAL_IP && p.src_port == LISTEN,
              {what, ": reply source fields"});
        check(!p.no_checksum, {what, ": reply carries a checksum"});
        check(p.ttl == 8'd64 && p.df, {what, ": reply TTL and DF"});
        check(bytes_eq(frame_payload(f), payload), {what, ": reply payload"});
    endtask

    task automatic expect_reply_to(input bytes_t payload, input logic [47:0] pmac,
                                   input logic [31:0] pip, input logic [15:0] pport,
                                   input string what);
        integer idx;
        idx = fcount;
        wait_frame(fcount + 1, what);
        if (fcount > idx) check_reply_to(idx, payload, pmac, pip, pport, what);
    endtask

    task automatic expect_reply(input bytes_t payload, input string what);
        expect_reply_to(payload, CLI_MAC, CLI_IP, CLI_PORT, what);
    endtask

    //----------------------------------------------------------------
    // Test
    //----------------------------------------------------------------
    udp_hdr_t h;
    bytes_t   seg, pl, f;
    bytes_t   bp0, bp1, bp2;      // the payloads of a burst
    bit       bsta [0:2];
    int       n, nb;
    integer   idx_wide;
    string    err;
    bit       ok;
    integer   n_before;

    initial begin
        sreset   = 1'b1;
        local_ip = LOCAL_IP;
        hold_app = 1'b0; always_ready = 1'b0; app_random = 1'b0; in_gaps = 1'b0;
        s_tvalid = 1'b0; s_tlast = 1'b0; s_tuser = 1'b0; s_tdata = '0; s_tkeep = '0;
        s_src_ip = CLI_IP; s_dst_ip = LOCAL_IP; s_src_mac = CLI_MAC; s_length = 16'd0;
        fn = 0; fcount = 0;
        repeat (5) @(posedge clock);
        sreset = 1'b0;
        repeat (5) @(posedge clock);

        // 1. Basic echo
        h   = cli_hdr(LISTEN, 1'b0);
        pl  = bytes_from_hex("68656c6c6f");
        seg = build_udp(h, pl);
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_reply(pl, "basic echo");

        // 2. Wrong port
        h   = cli_hdr(16'd9999, 1'b0);
        seg = build_udp(h, bytes_from_hex("2b2b2b"));
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_no_frame("wrong port");

        // 3. Broadcast and foreign destinations
        h        = cli_hdr(LISTEN, 1'b0);
        h.dst_ip = BROADCAST;
        seg      = build_udp(h, bytes_from_hex("2c2c2c"));
        send_dgram(seg, CLI_IP, BROADCAST);
        expect_no_frame("broadcast destination");
        h        = cli_hdr(LISTEN, 1'b0);
        h.dst_ip = LOCAL_IP ^ 32'h1;
        seg      = build_udp(h, bytes_from_hex("2c2c2c"));
        send_dgram(seg, CLI_IP, LOCAL_IP ^ 32'h1);
        expect_no_frame("foreign destination");

        // 4. Bad checksum, in the header, in each lane of a payload
        //    beat and in a second payload beat; the socket answers
        //    the next datagram
        for (n = 0; n < 20; n++) begin
            h   = cli_hdr(LISTEN, 1'b0);
            seg = build_udp(h, random_bytes(12));
            seg[n] = seg[n] ^ 8'h10;
            if (n == 2 || n == 3 || n == 4 || n == 5) continue; // port and length: other cases
            send_dgram(seg, CLI_IP, LOCAL_IP);
            expect_no_frame($sformatf("bad checksum, byte %0d", n));
        end
        pl  = bytes_from_hex("2e2e2e");
        seg = build_udp(cli_hdr(LISTEN, 1'b0), pl);
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_reply(pl, "after bad checksum");

        // 5. Checksum field zero: accepted whatever the bytes sum to
        pl  = bytes_from_hex("2f2f2f");
        seg = build_udp(cli_hdr(LISTEN, 1'b1), pl);
        seg[8] = seg[8] ^ 8'h01;
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_reply(bytes_from_hex("2e2f2f"), "no-checksum datagram (damaged byte)");
        // one zero byte of the two is a checksum like any other
        seg = build_udp(cli_hdr(LISTEN, 1'b1), bytes_from_hex("2f2f2f"));
        seg[6] = 8'h01;
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_no_frame("checksum field 0100");
        seg = build_udp(cli_hdr(LISTEN, 1'b1), bytes_from_hex("2f2f2f"));
        seg[7] = 8'h01;
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_no_frame("checksum field 0001");

        // 6. tuser on the header beat, a middle beat and the last
        for (n = 0; n < 3; n++) begin
            seg = build_udp(cli_hdr(LISTEN, 1'b0), random_bytes(20));
            send_dgram_full(seg, CLI_MAC, CLI_IP, LOCAL_IP, -1, n == 0 ? 0 : (n == 1 ? 2 : 3));
            expect_no_frame($sformatf("tuser, case %0d", n));
        end

        // 7. Length field that disagrees with s_length
        seg = build_udp(cli_hdr(LISTEN, 1'b0), bytes_from_hex("313131"));
        seg[5] = seg[5] ^ 8'h01;
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_no_frame("length field mismatch, low byte");
        seg = build_udp(cli_hdr(LISTEN, 1'b1), bytes_from_hex("313131"));
        seg[4] = seg[4] ^ 8'h01;
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_no_frame("length field mismatch, high byte");

        // 7b. A stream that does not hold what s_length and the length
        //     field both say: a byte or a beat short or over. No
        //     checksum, so that nothing else can reject it
        for (n = 0; n < 4; n++) begin
            pl  = random_bytes(n < 2 ? 11 : 12);
            seg = build_udp(cli_hdr(LISTEN, 1'b1), pl);
            case (n)
                0: f = bytes_slice(seg, 0, seg.size() - 1);
                1: f = bytes_cat(seg, random_bytes(1));
                2: f = bytes_slice(seg, 0, seg.size() - 8);
                default: f = bytes_cat(seg, random_bytes(8));
            endcase
            send_dgram_full(f, CLI_MAC, CLI_IP, LOCAL_IP, seg.size(), -1);
            expect_no_frame($sformatf("real length off s_length, case %0d", n));
        end
        pl  = bytes_from_hex("323232");
        seg = build_udp(cli_hdr(LISTEN, 1'b0), pl);
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_reply(pl, "after length mismatches");

        // 8. Shorter than a UDP header, and a header alone
        send_dgram(bytes_pattern(3, 8'hAA), CLI_IP, LOCAL_IP);
        expect_no_frame("too short for a header");
        seg = build_udp(cli_hdr(LISTEN, 1'b0), bytes_new(0));
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_no_frame("no payload");
        pl  = bytes_from_hex("333333");
        seg = build_udp(cli_hdr(LISTEN, 1'b0), pl);
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_reply(pl, "after too-short datagrams");

        // 9. Payload too large for the 8-beat receive buffer
        seg = build_udp(cli_hdr(LISTEN, 1'b0), bytes_pattern(100, 8'h40));
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_no_frame("oversized payload");
        pl  = bytes_from_hex("34343434");
        seg = build_udp(cli_hdr(LISTEN, 1'b0), pl);
        send_dgram(seg, CLI_IP, LOCAL_IP);
        expect_reply(pl, "after oversized payload");

        // 10. No free frame slot: four datagrams fill the receive
        //     buffer with the application held, a fifth is dropped
        n_before = fcount;
        hold_app = 1'b1;
        for (n = 0; n < 5; n = n + 1) begin
            seg = build_udp(cli_hdr(LISTEN, 1'b0), bytes_pattern(2, 8'h50 + 8'(n)));
            send_dgram(seg, CLI_IP, LOCAL_IP);
        end
        repeat (20) @(posedge clock);
        hold_app = 1'b0;
        wait_frame(n_before + 4, "four queued replies drain");
        repeat (60) @(posedge clock);
        check(fcount == n_before + 4, "exactly four replies drained, the fifth was dropped");
        for (n = 0; n < 4 && n_before + n < fcount; n = n + 1) begin
            check_reply_to(n_before + n, bytes_pattern(2, 8'h50 + 8'(n)), CLI_MAC, CLI_IP, CLI_PORT,
                           $sformatf("queued reply %0d", n));
        end

        // 11. A reply whose checksum comes out zero is sent as all
        //     ones: payload 02 34 between this bench's addresses
        pl  = bytes_from_hex("0234");
        seg = build_udp(cli_hdr(LISTEN, 1'b0), pl);
        send_dgram(seg, CLI_IP, LOCAL_IP);
        n_before = fcount;
        expect_reply(pl, "computed-zero checksum");
        f = frame_bytes(n_before);
        check({f[40], f[41]} == 16'hFFFF,
              $sformatf("computed-zero checksum sent as FFFF: got %04x", {f[40], f[41]}));

        // 11b. A reply whose sum folds with an end-around carry: two
        //      payload bytes that bring the low half of the sum to all
        //      ones under what the addresses, ports and lengths carry
        begin
            logic [31:0] base;
            base = 32'(LOCAL_IP[31:16]) + 32'(LOCAL_IP[15:0]) + 32'(CLI_IP[31:16]) + 32'(CLI_IP[15:0])
                 + 32'd17 + 32'(LISTEN) + 32'(CLI_PORT) + 32'd20;
            check(base[31:16] != 16'h0, "end-around carry case: the sum has a high half");
            pl    = bytes_new(2);
            pl[0] = ~base[15:8];
            pl[1] = ~base[7:0];
            seg   = build_udp(cli_hdr(LISTEN, 1'b0), pl);
            send_dgram(seg, CLI_IP, LOCAL_IP);
            expect_reply(pl, "reply checksum with an end-around carry");
        end

        // 11c. The same for the IP header checksum: a station whose
        //      address brings the low half of the header sum to all ones
        for (n = 1; n <= 9; n++) begin
            logic [15:0] c;
            logic [31:0] wide_ip;
            c       = 16'h4500 + 16'(28 + n) + 16'h4000 + 16'h4011 + LOCAL_IP[31:16] + LOCAL_IP[15:0];
            wide_ip = {16'hFFFF, 16'hFFFF - c};
            h  = cli_hdr(LISTEN, 1'b0);
            h.src_ip = wide_ip;
            pl  = random_bytes(n);
            seg = build_udp(h, pl);
            send_dgram_full(seg, CLI2_MAC, wide_ip, LOCAL_IP, -1, -1);
            expect_reply_to(pl, CLI2_MAC, wide_ip, CLI_PORT, $sformatf("IP header sum with a carry, %0d", n));
        end

        // 11d. And with a local and a station address that take the
        //      header sum to its top bit; the identity changes while
        //      nothing is queued
        repeat (20) @(posedge clock);
        local_ip = 32'hFFFE_FFFD;
        repeat (4) @(posedge clock);
        for (n = 1; n <= 9; n++) begin
            h  = cli_hdr(LISTEN, 1'b0);
            h.src_ip = 32'hFFFF_FFFC;
            h.dst_ip = 32'hFFFE_FFFD;
            pl  = random_bytes(n);
            seg = build_udp(h, pl);
            send_dgram_full(seg, CLI2_MAC, 32'hFFFF_FFFC, 32'hFFFE_FFFD, -1, -1);
            idx_wide = fcount;
            wait_frame(fcount + 1, "wide header sum");
            if (fcount > idx_wide) begin
                f = frame_bytes(idx_wide);
                parse_frame(f, h, err, ok);
                check(ok, {"wide header sum: reply parses: ", err});
                check(h.src_ip == 32'hFFFE_FFFD && h.dst_ip == 32'hFFFF_FFFC,
                      "wide header sum: reply addresses");
                check(bytes_eq(frame_payload(f), pl), "wide header sum: reply payload");
            end
        end
        repeat (20) @(posedge clock);
        local_ip = LOCAL_IP;
        repeat (4) @(posedge clock);

        // 12. Every payload length the buffer holds, the output always
        //     ready then stalled at random
        for (n = 0; n < 2; n++) begin
            always_ready = (n == 0);
            for (int len = 1; len <= 64; len++) begin
                pl  = random_bytes(len);
                seg = build_udp(cli_hdr(LISTEN, 1'($urandom_range(0, 3) == 0)), pl);
                send_dgram(seg, CLI_IP, LOCAL_IP);
                expect_reply(pl, $sformatf("length %0d, ready mode %0d", len, n));
            end
        end

        // 13. Random round trips from two stations, in bursts of one
        //     to three datagrams with no cycle between them, under
        //     every mix of input gaps, output backpressure and
        //     application stalls
        for (int i = 0; i < NB_RANDOM + NB_BURSTS; i++) begin
            if (i % 25 == 0) begin
                in_gaps      = 1'($urandom);
                always_ready = 1'($urandom);
                app_random   = 1'($urandom);
            end
            nb = i < NB_RANDOM ? 1 : $urandom_range(2, 3);
            n_before = fcount;
            for (int k = 0; k < nb; k++) begin
                // A burst fits the buffer: two beats each at most
                pl = random_bytes(nb == 1 ? $urandom_range(1, 64) : $urandom_range(1, 16));
                case (k)
                    0: bp0 = pl;
                    1: bp1 = pl;
                    default: bp2 = pl;
                endcase
                bsta[k] = 1'($urandom);
                h = cli_hdr(LISTEN, 1'($urandom_range(0, 3) == 0));
                if (bsta[k]) begin h.src_ip = CLI2_IP; h.src_port = CLI2_PORT; end
                seg = build_udp(h, pl);
                send_dgram_full(seg, bsta[k] ? CLI2_MAC : CLI_MAC, bsta[k] ? CLI2_IP : CLI_IP,
                                LOCAL_IP, -1, -1);
            end
            wait_frame(n_before + nb, $sformatf("random %0d", i));
            for (int k = 0; k < nb && n_before + k < fcount; k++) begin
                case (k)
                    0: pl = bp0;
                    1: pl = bp1;
                    default: pl = bp2;
                endcase
                check_reply_to(n_before + k, pl, bsta[k] ? CLI2_MAC : CLI_MAC,
                               bsta[k] ? CLI2_IP : CLI_IP, bsta[k] ? CLI2_PORT : CLI_PORT,
                               $sformatf("random %0d.%0d", i, k));
            end
            // Now and then a spoiled datagram right behind: nothing more
            if (i % 7 == 0) begin
                seg = build_udp(cli_hdr(LISTEN, 1'b0), random_bytes($urandom_range(1, 40)));
                seg[$urandom_range(6, seg.size() - 1)] ^= 8'h04;
                send_dgram(seg, CLI_IP, LOCAL_IP);
                repeat (30) @(posedge clock);
                check(fcount == n_before + nb, $sformatf("random %0d: spoiled datagram answered", i));
            end
        end

        $display("axi_stream_udp_socket_64b_tb: %0d checks", checks);
        if (errors == 0)
            $display("axi_stream_udp_socket_64b_tb: ALL TESTS PASSED");
        else
            $display("axi_stream_udp_socket_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // Watchdog
    initial begin
        #200_000_000;
        $display("axi_stream_udp_socket_64b_tb: timeout, 1 ERROR(S)");
        $finish;
    end

endmodule

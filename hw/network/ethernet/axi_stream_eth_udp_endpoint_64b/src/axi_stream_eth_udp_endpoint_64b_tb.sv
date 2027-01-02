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
// Title         : AXI Stream Ethernet UDP Endpoint, 64-bit stream, testbench
//-----------------------------------------------------------------------------
// File          : axi_stream_eth_udp_endpoint_64b_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: Whole frames, padded and with their FCS, from three
// stations into the endpoint, whose m_app is wired back to s_app: a
// UDP echo server that also answers pings. Datagrams and echo
// requests are mixed at random and sent in bursts with one idle cycle
// between two frames, so that the frame behind one comes from another
// station while the socket still works on the first: every reply must
// go back to the station its request came from, which is what the
// side-bands between the parsers and the socket are for.
//
// Every frame that leaves must carry a valid FCS and be the next
// reply owed, UDP and ICMP each in their order: a datagram built by
// udp_model_pkg from the swapped addresses around the same payload,
// or an echo reply whose checksums verify around the same message.
// Datagrams for another port or another address, and frames with a
// bad FCS, must leave nothing.
//
// Reports axi_stream_eth_udp_endpoint_64b_tb: ALL TESTS PASSED or
// N ERROR(S).

`timescale 1 ns / 100 ps

module axi_stream_eth_udp_endpoint_64b_tb;
    import udp_model_pkg::*;

    localparam logic [47:0] LOCAL_MAC = 48'h02_00_00_00_00_2a;
    localparam logic [31:0] LOCAL_IP  = 32'hc0a85a2a;
    localparam logic [15:0] LISTEN    = 16'd7;
    localparam int NB_STA   = 3;
    localparam int SLOTS    = 16;
    localparam int MAX_F    = 512;

    logic        clock, sreset;
    logic [63:0] s_tdata, m_tdata, app_tdata;
    logic [7:0]  s_tkeep, m_tkeep, app_tkeep;
    logic        s_tuser, s_tvalid, s_tlast, s_tready;
    logic        m_tuser, m_tvalid, m_tlast, m_tready;
    logic        mapp_tvalid, mapp_tlast, mapp_tready;
    logic        sapp_tvalid, sapp_tready;
    logic [47:0] peer_mac;
    logic [31:0] peer_ip;
    logic [15:0] peer_port;
    logic        learn_valid;
    logic [47:0] learn_mac;
    logic [31:0] learn_ip;

    integer errors = 0;
    integer checks = 0;

    //----------------------------------------------------------------
    // DUT and the echo wire, stalled at random when loop_stall is set
    //----------------------------------------------------------------
    logic loop_stall = 1'b0;
    logic loop_en;

    axi_stream_eth_udp_endpoint_64b dut (
        .clock (clock), .sreset (sreset),
        .local_mac (LOCAL_MAC), .local_ip (LOCAL_IP), .listen_port (LISTEN),
        .s_axi_tdata (s_tdata), .s_axi_tkeep (s_tkeep), .s_axi_tuser (s_tuser),
        .s_axi_tvalid (s_tvalid), .s_axi_tlast (s_tlast), .s_axi_tready (s_tready),
        .m_axi_tdata (m_tdata), .m_axi_tkeep (m_tkeep), .m_axi_tuser (m_tuser),
        .m_axi_tvalid (m_tvalid), .m_axi_tlast (m_tlast), .m_axi_tready (m_tready),
        .m_app_tdata (app_tdata), .m_app_tkeep (app_tkeep), .m_app_tvalid (mapp_tvalid),
        .m_app_tlast (mapp_tlast), .m_app_tready (mapp_tready),
        .m_app_peer_mac (peer_mac), .m_app_peer_ip (peer_ip), .m_app_peer_port (peer_port),
        .s_app_tdata (app_tdata), .s_app_tkeep (app_tkeep), .s_app_tvalid (sapp_tvalid),
        .s_app_tlast (mapp_tlast), .s_app_tready (sapp_tready),
        .s_app_dst_mac (peer_mac), .s_app_dst_ip (peer_ip), .s_app_dst_port (peer_port),
        .learn_valid (learn_valid), .learn_mac (learn_mac), .learn_ip (learn_ip)
    );

    always_ff @(posedge clock) begin
        if (sreset) loop_en <= 1'b1;
        else        loop_en <= !loop_stall || $urandom_range(0, 2) == 0;
    end

    assign sapp_tvalid = mapp_tvalid && loop_en;
    assign mapp_tready = sapp_tready && loop_en;

    initial clock = 0;
    always #10 clock = !clock;

    task automatic check(input bit ok, input string what);
        checks = checks + 1;
        if (!ok) begin errors = errors + 1; $error("%s", what); end
    endtask

    // Reflected CRC-32, the Ethernet FCS
    function automatic logic [31:0] crc_step(input logic [31:0] crc, input logic [7:0] b);
        logic [31:0] c = crc ^ 32'(b);
        for (int i = 0; i < 8; i++) c = c[0] ? {1'b0, c[31:1]} ^ 32'hEDB8_8320 : {1'b0, c[31:1]};
        return c;
    endfunction

    //----------------------------------------------------------------
    // Stations
    //----------------------------------------------------------------
    function automatic logic [47:0] sta_mac(input int s);
        return 48'h3c_97_0e_00_00_10 + 48'(s) * 48'h01_00_00_01_01_01;
    endfunction

    function automatic logic [31:0] sta_ip(input int s);
        return 32'hc0a85a01 + 32'(s) * 32'h00010307;
    endfunction

    function automatic logic [15:0] sta_port(input int s);
        return 16'd40000 + 16'(s) * 16'd1111;
    endfunction

    //----------------------------------------------------------------
    // The replies owed, a queue a protocol: what leaves must be the
    // head of one of them, byte for byte, padding left out
    //----------------------------------------------------------------
    logic [7:0] exp_udp  [0:SLOTS-1][0:MAX_F-1];
    integer     exp_udp_n [0:SLOTS-1];
    logic [7:0] exp_icmp [0:SLOTS-1][0:MAX_F-1];
    integer     exp_icmp_n [0:SLOTS-1];
    integer     udp_wr = 0, udp_rd = 0, icmp_wr = 0, icmp_rd = 0;
    integer     owed = 0;
    integer     n_udp = 0, n_icmp = 0, n_out = 0;

    //----------------------------------------------------------------
    // Output monitor
    //----------------------------------------------------------------
    integer     ready_mode = 0;
    logic [7:0] cap [0:MAX_F+63];
    integer     capn = 0;

    always_ff @(posedge clock) begin
        if (sreset) m_tready <= 1'b0;
        else        m_tready <= ready_mode == 0 || $urandom_range(0, 2) != 0;
    end

    always @(posedge clock) begin : monitor
        integer      nk, n, en;
        logic [31:0] crc;
        bit          is_udp, same;
        if (!sreset) begin
            if (s_tready !== 1'b1) begin errors = errors + 1; $error("s_axi_tready is low"); end
            if (m_tvalid && m_tready) begin
                nk = 0;
                for (int l = 0; l < 8; l++) if (m_tkeep[l]) nk = nk + 1;
                if (m_tuser !== 1'b0
                    || (m_tlast ? (nk == 0 || m_tkeep != 8'((1 << nk) - 1)) : m_tkeep !== 8'hFF)) begin
                    errors = errors + 1; $error("frame beat: tkeep %02x, tlast %0d", m_tkeep, m_tlast);
                end
                for (int l = 0; l < 8; l++) begin
                    if (m_tkeep[l] && capn < MAX_F + 64) begin
                        cap[capn] = m_tdata[8*l +: 8];
                        capn = capn + 1;
                    end
                end
                if (m_tlast) begin
                    n_out = n_out + 1;
                    n     = capn - 4;
                    crc   = 32'hFFFF_FFFF;
                    for (int i = 0; i < n; i++) crc = crc_step(crc, cap[i]);
                    crc = ~crc;
                    checks = checks + 1;
                    if (n < 60 || {cap[n+3], cap[n+2], cap[n+1], cap[n]} !== crc) begin
                        errors = errors + 1; $error("frame %0d: %0d bytes, bad FCS", n_out, capn);
                    end
                    is_udp = cap[23] == 8'd17;
                    checks = checks + 1;
                    if ({cap[12], cap[13]} != 16'h0800 || (is_udp ? udp_rd == udp_wr : icmp_rd == icmp_wr)) begin
                        errors = errors + 1;
                        $error("frame %0d: nothing of that kind is owed (protocol %0d)", n_out, cap[23]);
                    end
                    else begin
                        en   = is_udp ? exp_udp_n[udp_rd % SLOTS] : exp_icmp_n[icmp_rd % SLOTS];
                        same = n >= en;
                        for (int i = 0; i < en && same; i++) begin
                            // The identification of a reply is the endpoint's own
                            if (i == 18 || i == 19 || i == 24 || i == 25) continue;
                            if (cap[i] !== (is_udp ? exp_udp[udp_rd % SLOTS][i] : exp_icmp[icmp_rd % SLOTS][i])) begin
                                same = 1'b0;
                                $error("frame %0d: byte %0d is %02x", n_out, i, cap[i]);
                            end
                        end
                        for (int i = en; i < n; i++) if (cap[i] !== 8'h00) same = 1'b0;
                        if (!same) begin
                            errors = errors + 1;
                            $error("frame %0d: not the %s reply owed, %0d bytes for %0d",
                                   n_out, is_udp ? "UDP" : "ICMP", n, en);
                        end
                        // The IP header checksum, which the comparison left out
                        begin
                            logic [31:0] s;
                            s = '0;
                            for (int i = 14; i < 34; i += 2) s = s + 32'({cap[i], cap[i+1]});
                            s = 32'(s[15:0]) + 32'(s[31:16]);
                            s = 32'(s[15:0]) + 32'(s[31:16]);
                            if (s[15:0] !== 16'hFFFF) begin
                                errors = errors + 1; $error("frame %0d: IP header checksum", n_out);
                            end
                        end
                        if (is_udp) begin udp_rd = udp_rd + 1; n_udp = n_udp + 1; end
                        else        begin icmp_rd = icmp_rd + 1; n_icmp = n_icmp + 1; end
                        owed = owed - 1;
                    end
                    capn = 0;
                end
            end
        end
    end

    //----------------------------------------------------------------
    // Drive a frame: padded to 60 bytes, its FCS behind, one idle
    // cycle after it
    //----------------------------------------------------------------
    task automatic send_wire(input bytes_t f, input bit bad_fcs = 1'b0, input int gaps = 0);
        logic [7:0]  w [0:MAX_F+63];
        logic [31:0] crc;
        integer      n, i, k;
        n = f.size() < 60 ? 60 : f.size();
        crc = 32'hFFFF_FFFF;
        for (int j = 0; j < n; j++) begin
            w[j] = j < f.size() ? f[j] : 8'h00;
            crc  = crc_step(crc, w[j]);
        end
        crc = ~crc ^ 32'(bad_fcs);
        for (int j = 0; j < 4; j++) w[n + j] = crc[8*j +: 8];
        n = n + 4;
        i = 0;
        // Beats change on the falling edge, whatever edge the caller is on
        if (clock) @(negedge clock);
        while (i < n) begin
            if (gaps != 0 && $urandom_range(0, gaps) != 0) begin
                s_tvalid = 1'b0;
            end
            else begin
                k = n - i >= 8 ? 8 : n - i;
                s_tvalid = 1'b1; s_tuser = 1'b0;
                s_tlast  = i + k == n;
                s_tkeep  = s_tlast ? 8'((1 << k) - 1) : 8'($urandom());
                s_tdata  = {$urandom(), $urandom()};
                for (int l = 0; l < k; l++) s_tdata[8*l +: 8] = w[i + l];
                i = i + k;
            end
            @(negedge clock);
        end
        s_tvalid = 1'b0; s_tlast = 1'b0;
        @(negedge clock);
    endtask

    function automatic bytes_t rnd_bytes(input int n);
        bytes_t b = new[n];
        for (int i = 0; i < n; i++) b[i] = 8'($urandom());
        return b;
    endfunction

    function automatic udp_hdr_t sta_hdr(input int s);
        udp_hdr_t h = '0;
        h.dst_mac = LOCAL_MAC; h.src_mac = sta_mac(s);
        h.ip_id = 16'($urandom()); h.df = 1'b1; h.ttl = 8'd64;
        h.src_ip = sta_ip(s); h.dst_ip = LOCAL_IP;
        h.src_port = sta_port(s); h.dst_port = LISTEN;
        return h;
    endfunction

    // A datagram from station s, and the echo owed for it
    task automatic send_udp(input int s, input int n, input int gaps);
        udp_hdr_t h, r;
        bytes_t   pl, f;
        pl = rnd_bytes(n);
        h  = sta_hdr(s);
        r  = h;
        r.dst_mac = h.src_mac; r.src_mac = LOCAL_MAC;
        r.src_ip = LOCAL_IP;   r.dst_ip = h.src_ip;
        r.src_port = LISTEN;   r.dst_port = h.src_port;
        f = build_frame(r, pl);
        for (int i = 0; i < f.size(); i++) exp_udp[udp_wr % SLOTS][i] = f[i];
        exp_udp_n[udp_wr % SLOTS] = f.size();
        udp_wr = udp_wr + 1;
        owed   = owed + 1;
        send_wire(build_frame(h, pl), 1'b0, gaps);
    endtask

    // An echo request from station s with n bytes of data, and its reply.
    // Built in a static array: Icarus takes no concatenation of
    // dynamic array elements on the left of an assignment
    logic [7:0] pw [0:MAX_F-1];

    task automatic put(input int off, input int nb, input logic [47:0] v);
        for (int i = 0; i < nb; i++) pw[off + i] = v[8*(nb-1-i) +: 8];
    endtask

    task automatic send_ping(input int s, input int n, input int gaps);
        bytes_t      f, r;
        logic [31:0] sum;
        logic [15:0] c;
        put(0, 6, LOCAL_MAC);  put(6, 6, sta_mac(s));  put(12, 2, 48'h0800);
        put(14, 2, 48'h4500);  put(16, 2, 48'(28 + n));
        put(18, 2, 48'($urandom_range(0, 65535)));  put(20, 2, 48'h4000);
        put(22, 2, 48'h4001);  put(24, 2, 48'h0);
        put(26, 4, 48'(sta_ip(s)));  put(30, 4, 48'(LOCAL_IP));
        put(34, 2, 48'h0800);  put(36, 2, 48'h0);
        for (int i = 38; i < 42 + n; i++) pw[i] = 8'($urandom());
        f = new[42 + n];
        for (int i = 0; i < 42 + n; i++) f[i] = pw[i];
        c = ip_checksum(f, 14);
        f[24] = c[15:8]; f[25] = c[7:0];
        sum = ones_sum(f, 34, 8 + n, 32'h0);
        c   = csum_fold(sum);
        f[36] = c[15:8]; f[37] = c[7:0];
        // The reply: addresses swapped, type 0, its own checksum
        put(0, 6, sta_mac(s));  put(6, 6, LOCAL_MAC);
        put(26, 4, 48'(LOCAL_IP));  put(30, 4, 48'(sta_ip(s)));
        put(34, 2, 48'h0000);
        r = new[42 + n];
        for (int i = 0; i < 42 + n; i++) r[i] = pw[i];
        sum = ones_sum(r, 34, 8 + n, 32'h0);
        c   = csum_fold(sum);
        r[36] = c[15:8]; r[37] = c[7:0];
        for (int i = 0; i < r.size(); i++) exp_icmp[icmp_wr % SLOTS][i] = r[i];
        exp_icmp_n[icmp_wr % SLOTS] = r.size();
        icmp_wr = icmp_wr + 1;
        owed    = owed + 1;
        send_wire(f, 1'b0, gaps);
    endtask

    task automatic drain(input string what);
        integer g;
        g = 0;
        while (owed != 0 && g < 20000) begin @(posedge clock); g = g + 1; end
        if (owed != 0) begin errors = errors + 1; $error("%s: %0d replies never came", what, owed); end
        @(negedge clock);
    endtask

    //----------------------------------------------------------------
    // Test
    //----------------------------------------------------------------
    udp_hdr_t h;
    integer   c0, burst;

    initial begin
        sreset = 1'b1;
        s_tvalid = 1'b0; s_tlast = 1'b0; s_tuser = 1'b0; s_tdata = '0; s_tkeep = '0;
        repeat (5) @(negedge clock);
        sreset = 1'b0;
        repeat (3) @(negedge clock);

        // One of each, alone
        send_udp(0, 5, 0);   drain("a datagram");
        send_ping(1, 32, 0); drain("a ping");
        check(n_udp == 1 && n_icmp == 1, "one echo and one reply");

        // Every payload length over three beats, from each station in turn
        for (int n = 1; n <= 40; n++) begin
            send_udp(n % NB_STA, n, 0);
            if (n % 3 == 2) drain("lengths");
        end
        drain("lengths");

        // What must leave nothing: another port, another address, a
        // bad FCS, a datagram without data, each right behind a
        // datagram that is answered
        c0 = n_out;
        send_udp(0, 20, 0);
        h = sta_hdr(1); h.dst_port = LISTEN + 16'd1;
        send_wire(build_frame(h, rnd_bytes(20)));
        send_udp(2, 9, 0);
        h = sta_hdr(1); h.dst_ip = LOCAL_IP + 32'd1;
        send_wire(build_frame(h, rnd_bytes(33)));
        send_udp(1, 64, 0);
        h = sta_hdr(2);
        send_wire(build_frame(h, rnd_bytes(50)), 1'b1);
        send_udp(0, 1, 0);
        h = sta_hdr(1);
        send_wire(build_frame(h, rnd_bytes(0)));
        send_udp(2, 17, 0);
        drain("rejections");
        repeat (200) @(posedge clock);
        check(n_out == c0 + 5, $sformatf("%0d frames for 5 datagrams and 4 to drop", n_out - c0));

        // Bursts from every station, datagrams and pings mixed
        for (int i = 0; i < 400; i++) begin
            if (i % 40 == 0) begin
                ready_mode = $urandom_range(0, 1);
                loop_stall = 1'($urandom());
            end
            burst = $urandom_range(1, 4);
            for (int b = 0; b < burst; b++) begin
                if ($urandom_range(0, 3) == 0)
                    send_ping($urandom_range(0, NB_STA - 1), $urandom_range(0, 80), $urandom_range(0, 1));
                else
                    send_udp($urandom_range(0, NB_STA - 1), $urandom_range(1, 200), $urandom_range(0, 1));
            end
            drain("bursts");
        end
        check(udp_rd == udp_wr && icmp_rd == icmp_wr, "every reply came");

        $display("axi_stream_eth_udp_endpoint_64b_tb: %0d checks, %0d datagrams, %0d pings",
                 checks, n_udp, n_icmp);
        if (errors == 0) $display("axi_stream_eth_udp_endpoint_64b_tb: ALL TESTS PASSED");
        else             $display("axi_stream_eth_udp_endpoint_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    initial begin
        #200_000_000;
        $display("axi_stream_eth_udp_endpoint_64b_tb: watchdog, 1 ERROR(S)");
        $finish;
    end

endmodule

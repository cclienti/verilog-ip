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
// Title         : AXI Stream Ethernet TCP Endpoint, 64-bit streams, testbench
//-----------------------------------------------------------------------------
// File          : axi_stream_eth_tcp_endpoint_64b_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: Whole frames, padded and with their FCS, into the
// endpoint, whose m_app is wired back to s_app: a TCP echo server
// that also answers pings. Three stations connect in turn. Each
// opens, sends segments of random lengths that the socket echoes,
// and closes, while the others ping and knock: an echo request one
// idle cycle behind a segment or ahead of it, a SYN from a station
// that is not the peer.
//
// Every frame that leaves must carry a valid FCS. A TCP frame is
// parsed by tcp_model_pkg, which verifies both checksums; it must be
// addressed to the peer, or, for a reset, to the station that
// knocked, and its payload must be the bytes owed at its sequence
// number. An ICMP frame must be the next echo reply owed, byte for
// byte. The socket bench covers the socket; this one covers what the
// endpoint adds, the side-bands that tell the socket who sent what.
//
// Reports axi_stream_eth_tcp_endpoint_64b_tb: ALL TESTS PASSED or
// N ERROR(S).

`timescale 1 ns / 100 ps

module axi_stream_eth_tcp_endpoint_64b_tb;
    import tcp_model_pkg::*;

    localparam logic [47:0] LOCAL_MAC = 48'h02_00_00_00_00_2a;
    localparam logic [31:0] LOCAL_IP  = 32'hc0a85a2a;
    localparam logic [15:0] LISTEN    = 16'd23;
    localparam int NB_STA = 3;
    localparam int SLOTS  = 16;
    localparam int MAX_F  = 512;

    logic        clock, sreset;
    logic [63:0] s_tdata, m_tdata, app_tdata;
    logic [7:0]  s_tkeep, m_tkeep, app_tkeep;
    logic        s_tuser, s_tvalid, s_tlast, s_tready;
    logic        m_tuser, m_tvalid, m_tlast, m_tready;
    logic        app_tuser, mapp_tvalid, app_tlast, mapp_tready;
    logic        sapp_tvalid, sapp_tready;
    logic        conn;
    logic [31:0] pip;
    logic [15:0] pport;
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

    axi_stream_eth_tcp_endpoint_64b #(
        .RTO_CLOCKS (3000), .MAX_RETRIES (8), .IDLE_CLOCKS (64'd0), .ACK_DELAY_CLOCKS (8)
    ) dut (
        .clock (clock), .sreset (sreset),
        .local_mac (LOCAL_MAC), .local_ip (LOCAL_IP), .listen_port (LISTEN),
        .s_axi_tdata (s_tdata), .s_axi_tkeep (s_tkeep), .s_axi_tuser (s_tuser),
        .s_axi_tvalid (s_tvalid), .s_axi_tlast (s_tlast), .s_axi_tready (s_tready),
        .m_axi_tdata (m_tdata), .m_axi_tkeep (m_tkeep), .m_axi_tuser (m_tuser),
        .m_axi_tvalid (m_tvalid), .m_axi_tlast (m_tlast), .m_axi_tready (m_tready),
        .m_app_tdata (app_tdata), .m_app_tkeep (app_tkeep), .m_app_tuser (app_tuser),
        .m_app_tvalid (mapp_tvalid), .m_app_tlast (app_tlast), .m_app_tready (mapp_tready),
        .s_app_tdata (app_tdata), .s_app_tkeep (app_tkeep), .s_app_tuser (app_tuser),
        .s_app_tvalid (sapp_tvalid), .s_app_tlast (app_tlast), .s_app_tready (sapp_tready),
        .connected (conn), .peer_ip (pip), .peer_port (pport),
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
    // What is owed: the stream of the connection, the echo replies
    //----------------------------------------------------------------
    logic [7:0]  stream [0:65535];
    integer      sent_n = 0, echo_hi = 0, acked = 0;
    logic [31:0] our_isn = '0, cli_isn, cli_nxt;
    integer      peer = 0;           // the station connected
    integer      knock = -1;         // the station a reset is owed to
    logic [7:0]  exp_icmp [0:SLOTS-1][0:MAX_F-1];
    integer      exp_icmp_n [0:SLOTS-1];
    integer      icmp_wr = 0, icmp_rd = 0;

    //----------------------------------------------------------------
    // Output monitor
    //----------------------------------------------------------------
    integer      ready_mode = 0;
    logic [7:0]  cap [0:2047];
    integer      capn = 0;
    integer      fcount = 0, n_tcp = 0, n_icmp = 0, n_rst = 0, n_resend = 0;
    bytes_t      capd, lpl;
    tcp_hdr_t    lf;
    integer      lpl_n;
    string       perr;
    bit          pok;
    logic [31:0] srv_ack = '0;

    always_ff @(posedge clock) begin
        if (sreset) m_tready <= 1'b0;
        else        m_tready <= ready_mode == 0 || $urandom_range(0, 2) != 0;
    end

    always @(posedge clock) begin : monitor
        integer      nk, n, en, off, to;
        logic [31:0] crc;
        bit          same;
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
                    if (m_tkeep[l] && capn < 2048) begin
                        cap[capn] = m_tdata[8*l +: 8];
                        capn = capn + 1;
                    end
                end
                if (m_tlast) begin
                    n   = capn - 4;
                    crc = 32'hFFFF_FFFF;
                    for (int i = 0; i < n; i++) crc = crc_step(crc, cap[i]);
                    crc = ~crc;
                    checks = checks + 1;
                    if (n < 60 || {cap[n+3], cap[n+2], cap[n+1], cap[n]} !== crc) begin
                        errors = errors + 1; $error("frame %0d: %0d bytes, bad FCS", fcount, capn);
                    end
                    if (cap[23] == 8'd6) begin
                        // TCP: the model parses it, checksums included
                        capd = new[n];
                        for (int i = 0; i < n; i++) capd[i] = cap[i];
                        parse_frame(capd, lf, perr, pok);
                        checks = checks + 1;
                        if (!pok) begin
                            errors = errors + 1; $error("frame %0d does not parse: %s", fcount, perr);
                        end
                        else begin
                            n_tcp = n_tcp + 1;
                            lpl   = frame_payload(capd);
                            lpl_n = lpl.size();
                            // To the peer, or to the station that knocked
                            to = peer;
                            if (lf.flags[2]) begin
                                n_rst = n_rst + 1;
                                if (knock >= 0) to = knock;
                                knock = -1;
                            end
                            else begin
                                srv_ack = lf.ack;
                            end
                            checks = checks + 1;
                            if (lf.dst_mac != sta_mac(to) || lf.dst_ip != sta_ip(to) || lf.dst_port != sta_port(to)
                                || lf.src_mac != LOCAL_MAC || lf.src_ip != LOCAL_IP || lf.src_port != LISTEN) begin
                                errors = errors + 1;
                                $error("frame %0d: to %012x %08x:%0d, station %0d expected",
                                       fcount, lf.dst_mac, lf.dst_ip, lf.dst_port, to);
                            end
                            if (lpl_n != 0) begin
                                off = int'(lf.seq - (our_isn + 32'd1));
                                checks = checks + 1;
                                if (off < 0 || off + lpl_n > sent_n || off > echo_hi) begin
                                    errors = errors + 1;
                                    $error("frame %0d: %0d bytes at offset %0d, %0d sent of %0d",
                                           fcount, lpl_n, off, echo_hi, sent_n);
                                end
                                else begin
                                    for (int i = 0; i < lpl_n; i++) begin
                                        if (lpl[i] !== stream[off + i]) begin
                                            errors = errors + 1;
                                            $error("frame %0d: byte %0d of the stream is %02x", fcount, off + i, lpl[i]);
                                            break;
                                        end
                                    end
                                    if (off < echo_hi) n_resend = n_resend + 1;
                                    if (off + lpl_n > echo_hi) echo_hi = off + lpl_n;
                                end
                            end
                        end
                    end
                    else begin
                        // ICMP: the next reply owed, padding left out
                        checks = checks + 1;
                        if ({cap[12], cap[13]} != 16'h0800 || cap[23] != 8'd1 || icmp_rd == icmp_wr) begin
                            errors = errors + 1; $error("frame %0d: nothing of that kind is owed", fcount);
                        end
                        else begin
                            en   = exp_icmp_n[icmp_rd % SLOTS];
                            same = n >= en;
                            for (int i = 0; i < en && same; i++) begin
                                if (i == 18 || i == 19 || i == 24 || i == 25) continue;
                                if (cap[i] !== exp_icmp[icmp_rd % SLOTS][i]) same = 1'b0;
                            end
                            if (!same) begin
                                errors = errors + 1; $error("frame %0d: not the echo reply owed", fcount);
                            end
                            icmp_rd = icmp_rd + 1;
                            n_icmp  = n_icmp + 1;
                        end
                    end
                    capn   = 0;
                    fcount = fcount + 1;
                end
            end
        end
    end

    //----------------------------------------------------------------
    // Drive a frame: padded to 60 bytes, its FCS behind, one idle
    // cycle after it
    //----------------------------------------------------------------
    task automatic send_wire(input bytes_t f, input int gaps = 0);
        logic [7:0]  w [0:2047];
        logic [31:0] crc;
        integer      n, i, k;
        n = f.size() < 60 ? 60 : f.size();
        crc = 32'hFFFF_FFFF;
        for (int j = 0; j < n; j++) begin
            w[j] = j < f.size() ? f[j] : 8'h00;
            crc  = crc_step(crc, w[j]);
        end
        crc = ~crc;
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

    // An echo request from station s with n bytes of data, and its
    // reply. Built in a static array: Icarus takes no concatenation
    // of dynamic array elements on the left of an assignment
    logic [7:0] pw [0:MAX_F-1];

    task automatic put(input int off, input int nb, input logic [47:0] v);
        for (int i = 0; i < nb; i++) pw[off + i] = v[8*(nb-1-i) +: 8];
    endtask

    task automatic send_ping(input int s, input int n);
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
        c = csum_fold(ones_sum(f, 14, 20, 32'h0));
        f[24] = c[15:8]; f[25] = c[7:0];
        sum = ones_sum(f, 34, 8 + n, 32'h0);
        c   = csum_fold(sum);
        f[36] = c[15:8]; f[37] = c[7:0];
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
        send_wire(f);
    endtask

    //----------------------------------------------------------------
    // The client, at station peer
    //----------------------------------------------------------------
    function automatic tcp_hdr_t sta_hdr(input int s, input logic [7:0] fl, input logic [31:0] sq,
                                         input logic [31:0] ak, input logic [15:0] m);
        tcp_hdr_t h = '0;
        h.dst_mac = LOCAL_MAC; h.src_mac = sta_mac(s);
        h.ip_id = 16'($urandom()); h.df = 1'b1; h.ttl = 8'd64;
        h.src_ip = sta_ip(s); h.dst_ip = LOCAL_IP;
        h.src_port = sta_port(s); h.dst_port = LISTEN;
        h.seq = sq; h.ack = ak; h.flags = fl; h.window = 16'd64240;
        h.urgent = 16'h0; h.mss = m;
        return h;
    endfunction

    task automatic wait_frames(input integer n, input string what);
        integer g;
        g = 0;
        while (fcount < n && g < 6000) begin @(posedge clock); g = g + 1; end
        if (fcount < n) begin errors = errors + 1; $error("%s: no frame", what); end
        @(negedge clock);
    endtask

    task automatic open(input int s, input logic [31:0] isn);
        tcp_hdr_t h;
        peer = s;
        cli_isn = isn;
        h = sta_hdr(s, F_SYN, cli_isn, 32'h0, 16'd1460);
        send_wire(build_frame(h, bytes_new(0)));
        wait_frames(fcount + 1, "syn-ack");
        while (!(lf.flags == (F_SYN|F_ACK)) && fcount < 1000000) wait_frames(fcount + 1, "syn-ack");
        check(lf.ack == cli_isn + 1 && lf.mss == 16'd1460, "syn-ack fields");
        sent_n = 0; echo_hi = 0; acked = 0;
        our_isn = lf.seq;
        cli_nxt = cli_isn + 32'd1;
        h = sta_hdr(s, F_ACK, cli_nxt, our_isn + 1, 16'h0);
        send_wire(build_frame(h, bytes_new(0)));
        repeat (20) @(posedge clock);
        check(conn && pip == sta_ip(s) && pport == sta_port(s), "connected to the station that asked");
    endtask

    // One data segment, sent again until acknowledged; a ping from
    // station chase right behind it when chase is not negative
    task automatic send_data(input bytes_t d, input int gaps, input int chase = -1);
        tcp_hdr_t    h;
        integer      g, tries;
        logic [31:0] target;
        for (int i = 0; i < d.size(); i++) stream[sent_n + i] = d[i];
        sent_n = sent_n + d.size();
        target = cli_nxt + 32'(d.size());
        tries  = 0;
        while (tries < 20) begin
            acked = echo_hi;
            h = sta_hdr(peer, F_PSH|F_ACK, cli_nxt, our_isn + 32'd1 + 32'(acked), 16'h0);
            send_wire(build_frame(h, d), gaps);
            if (chase >= 0 && tries == 0) send_ping(chase, $urandom_range(0, 60));
            g = 0;
            while (srv_ack != target && g < 400) begin @(posedge clock); g = g + 1; end
            if (srv_ack == target) break;
            tries = tries + 1;
        end
        if (srv_ack != target) begin errors = errors + 1; $error("a segment was never acknowledged"); end
        cli_nxt = target;
    endtask

    task automatic settle(input string what);
        tcp_hdr_t h;
        integer   g;
        g = 0;
        while ((echo_hi != sent_n || acked != sent_n) && g < 200) begin
            acked = echo_hi;
            h = sta_hdr(peer, F_ACK, cli_nxt, our_isn + 32'd1 + 32'(acked), 16'h0);
            send_wire(build_frame(h, bytes_new(0)));
            repeat (40) @(posedge clock);
            g = g + 1;
        end
        check(echo_hi == sent_n, $sformatf("%s: %0d bytes came back of %0d", what, echo_hi, sent_n));
        g = 0;
        while (icmp_rd != icmp_wr && g < 5000) begin @(posedge clock); g = g + 1; end
        check(icmp_rd == icmp_wr, {what, ": every echo reply came"});
    endtask

    task automatic close(input string what);
        tcp_hdr_t h;
        integer   g;
        h = sta_hdr(peer, F_FIN|F_ACK, cli_nxt, our_isn + 32'd1 + 32'(acked), 16'h0);
        send_wire(build_frame(h, bytes_new(0)));
        cli_nxt = cli_nxt + 32'd1;
        g = 0;
        wait_frames(fcount + 1, {what, ": our fin"});
        while (!(lf.flags[0] && !lf.flags[2]) && g < 20) begin wait_frames(fcount + 1, {what, ": our fin"}); g = g + 1; end
        check(lf.flags[0] && lf.ack == cli_nxt && lf.seq == our_isn + 32'd1 + 32'(sent_n), {what, ": our FIN"});
        h = sta_hdr(peer, F_ACK, cli_nxt, lf.seq + 1, 16'h0);
        send_wire(build_frame(h, bytes_new(0)));
        repeat (30) @(posedge clock);
        check(!conn, {what, ": closed"});
    endtask

    // A SYN from a station that is not the peer: a reset, to it
    task automatic knock_from(input int s);
        tcp_hdr_t h;
        integer   c0;
        c0 = n_rst;
        knock = s;
        h = sta_hdr(s, F_SYN, $urandom(), 32'h0, 16'd1460);
        send_wire(build_frame(h, bytes_new(0)));
        while (n_rst == c0 && fcount < 1000000) wait_frames(fcount + 1, "reset");
        check(n_rst == c0 + 1 && lf.flags == (F_RST|F_ACK) && lf.ack == h.seq + 32'd1,
              "a knock is answered with a reset that acknowledges it");
        check(conn, "the connection survives a knock");
    endtask

    //----------------------------------------------------------------
    // Test
    //----------------------------------------------------------------
    integer other, n;

    initial begin
        sreset = 1'b1;
        s_tvalid = 1'b0; s_tlast = 1'b0; s_tuser = 1'b0; s_tdata = '0; s_tkeep = '0;
        repeat (5) @(negedge clock);
        sreset = 1'b0;
        repeat (3) @(negedge clock);

        // A ping before anything
        send_ping(1, 32);
        wait_frames(1, "ping");
        check(n_icmp == 1, "a ping is answered");

        for (int round = 0; round < 6; round++) begin
            peer = round % NB_STA;
            ready_mode = round % 2;
            loop_stall = 1'(round / 3);
            open(peer, 32'h1000_0000 * 32'(round + 1) + 32'hFFFF_FF00 * 32'(round == 2));
            for (int i = 0; i < 60; i++) begin
                other = (peer + $urandom_range(1, NB_STA - 1)) % NB_STA;
                n = i < 24 ? i + 1 : $urandom_range(1, 300);
                case ($urandom_range(0, 5))
                    // a ping from another station one cycle ahead
                    0:       begin send_ping(other, $urandom_range(0, 60)); send_data(rnd_bytes(n), 0); end
                    // and one cycle behind
                    1:       send_data(rnd_bytes(n), 0, other);
                    2:       begin knock_from(other); send_data(rnd_bytes(n), 1); end
                    default: send_data(rnd_bytes(n), $urandom_range(0, 1));
                endcase
            end
            settle("round");
            close("round");
        end
        check(n_resend == 0, $sformatf("%0d retransmissions with nothing lost", n_resend));

        $display("axi_stream_eth_tcp_endpoint_64b_tb: %0d checks, %0d TCP frames, %0d echo replies, %0d resets",
                 checks, n_tcp, n_icmp, n_rst);
        if (errors == 0) $display("axi_stream_eth_tcp_endpoint_64b_tb: ALL TESTS PASSED");
        else             $display("axi_stream_eth_tcp_endpoint_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // A run that has gone wrong is not worth its time
    always @(posedge clock) begin
        if (errors > 200) begin
            $display("axi_stream_eth_tcp_endpoint_64b_tb: run abandoned");
            $display("axi_stream_eth_tcp_endpoint_64b_tb: %0d ERROR(S)", errors);
            $finish;
        end
    end

    initial begin
        #400_000_000;
        $display("axi_stream_eth_tcp_endpoint_64b_tb: watchdog, 1 ERROR(S)");
        $finish;
    end

endmodule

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
// Title         : AXI Stream TCP Socket, 64-bit streams, testbench
//-----------------------------------------------------------------------------
// File          : axi_stream_tcp_socket_64b_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: A client built on tcp_model_pkg opens, uses and closes
// connections on the socket, whose m_app is wired back to s_app: an
// echo server. Every frame the socket emits is parsed by the model,
// which verifies both checksums, and its payload is compared with the
// bytes the socket owes at that sequence number, retransmissions
// included. What m_app delivers is compared, byte by byte and in
// order, with what the client had accepted.
//
// It walks what the byte-wide bench walks -- the passive open, the
// echo, the close through the tokens, data and SYN-ACK
// retransmission, an old segment, a foreign SYN, a peer reset, the
// zero-window probe, the idle limit -- then what the 64-bit datapath
// adds: hundreds of segments of every length with gaps, the output
// and the echo loop stalled at random, so that pushes land on every
// lane of the ring and segments are cut from every lane; a peer MSS
// of 101; acknowledgements held back until the ring then the receive
// FIFO fill and segments are refused, then sent again; a corrupt and
// an out-of-order segment; a FIN that carries data; the give-up after
// MAX_RETRIES; and pushes driven straight into s_app, longer than a
// segment, with and without the peer's MSS option.
//
// The limits are then met to the unit, with the application held:
// the receive FIFO filled to its last beat and to its last frame
// slot, the window advertised at each step, a segment a beat too
// long and a FIN whose data has no room refused, a FIN whose token
// has none kept until there is; the ring filled to its last whole
// beat and the push FIFO to its last push; the retransmission timer
// restarted by an acknowledgement and the retry count cleared by
// one; a FIN behind one to twenty-four bytes, with and without
// options; a reset while a segment is being staged.
//
// The side-bands of a segment are scrambled as soon as its last beat
// is in: the socket must use the ones the parser delays.
//
// Reports axi_stream_tcp_socket_64b_tb: ALL TESTS PASSED or N ERROR(S).

`timescale 1 ns / 100 ps

module axi_stream_tcp_socket_64b_tb;
    import tcp_model_pkg::*;

    localparam logic [47:0] LOCAL_MAC  = 48'h02_00_00_00_00_2a;
    localparam logic [31:0] LOCAL_IP   = 32'hc0a85a2a;   // 192.168.90.42
    localparam logic [15:0] LISTEN     = 16'd23;
    localparam logic [47:0] CLI_MAC    = 48'h3c_97_0e_12_34_56;
    localparam logic [31:0] CLI_IP     = 32'hc0a85a01;   // 192.168.90.1
    localparam logic [15:0] CLI_PORT   = 16'd51234;

    localparam int DUT_MSS     = 600;
    localparam int RX_BYTES    = 512;   // receive FIFO, 64 beats
    localparam int MAX_RETRIES = 4;

    logic        clock, sreset;

    logic [63:0] s_tdata;
    logic [7:0]  s_tkeep;
    logic        s_tuser, s_tvalid, s_tlast, s_tready;
    logic [31:0] s_src_ip, s_dst_ip;
    logic [15:0] s_length;
    logic [47:0] s_src_mac;

    logic [63:0] m_tdata;
    logic [7:0]  m_tkeep;
    logic        m_tuser, m_tvalid, m_tlast, m_tready;

    logic [63:0] mapp_tdata, sapp_tdata;
    logic [7:0]  mapp_tkeep, sapp_tkeep;
    logic        mapp_tuser, mapp_tvalid, mapp_tlast, mapp_tready;
    logic        sapp_tuser, sapp_tvalid, sapp_tlast, sapp_tready;

    logic        conn;
    logic [31:0] pip;
    logic [15:0] pport;

    integer errors = 0;
    integer checks = 0;

    //----------------------------------------------------------------
    // DUT. Small buffers and timers, so that full buffers,
    // retransmission and the idle limit are within reach
    //----------------------------------------------------------------
    axi_stream_tcp_socket_64b #(
        .LOG2_RX_DEPTH (6), .LOG2_RX_FRAMES (3), .LOG2_TX_DEPTH (10), .LOG2_TX_PUSHES (3),
        .MSS (DUT_MSS), .RTO_CLOCKS (300), .MAX_RETRIES (MAX_RETRIES),
        .IDLE_CLOCKS (64'd5000), .ACK_DELAY_CLOCKS (8)
    ) dut (
        .clock (clock), .sreset (sreset),
        .local_mac (LOCAL_MAC), .local_ip (LOCAL_IP), .listen_port (LISTEN),
        .s_axi_tdata (s_tdata), .s_axi_tkeep (s_tkeep), .s_axi_tuser (s_tuser),
        .s_axi_tvalid (s_tvalid), .s_axi_tlast (s_tlast), .s_axi_tready (s_tready),
        .s_src_ip (s_src_ip), .s_dst_ip (s_dst_ip), .s_length (s_length), .s_src_mac (s_src_mac),
        .m_axi_tdata (m_tdata), .m_axi_tkeep (m_tkeep), .m_axi_tuser (m_tuser),
        .m_axi_tvalid (m_tvalid), .m_axi_tlast (m_tlast), .m_axi_tready (m_tready),
        .m_app_tdata (mapp_tdata), .m_app_tkeep (mapp_tkeep), .m_app_tuser (mapp_tuser),
        .m_app_tvalid (mapp_tvalid), .m_app_tlast (mapp_tlast), .m_app_tready (mapp_tready),
        .s_app_tdata (sapp_tdata), .s_app_tkeep (sapp_tkeep), .s_app_tuser (sapp_tuser),
        .s_app_tvalid (sapp_tvalid), .s_app_tlast (sapp_tlast), .s_app_tready (sapp_tready),
        .connected (conn), .peer_ip (pip), .peer_port (pport)
    );

    initial clock = 0;
    always #10 clock = !clock;

    task automatic check(input bit ok, input string what);
        checks = checks + 1;
        if (!ok) begin errors = errors + 1; $error("%s", what); end
    endtask

    //----------------------------------------------------------------
    // The application: the echo wire, stalled at random when
    // loop_stall is set, or the bench driving s_app itself
    //----------------------------------------------------------------
    logic        direct = 1'b0;
    logic        app_hold = 1'b0;   // m_app is not read
    logic        loop_stall = 1'b0;
    logic        loop_en;
    logic [63:0] d_tdata;
    logic [7:0]  d_tkeep;
    logic        d_tuser, d_tvalid, d_tlast;

    always_ff @(posedge clock) begin
        if (sreset) loop_en <= 1'b1;
        else        loop_en <= !loop_stall || $urandom_range(0, 2) == 0;
    end

    assign sapp_tdata  = direct ? d_tdata  : mapp_tdata;
    assign sapp_tkeep  = direct ? d_tkeep  : mapp_tkeep;
    assign sapp_tuser  = direct ? d_tuser  : mapp_tuser;
    assign sapp_tvalid = direct ? d_tvalid : mapp_tvalid && loop_en && !app_hold;
    assign sapp_tlast  = direct ? d_tlast  : mapp_tlast;
    assign mapp_tready = !app_hold && (direct ? 1'b1 : sapp_tready && loop_en);

    //----------------------------------------------------------------
    // The stream of one connection. stream[n] is the byte the socket
    // owes at sequence our_isn + 1 + n: what the client had accepted,
    // in echo mode, or what the bench pushed into s_app
    //----------------------------------------------------------------
    logic [7:0]  stream [0:131071];
    integer      sent_n;       // bytes of the stream so far
    integer      echo_hi;      // bytes of it the socket has sent
    integer      app_n;        // bytes of it m_app has delivered
    integer      app_frames;   // frames m_app has delivered, tokens left out
    integer      app_tokens;   // close tokens m_app has delivered
    logic [31:0] our_isn, cli_isn, cli_nxt;

    //----------------------------------------------------------------
    // Output: every frame is parsed and checked as it ends
    //----------------------------------------------------------------
    integer      ready_mode = 0;   // 0 always, 1 two in three, 2 never
    logic [7:0]  cap [0:2047];
    integer      capn = 0;
    integer      fcount = 0;
    bytes_t      capd, lpl;
    tcp_hdr_t    lf;               // the last frame
    integer      lpl_n;            // and the length of its payload
    string       perr;
    bit          pok;
    logic [31:0] srv_ack;          // the last acknowledgement seen
    logic [15:0] srv_wnd;
    integer      n_rst = 0, n_resend = 0, max_pl = 0;
    logic [15:0] src_port_owed = LISTEN;  // source port every frame must carry
    logic [63:0] st_data;
    logic [7:0]  st_keep;
    logic        st_last;
    logic        st_pending = 1'b0;

    always_ff @(posedge clock) begin
        if (sreset) m_tready <= 1'b0;
        else        m_tready <= ready_mode == 0 || (ready_mode == 1 && $urandom_range(0, 2) != 0);
    end

    always @(posedge clock) begin : monitor
        integer nk, off;
        if (!sreset) begin
            if (s_tready !== 1'b1) begin errors = errors + 1; $error("s_axi_tready is low"); end

            if (st_pending && (!m_tvalid || m_tdata !== st_data || m_tkeep !== st_keep
                               || m_tlast !== st_last)) begin
                errors = errors + 1; $error("a stalled beat changed");
            end
            st_pending <= m_tvalid && !m_tready;
            st_data    <= m_tdata;
            st_keep    <= m_tkeep;
            st_last    <= m_tlast;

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
                    capd = new[capn];
                    for (int i = 0; i < capn; i++) capd[i] = cap[i];
                    capn = 0;
                    parse_frame(capd, lf, perr, pok);
                    checks = checks + 1;
                    if (!pok) begin
                        errors = errors + 1;
                        $error("frame %0d does not parse: %s\n  %s", fcount, perr, bytes_hex(capd));
                    end
                    else begin
                        lpl   = frame_payload(capd);
                        lpl_n = lpl.size();
                        if (lf.src_mac != LOCAL_MAC || lf.src_ip != LOCAL_IP || lf.src_port != src_port_owed) begin
                            errors = errors + 1; $error("frame %0d: not from us", fcount);
                        end
                        if (lf.flags[2]) n_rst = n_rst + 1;
                        if (lf.flags[4] && !lf.flags[2]) begin
                            srv_ack = lf.ack;
                            srv_wnd = lf.window;
                            if (lf.window > 16'(RX_BYTES) || lf.window[2:0] != 3'd0) begin
                                errors = errors + 1; $error("frame %0d: window %0d", fcount, lf.window);
                            end
                        end
                        if (lpl_n != 0) begin
                            off = int'(lf.seq - (our_isn + 32'd1));
                            if (lpl_n > max_pl) max_pl = lpl_n;
                            checks = checks + 1;
                            if (off < 0 || off + lpl_n > sent_n) begin
                                errors = errors + 1;
                                $error("frame %0d: %0d bytes at offset %0d of a stream of %0d",
                                       fcount, lpl_n, off, sent_n);
                            end
                            else begin
                                for (int i = 0; i < lpl_n; i++) begin
                                    if (lpl[i] !== stream[off + i]) begin
                                        errors = errors + 1;
                                        $error("frame %0d: byte %0d of the stream is %02x, %02x expected",
                                               fcount, off + i, lpl[i], stream[off + i]);
                                        break;
                                    end
                                end
                                if (off < echo_hi) n_resend = n_resend + 1;
                                else if (off != echo_hi) begin
                                    errors = errors + 1;
                                    $error("frame %0d: offset %0d past the %0d bytes sent", fcount, off, echo_hi);
                                end
                                if (off + lpl_n > echo_hi) echo_hi = off + lpl_n;
                            end
                        end
                    end
                    fcount = fcount + 1;
                end
            end

            // What the application is given, in echo mode
            if (mapp_tvalid && mapp_tready && !direct) begin
                nk = 0;
                for (int l = 0; l < 8; l++) if (mapp_tkeep[l]) nk = nk + 1;
                if (mapp_tuser) begin
                    app_tokens = app_tokens + 1;
                    if (!mapp_tlast) begin errors = errors + 1; $error("a token of several beats"); end
                end
                else begin
                    if (mapp_tlast ? (nk == 0 || mapp_tkeep != 8'((1 << nk) - 1)) : mapp_tkeep !== 8'hFF) begin
                        errors = errors + 1; $error("m_app: tkeep %02x, tlast %0d", mapp_tkeep, mapp_tlast);
                    end
                    for (int l = 0; l < nk; l++) begin
                        if (app_n + l >= sent_n || mapp_tdata[8*l +: 8] !== stream[app_n + l]) begin
                            errors = errors + 1;
                            $error("m_app: byte %0d is %02x, %02x expected of %0d",
                                   app_n + l, mapp_tdata[8*l +: 8], stream[app_n + l], sent_n);
                            break;
                        end
                    end
                    app_n = app_n + nk;
                    if (mapp_tlast) app_frames = app_frames + 1;
                end
            end
        end
    end

    task automatic wait_frame(input integer n, input string what);
        integer g;
        g = 0;
        while (fcount < n && g < 3000) begin @(posedge clock); g = g + 1; end
        if (fcount < n) begin errors = errors + 1; $error("%s: no frame (have %0d want %0d)", what, fcount, n); end
        @(negedge clock);
    endtask

    //----------------------------------------------------------------
    // Drive one segment with its side-bands
    //   gaps: one cycle in gaps+1 carries a beat, 0 for none
    //----------------------------------------------------------------
    task automatic send_seg(input bytes_t seg, input int gaps = 0,
                            input logic [31:0] sip = CLI_IP, input logic [47:0] smac = CLI_MAC);
        integer n, i, k;
        n = seg.size();
        i = 0;
        @(negedge clock);
        s_src_ip = sip; s_dst_ip = LOCAL_IP; s_src_mac = smac; s_length = 16'(n);
        while (i < n) begin
            if (gaps != 0 && $urandom_range(0, gaps) != 0) begin
                s_tvalid = 1'b0;
                s_tdata  = {$urandom(), $urandom()};
            end
            else begin
                k = n - i >= 8 ? 8 : n - i;
                s_tvalid = 1'b1;
                s_tuser  = 1'b0;
                s_tlast  = i + k == n;
                s_tkeep  = s_tlast ? 8'((1 << k) - 1) : 8'($urandom());
                s_tdata  = {$urandom(), $urandom()};
                for (int l = 0; l < k; l++) s_tdata[8*l +: 8] = seg[i + l];
                i = i + k;
            end
            @(negedge clock);
        end
        s_tvalid = 1'b0; s_tlast = 1'b0;
        // The live side-bands now belong to nobody
        s_src_ip = $urandom(); s_dst_ip = $urandom(); s_length = 16'($urandom());
        s_src_mac = 48'({$urandom(), $urandom()});
    endtask

    //----------------------------------------------------------------
    // The client
    //----------------------------------------------------------------
    integer      ack_mode = 0;     // 0: acknowledge all that came, 1: a byte a segment, 2: nothing
    integer      acked;            // stream bytes the client has acknowledged
    logic [15:0] cli_wnd = 16'd64240;
    integer      refused = 0;      // segments sent again for want of an acknowledgement

    function automatic tcp_hdr_t cli_hdr(input logic [7:0] fl, input logic [31:0] sq,
                                         input logic [31:0] ak, input logic [15:0] m);
        tcp_hdr_t h = '0;
        h.src_ip = CLI_IP; h.dst_ip = LOCAL_IP;
        h.src_port = CLI_PORT; h.dst_port = LISTEN;
        h.seq = sq; h.ack = ak; h.flags = fl; h.window = cli_wnd;
        h.urgent = 16'h0; h.mss = m;
        return h;
    endfunction

    function automatic logic [31:0] cli_ack();
        return our_isn + 32'd1 + 32'(acked);
    endfunction

    task automatic advance_ack;
        if (ack_mode == 0) acked = echo_hi;
        else if (ack_mode == 1 && acked < echo_hi) acked = acked + 1;
    endtask

    // Open: SYN, SYN-ACK, ACK
    task automatic open(input logic [31:0] isn, input logic [15:0] m, input string what);
        tcp_hdr_t h;
        integer   g;
        cli_isn = isn;
        h = cli_hdr(F_SYN, cli_isn, 32'h0, m);
        send_seg(build_tcp(h, bytes_new(0)));
        // A segment staged as the connection before ended may still
        // leave ahead of the SYN-ACK: it belongs to the old stream
        g = 0;
        wait_frame(fcount + 1, {what, ": syn-ack"});
        while (!lf.flags[1] && g < 8) begin wait_frame(fcount + 1, {what, ": syn-ack"}); g = g + 1; end
        sent_n = 0; echo_hi = 0; app_n = 0; app_frames = 0; app_tokens = 0; acked = 0;
        max_pl = 0; n_resend = 0;
        check(lf.flags == (F_SYN|F_ACK), $sformatf("%s: syn-ack flags %02x", what, lf.flags));
        check(lf.ack == cli_isn + 1, $sformatf("%s: syn-ack ack %08x", what, lf.ack));
        check(lf.mss == 16'(DUT_MSS), $sformatf("%s: syn-ack mss %0d", what, lf.mss));
        check(lf.dst_ip == CLI_IP && lf.dst_mac == CLI_MAC && lf.dst_port == CLI_PORT,
              {what, ": syn-ack addressing"});
        check(lf.window == 16'(RX_BYTES), $sformatf("%s: syn-ack window %0d", what, lf.window));
        our_isn = lf.seq;
        cli_nxt = cli_isn + 32'd1;
        h = cli_hdr(F_ACK, cli_nxt, our_isn + 1, 16'h0);
        send_seg(build_tcp(h, bytes_new(0)));
        repeat (10) @(posedge clock);
        check(conn, {what, ": connected after the handshake"});
        check(pip == CLI_IP && pport == CLI_PORT, {what, ": peer reported"});
    endtask

    // One data segment, sent again until the socket acknowledges it
    task automatic send_data(input bytes_t d, input int gaps, input logic [7:0] fl = F_PSH|F_ACK,
                             input logic [15:0] m = 16'h0);
        tcp_hdr_t h;
        integer   g, tries;
        logic [31:0] target;
        for (int i = 0; i < d.size(); i++) stream[sent_n + i] = d[i];
        sent_n = sent_n + d.size();
        target = cli_nxt + 32'(d.size()) + (fl[0] ? 32'd1 : 32'd0);
        tries  = 0;
        while (tries < 60) begin
            advance_ack();
            h = cli_hdr(fl, cli_nxt, cli_ack(), m);
            send_seg(build_tcp(h, d), gaps);
            g = 0;
            while (srv_ack != target && g < 150) begin @(posedge clock); g = g + 1; end
            if (srv_ack == target) break;
            tries   = tries + 1;
            refused = refused + 1;
            // Room is made by acknowledging what came back
            if (ack_mode == 1) ack_mode = 0;
        end
        if (srv_ack != target) begin
            errors = errors + 1; $error("a segment of %0d bytes was never acknowledged", d.size());
        end
        cli_nxt = target;
    endtask

    // Acknowledge until the whole stream has come back
    task automatic settle(input string what);
        tcp_hdr_t h;
        integer   g;
        g = 0;
        while ((echo_hi != sent_n || acked != sent_n) && g < 200) begin
            acked = echo_hi;
            h = cli_hdr(F_ACK, cli_nxt, cli_ack(), 16'h0);
            send_seg(build_tcp(h, bytes_new(0)));
            repeat (40) @(posedge clock);
            g = g + 1;
        end
        check(echo_hi == sent_n, $sformatf("%s: %0d bytes came back of %0d", what, echo_hi, sent_n));
        check(direct || app_n == sent_n,
              $sformatf("%s: %0d bytes delivered of %0d", what, app_n, sent_n));
    endtask

    // A segment that must not be taken: answered with a bare
    // acknowledgement of what is still expected, nothing delivered
    task automatic expect_refused(input bytes_t d, input logic [7:0] fl, input string what);
        tcp_hdr_t h;
        integer   a0;
        a0 = app_tokens;
        h = cli_hdr(fl, cli_nxt, cli_ack(), 16'h0);
        send_seg(build_tcp(h, d));
        wait_frame(fcount + 1, what);
        check(lf.flags == F_ACK && lpl_n == 0 && lf.ack == cli_nxt,
              $sformatf("%s: refused, ack %08x for %08x", what, lf.ack, cli_nxt));
        repeat (20) @(posedge clock);
        check(app_tokens == a0, {what, ": no token"});
    endtask

    // Close from the peer: FIN, our FIN once the token loops back, ACK
    task automatic close(input string what);
        tcp_hdr_t h;
        h = cli_hdr(F_FIN|F_ACK, cli_nxt, cli_ack(), 16'h0);
        send_seg(build_tcp(h, bytes_new(0)));
        cli_nxt = cli_nxt + 32'd1;
        finish(what);
    endtask

    // The peer's FIN is in, cli_nxt past it: our FIN, and its ACK
    task automatic finish(input string what);
        tcp_hdr_t h;
        integer   g;
        g = 0;
        wait_frame(fcount, {what, ": our fin"});
        while (!lf.flags[0] && g < 40) begin wait_frame(fcount + 1, {what, ": our fin"}); g = g + 1; end
        check(lf.flags[0] && lf.ack == cli_nxt, $sformatf("%s: our FIN, flags %02x", what, lf.flags));
        check(lf.seq == our_isn + 32'd1 + 32'(sent_n), {what, ": our FIN follows the data"});
        check(app_tokens == 1, $sformatf("%s: %0d close tokens", what, app_tokens));
        h = cli_hdr(F_ACK, cli_nxt, lf.seq + 1, 16'h0);
        send_seg(build_tcp(h, bytes_new(0)));
        repeat (20) @(posedge clock);
        check(!conn, {what, ": closed after our FIN is acked"});
    endtask

    function automatic bytes_t rnd_bytes(input int n);
        bytes_t b = new[n];
        for (int i = 0; i < n; i++) b[i] = 8'($urandom());
        return b;
    endfunction

    // A push of n bytes driven into s_app, its last beat as given
    task automatic app_push(input int n, input int gaps);
        integer i, k, g;
        i = 0;
        while (i < n) begin
            @(negedge clock);
            if (gaps != 0 && $urandom_range(0, gaps) != 0) begin
                d_tvalid = 1'b0;
            end
            else begin
                k = n - i >= 8 ? 8 : n - i;
                d_tvalid = 1'b1; d_tuser = 1'b0;
                d_tlast  = i + k == n;
                d_tkeep  = d_tlast ? 8'((1 << k) - 1) : 8'($urandom());
                d_tdata  = {$urandom(), $urandom()};
                for (int l = 0; l < k; l++) stream[sent_n + i + l] = d_tdata[8*l +: 8];
                g = 0;
                @(posedge clock);
                while (!sapp_tready && g < 5000) begin @(posedge clock); g = g + 1; end
                if (g >= 5000) begin errors = errors + 1; $error("s_app never ready"); end
                i = i + k;
            end
        end
        @(negedge clock);
        d_tvalid = 1'b0; d_tlast = 1'b0;
        sent_n = sent_n + n;
    endtask

    // One full beat, a push of its own, offered to s_app for
    // cycles clocks: how many times it was taken
    task automatic offer_beat(input int cycles, output integer taken);
        taken = 0;
        @(negedge clock);
        d_tvalid = 1'b1; d_tlast = 1'b1; d_tuser = 1'b0; d_tkeep = 8'hFF;
        d_tdata  = {$urandom(), $urandom()};
        for (int c = 0; c < cycles; c++) begin
            @(posedge clock);
            if (sapp_tready) taken = taken + 1;
            @(negedge clock);
        end
    endtask

    // The beat on offer is taken at last, and joins the stream
    task automatic take_beat(input string what);
        integer g;
        g = 0;
        @(posedge clock);
        while (!sapp_tready && g < 2000) begin @(posedge clock); g = g + 1; end
        if (g >= 2000) begin errors = errors + 1; $error("%s: the beat on offer was never taken", what); end
        for (int l = 0; l < 8; l++) stream[sent_n + l] = d_tdata[8*l +: 8];
        @(negedge clock);
        d_tvalid = 1'b0; d_tlast = 1'b0;
        sent_n = sent_n + 8;
    endtask

    task automatic send_ack;
        tcp_hdr_t h;
        h = cli_hdr(F_ACK, cli_nxt, cli_ack(), 16'h0);
        send_seg(build_tcp(h, bytes_new(0)));
    endtask

    task automatic send_rst;
        tcp_hdr_t h;
        h = cli_hdr(F_RST|F_ACK, cli_nxt, cli_ack(), 16'h0);
        send_seg(build_tcp(h, bytes_new(0)));
        repeat (10) @(posedge clock);
        check(!conn, "closed by a peer RST");
    endtask

    //----------------------------------------------------------------
    // Test
    //----------------------------------------------------------------
    integer   taken;
    bytes_t   d8;
    tcp_hdr_t h, hf;
    bytes_t   seg, pl;
    integer   c0, n, r0, e0, a0;

    initial begin
        sreset = 1'b1;
        s_tvalid = 1'b0; s_tlast = 1'b0; s_tuser = 1'b0; s_tdata = '0; s_tkeep = '0;
        s_src_ip = 32'h0; s_dst_ip = 32'h0; s_src_mac = 48'h0; s_length = 16'h0;
        d_tvalid = 1'b0; d_tlast = 1'b0; d_tuser = 1'b0; d_tdata = '0; d_tkeep = '0;
        sent_n = 0; echo_hi = 0; app_n = 0; app_frames = 0; app_tokens = 0; acked = 0;
        our_isn = '0; srv_ack = '0; srv_wnd = '0;
        repeat (5) @(negedge clock);
        sreset = 1'b0;
        @(negedge clock);

        //============================================================
        // 1. Open, "hello" echoed, close
        //============================================================
        open(32'h1A2B3C4D, 16'd1460, "first");
        send_data(bytes_from_hex("68656c6c6f"), 0);
        wait_frame(fcount, "echo");
        while (echo_hi != 5 && fcount < 50) wait_frame(fcount + 1, "echo");
        check(lf.flags[3] && lf.flags[4], $sformatf("echo PSH|ACK flags %02x", lf.flags));
        check(lf.seq == our_isn + 1 && lpl_n == 5, "echo at the first data sequence");
        check(lf.ack == cli_isn + 1 + 5, "echo acknowledges the data");
        settle("hello");
        check(app_frames == 1, "one frame for one segment");
        close("first");

        //============================================================
        // 2. Retransmission, an old segment, a foreign SYN, a reset
        //============================================================
        open(32'h55667700, 16'd1460, "second");
        ack_mode = 2;                         // the echo is never acknowledged
        send_data(bytes_from_hex("6162"), 0);
        while (echo_hi != 2) wait_frame(fcount + 1, "echo 2");
        c0 = n_resend;
        wait_frame(fcount + 1, "retransmit");
        check(n_resend == c0 + 1 && lf.seq == our_isn + 1 && lpl_n == 2, "retransmit repeats the segment");
        ack_mode = 0;
        settle("second");
        c0 = fcount; repeat (800) @(posedge clock);
        check(fcount == c0, "no more retransmits after the ack");

        // An old segment: a pure ACK, nothing delivered
        a0 = app_n;
        h = cli_hdr(F_PSH|F_ACK, cli_isn + 1, cli_ack(), 16'h0);
        send_seg(build_tcp(h, bytes_from_hex("6162")));
        wait_frame(fcount + 1, "old-seg ack");
        check(lf.flags == F_ACK && lpl_n == 0, $sformatf("old segment gets a bare ACK, flags %02x", lf.flags));
        check(lf.ack == cli_nxt && app_n == a0, "old segment is not delivered");

        // A segment ahead of the sequence: the same
        h = cli_hdr(F_PSH|F_ACK, cli_nxt + 32'd8, cli_ack(), 16'h0);
        send_seg(build_tcp(h, rnd_bytes(24)));
        wait_frame(fcount + 1, "early-seg ack");
        check(lf.flags == F_ACK && lf.ack == cli_nxt && app_n == a0, "a segment ahead is not delivered");

        // A corrupt segment: nothing at all, then the same one sound
        pl = rnd_bytes(37);
        h = cli_hdr(F_PSH|F_ACK, cli_nxt, cli_ack(), 16'h0);
        seg = build_tcp(h, pl);
        seg[30] = seg[30] ^ 8'h10;
        c0 = fcount;
        send_seg(seg);
        repeat (100) @(posedge clock);
        check(fcount == c0 && app_n == a0, "a corrupt segment is ignored");
        send_data(pl, 1);
        settle("after the corrupt segment");

        // A SYN from another port while connected: a reset to it
        hf = cli_hdr(F_SYN, 32'hAAAA0000, 32'h0, 16'h0);
        hf.src_port = 16'd40000; hf.src_ip = 32'h0a000001;
        c0 = n_rst;
        send_seg(build_tcp(hf, bytes_new(0)), 0, 32'h0a000001, 48'h112233445566);
        wait_frame(fcount + 1, "foreign reset");
        check(n_rst == c0 + 1 && lf.flags == (F_RST|F_ACK), $sformatf("foreign SYN gets a RST, flags %02x", lf.flags));
        check(lf.dst_port == 16'd40000 && lf.dst_ip == 32'h0a000001 && lf.dst_mac == 48'h112233445566,
              "reset is addressed to the offender");
        check(lf.ack == 32'hAAAA0001 && lf.seq == 32'h0, "reset acknowledges the SYN");
        check(conn, "the connection survives a foreign SYN");

        // A SYN for a port nobody listens on: the reset leaves from
        // that port, or the client would not take it for an answer
        hf = cli_hdr(F_SYN, 32'hBBBB0000, 32'h0, 16'h0);
        hf.src_port = 16'd40001; hf.src_ip = 32'h0a000001; hf.dst_port = LISTEN + 16'd1;
        c0 = n_rst;
        src_port_owed = LISTEN + 16'd1;
        send_seg(build_tcp(hf, bytes_new(0)), 0, 32'h0a000001, 48'h112233445566);
        wait_frame(fcount + 1, "reset for another port");
        check(n_rst == c0 + 1 && lf.flags == (F_RST|F_ACK), $sformatf("SYN for another port gets a RST, flags %02x", lf.flags));
        check(lf.src_port == LISTEN + 16'd1 && lf.dst_port == 16'd40001,
              $sformatf("reset leaves from the port knocked on, %0d to %0d", lf.src_port, lf.dst_port));
        check(lf.ack == 32'hBBBB0001 && lf.seq == 32'h0, "reset acknowledges that SYN");
        check(conn, "the connection survives a SYN for another port");
        src_port_owed = LISTEN;

        // A peer RST closes
        h = cli_hdr(F_RST|F_ACK, cli_nxt, cli_ack(), 16'h0);
        send_seg(build_tcp(h, bytes_new(0)));
        repeat (10) @(posedge clock);
        check(!conn, "closed by a peer RST");

        //============================================================
        // 3. A lost SYN-ACK, the zero-window probe, the idle limit
        //============================================================
        cli_isn = 32'h20000000;
        sent_n = 0; echo_hi = 0; app_n = 0; app_frames = 0; app_tokens = 0; acked = 0;
        h = cli_hdr(F_SYN, cli_isn, 32'h0, 16'd1460);
        send_seg(build_tcp(h, bytes_new(0)));
        wait_frame(fcount + 1, "syn-ack 3");
        our_isn = lf.seq;
        wait_frame(fcount + 1, "syn-ack retransmit");
        check(lf.flags == (F_SYN|F_ACK) && lf.seq == our_isn, "syn-ack retransmitted with the same sequence");
        cli_nxt = cli_isn + 1;
        h = cli_hdr(F_ACK, cli_nxt, our_isn + 1, 16'h0);
        send_seg(build_tcp(h, bytes_new(0)));
        repeat (10) @(posedge clock);
        check(conn, "connected after the retransmit");

        // Data with a zero window: acknowledged, then probed with a byte
        cli_wnd = 16'h0;
        ack_mode = 2;
        send_data(bytes_from_hex("7879"), 0);
        check(echo_hi == 0, "nothing is sent into a zero window");
        wait_frame(fcount + 1, "persist probe");
        check(lpl_n == 1 && lf.seq == our_isn + 1, $sformatf("persist probe is one byte, len %0d", lpl_n));
        cli_wnd = 16'd4000;
        ack_mode = 0;
        acked = 0; echo_hi = 0;
        h = cli_hdr(F_ACK, cli_nxt, our_isn + 1, 16'h0);
        send_seg(build_tcp(h, bytes_new(0)));
        wait_frame(fcount + 1, "echo after window opens");
        check(lpl_n == 2 && lf.seq == our_isn + 1, "the queued echo is sent once the window opens");
        settle("zero window");
        cli_wnd = 16'd64240;

        // Idle: no traffic for IDLE_CLOCKS gives up with a RST
        c0 = n_rst;
        while (n_rst == c0 && conn) @(posedge clock);
        wait_frame(fcount, "idle");
        repeat (20) @(posedge clock);
        check(n_rst == c0 + 1 && lf.flags == (F_RST|F_ACK) && lf.dst_ip == CLI_IP && lf.dst_port == CLI_PORT,
              $sformatf("idle give-up sends a RST to the peer, flags %02x", lf.flags));
        check(lf.seq == our_isn + 1 + 2, "the give-up RST is at snd_nxt");
        check(!conn, "closed after the idle give-up");

        //============================================================
        // 4. Bulk: segments of every length, every pace
        //============================================================
        open(32'hFFFFF000, 16'd1460, "bulk");   // the client's sequence wraps
        for (int i = 0; i < 260; i++) begin
            if (i % 20 == 0) begin
                ready_mode = $urandom_range(0, 1);
                loop_stall = 1'($urandom());
            end
            n = i < 64 ? i + 1 : $urandom_range(1, 300);
            send_data(rnd_bytes(n), $urandom_range(0, 2));
        end
        settle("bulk");
        check(app_frames == 260, $sformatf("bulk: %0d frames delivered for 260 segments", app_frames));
        check(max_pl <= 300, "bulk: a segment is one push at most");
        // A FIN that carries data: the data, then the token
        pl = rnd_bytes(21);
        send_data(pl, 0, F_FIN|F_PSH|F_ACK);
        cli_nxt = cli_nxt - 32'd1;          // close() counts the FIN again
        repeat (40) @(posedge clock);
        check(app_n == sent_n && app_tokens == 1, "a FIN with data: the data then the token");
        // The FIN comes again, as if its acknowledgement were lost
        settle("bulk end");
        begin : fin_again
            h = cli_hdr(F_FIN|F_ACK, cli_nxt + 32'd1, cli_ack(), 16'h0);
            wait_frame(fcount, "fin");
            while (!lf.flags[0]) wait_frame(fcount + 1, "bulk: our fin");
            check(lf.flags[0] && lf.seq == our_isn + 32'd1 + 32'(sent_n) && lf.ack == cli_nxt + 32'd1,
                  "bulk: our FIN follows the data and acknowledges the peer's");
            check(app_tokens == 1, "bulk: one close token");
            h = cli_hdr(F_ACK, cli_nxt + 32'd1, lf.seq + 1, 16'h0);
            send_seg(build_tcp(h, bytes_new(0)));
            repeat (20) @(posedge clock);
            check(!conn, "bulk: closed after our FIN is acked");
        end
        ready_mode = 0; loop_stall = 1'b0;

        //============================================================
        // 5. A peer MSS of 101, acknowledgements held back: the ring
        //    then the receive FIFO fill, segments are refused
        //============================================================
        open(32'h00000010, 16'd101, "small mss");
        ack_mode = 1;
        r0 = refused;
        for (int i = 0; i < 120; i++) begin
            if (i == 60) begin ready_mode = 1; loop_stall = 1'b1; end
            if (i % 30 == 29) ack_mode = 1;
            send_data(rnd_bytes($urandom_range(1, 300)), $urandom_range(0, 1));
        end
        ack_mode = 0;
        settle("small mss");
        check(refused > r0, "small mss: segments were refused for want of room");
        check(max_pl == 101, $sformatf("small mss: the largest segment is %0d bytes", max_pl));
        // An echo left unacknowledged comes again from where it
        // started, a segment of it
        ack_mode = 2;
        ready_mode = 0; loop_stall = 1'b0;
        e0 = echo_hi;
        send_data(rnd_bytes(300), 0);
        while (echo_hi != sent_n) wait_frame(fcount + 1, "small mss: echo");
        c0 = n_resend;
        wait_frame(fcount + 1, "small mss: retransmit");
        check(n_resend == c0 + 1 && lpl_n == 101 && lf.seq == our_isn + 32'd1 + 32'(e0),
              $sformatf("small mss: %0d bytes sent again", lpl_n));
        ack_mode = 0;
        settle("small mss, sent again");
        ready_mode = 0; loop_stall = 1'b0;
        close("small mss");

        //============================================================
        // 6. Pushes into s_app, longer than a segment
        //============================================================
        // No MSS option: 536 bytes a segment
        direct = 1'b1;
        open(32'h31415926, 16'h0, "no option");
        app_push(700, 0);
        while (echo_hi < 536) wait_frame(fcount + 1, "no option: first segment");
        check(lpl_n == 536 && lf.seq == our_isn + 1, $sformatf("no option: first segment of %0d bytes", lpl_n));
        settle("no option");
        check(max_pl == 536, "no option: 536 then the rest");
        // Pushes of every length up to three beats, then long ones
        for (int i = 1; i <= 24; i++) begin
            app_push(i, i % 3);
            if (i % 5 == 0) settle("short pushes");
        end
        settle("short pushes");
        for (int i = 0; i < 12; i++) begin
            app_push($urandom_range(500, 900), $urandom_range(0, 1));
            settle("long pushes");
        end
        // A last beat that marks no lane is one byte
        @(negedge clock);
        d_tvalid = 1'b1; d_tlast = 1'b1; d_tkeep = 8'h00; d_tuser = 1'b0; d_tdata = {$urandom(), $urandom()};
        stream[sent_n] = d_tdata[7:0];
        @(posedge clock); while (!sapp_tready) @(posedge clock);
        @(negedge clock);
        d_tvalid = 1'b0; d_tlast = 1'b0;
        sent_n = sent_n + 1;
        settle("empty last beat");
        // The application closes: nothing more is taken, and a RST ends it
        h = cli_hdr(F_RST|F_ACK, cli_nxt, cli_ack(), 16'h0);
        send_seg(build_tcp(h, bytes_new(0)));
        repeat (10) @(posedge clock);
        check(!conn, "no option: closed by a peer RST");

        // The peer's MSS above ours: ours
        open(32'h27182818, 16'd1460, "large mss");
        app_push(900, 0);
        settle("large mss");
        check(max_pl == DUT_MSS, $sformatf("large mss: the largest segment is %0d bytes", max_pl));

        //============================================================
        // 7. Nothing is acknowledged: MAX_RETRIES, then a RST
        //============================================================
        app_push(40, 0);
        c0 = n_rst; r0 = n_resend; e0 = fcount;
        while (n_rst == c0 && fcount < e0 + 20) wait_frame(fcount + 1, "give up");
        check(n_resend - r0 == MAX_RETRIES, $sformatf("give up after %0d retransmissions", n_resend - r0));
        check(lf.flags == (F_RST|F_ACK) && lf.seq == our_isn + 32'd1 + 32'(sent_n), "give up with a RST at snd_nxt");
        repeat (20) @(posedge clock);
        check(!conn, "closed after the give-up");
        direct = 1'b0;

        // And the socket listens again
        open(32'h0BADF00D, 16'd1460, "again");
        send_data(rnd_bytes(100), 0);
        settle("again");
        close("again");

        //============================================================
        // 8. The receive FIFO to its last beat and its last frame
        //    slot: 64 beats, 8 segments
        //============================================================
        open(32'h10101010, 16'd1460, "hold");
        app_hold = 1'b1;
        for (int i = 0; i < 7; i++) send_data(rnd_bytes(64), 0);
        check(srv_wnd == 16'd64, $sformatf("hold: window %0d with 8 beats free", srv_wnd));
        // One byte over the room is one beat too many
        expect_refused(rnd_bytes(65), F_PSH|F_ACK, "hold: 65 bytes for 8 beats");
        send_data(rnd_bytes(64), 0);
        check(srv_wnd == 16'd0, $sformatf("hold: window %0d when full", srv_wnd));
        // A FIN whose data has no room is not a FIN yet
        expect_refused(rnd_bytes(8), F_FIN|F_PSH|F_ACK, "hold: a FIN with data and no room");
        check(app_n == 0, "hold: nothing read while held");
        app_hold = 1'b0;
        settle("hold, beats");

        // Eight segments of a byte: beats to spare and no slot
        app_hold = 1'b1;
        for (int i = 0; i < 8; i++) send_data(rnd_bytes(1), 0);
        check(srv_wnd == 16'd448, $sformatf("hold: window %0d with 56 beats free", srv_wnd));
        expect_refused(rnd_bytes(1), F_PSH|F_ACK, "hold: a ninth segment");
        // A bare FIN is taken, and its token waits for a slot
        h = cli_hdr(F_FIN|F_ACK, cli_nxt, cli_ack(), 16'h0);
        send_seg(build_tcp(h, bytes_new(0)));
        cli_nxt = cli_nxt + 32'd1;
        wait_frame(fcount + 1, "hold: fin ack");
        check(lf.flags == F_ACK && lf.ack == cli_nxt, "hold: a bare FIN is acknowledged with no slot free");
        repeat (60) @(posedge clock);
        check(app_tokens == 0 && conn, "hold: the token waits");
        // A slot comes free while a payload that is not stored goes
        // by: the token must still be written, once it has passed
        h = cli_hdr(F_PSH|F_ACK, cli_nxt, cli_ack(), 16'h0);
        fork
            send_seg(build_tcp(h, rnd_bytes(400)));
            begin
                repeat (20) @(negedge clock);
                app_hold = 1'b0;
            end
        join
        settle("hold, slots");
        finish("hold");

        // What was not read when a connection is reset is not
        // delivered to the next
        open(32'h20202020, 16'd1460, "stale");
        app_hold = 1'b1;
        send_data(rnd_bytes(40), 0);
        send_rst();
        open(32'h30303030, 16'd1460, "fresh");
        app_hold = 1'b0;
        repeat (60) @(posedge clock);
        check(app_n == 0 && echo_hi == 0, "fresh: nothing of the connection before");
        send_data(rnd_bytes(20), 0);
        settle("fresh");
        send_rst();

        //============================================================
        // 9. The ring to its last whole beat, the pushes to the last
        //============================================================
        direct = 1'b1;
        open(32'h40404040, 16'd1460, "ring");
        ack_mode = 2;
        app_push(1016, 0);               // 1024 bytes: room for one beat more
        app_push(1, 0);                  // taken: one byte of it used
        while (echo_hi != 1017) wait_frame(fcount + 1, "ring: fill");
        // Seven bytes are free: a beat must wait, through a
        // retransmission of the oldest bytes, which it would overwrite
        r0 = n_resend;
        offer_beat(700, taken);
        check(taken == 0, $sformatf("ring: a beat taken %0d times with 7 bytes free", taken));
        check(n_resend > r0 && conn, "ring: the oldest bytes were sent again meanwhile");
        ack_mode = 0; advance_ack(); send_ack();
        take_beat("ring");
        settle("ring");

        // Eight pushes wait on a closed window: a ninth must wait too
        cli_wnd = 16'h0;
        send_ack();
        repeat (10) @(posedge clock);
        for (int i = 0; i < 8; i++) app_push(1, 0);
        offer_beat(100, taken);
        check(taken == 0, $sformatf("pushes: a ninth push taken %0d times", taken));
        cli_wnd = 16'd64240;
        e0 = echo_hi;
        send_ack();
        take_beat("pushes");
        settle("pushes");
        check(max_pl <= DUT_MSS, "pushes: segments within the MSS");

        //============================================================
        // 10. The timer restarts on an acknowledgement that advances,
        //     and the retry count is cleared by it
        //============================================================
        ack_mode = 2;
        app_push(8, 0);
        app_push(8, 0);
        while (echo_hi != sent_n) wait_frame(fcount + 1, "timer: data");
        repeat (230) @(posedge clock);
        r0 = n_resend;
        acked = sent_n - 8;              // the first of the two
        send_ack();
        repeat (200) @(posedge clock);   // 430 cycles after the data, 200 after the ack
        check(n_resend == r0, "timer: no retransmission 200 cycles after an acknowledgement");
        while (n_resend == r0 && conn) wait_frame(fcount + 1, "timer: retransmit");
        check(lf.seq == our_isn + 32'd1 + 32'(sent_n - 8) && lpl_n == 8, "timer: the second push is sent again");
        // Three retransmissions, an acknowledgement of four bytes,
        // three more: six in all and no give-up at four
        while (n_resend < r0 + 3 && conn) wait_frame(fcount + 1, "timer: retries");
        acked = sent_n - 4;
        send_ack();
        while (n_resend < r0 + 6 && conn) wait_frame(fcount + 1, "timer: retries");
        check(conn && lpl_n == 4, "timer: still connected after six retransmissions in two runs");
        ack_mode = 0;
        settle("timer");

        // A reset while a segment is being staged, and a connection
        // right behind it
        app_push(600, 0);
        repeat (12) @(posedge clock);
        send_rst();
        // and at every point of the staging of one
        for (int d = 0; d < 100; d = d + 6) begin
            open(32'h50505050 + 32'(d), 16'd1460, "after a reset");
            app_push(600, 0);
            repeat (d) @(posedge clock);
            send_rst();
        end
        open(32'h51515151, 16'd1460, "after a reset");
        app_push(100, 0);
        settle("after a reset");
        send_rst();
        direct = 1'b0;

        // A reset while a request waits on a builder that is full:
        // the output held, segments echoed and acknowledged until no
        // frame can be staged, then the reset. The request is
        // withdrawn and the socket must answer the next SYN
        open(32'h52525252, 16'd1460, "withdrawn");
        ready_mode = 2;
        for (int i = 0; i < 8; i++) begin
            d8 = rnd_bytes(8);
            for (int j = 0; j < 8; j++) stream[sent_n + j] = d8[j];
            sent_n = sent_n + 8;
            h = cli_hdr(F_PSH|F_ACK, cli_nxt, cli_ack(), 16'h0);
            send_seg(build_tcp(h, d8));
            cli_nxt = cli_nxt + 32'd8;
            repeat (40) @(posedge clock);
        end
        send_rst();
        ready_mode = 0;
        open(32'h53535353, 16'd1460, "after a withdrawn request");
        send_data(rnd_bytes(50), 0);
        settle("after a withdrawn request");
        close("after a withdrawn request");

        //============================================================
        // 11. A FIN behind one to twenty-four bytes, header of 20
        //     and of 24 bytes
        //============================================================
        for (int o = 0; o < 2; o++) begin
            for (int nb = 1; nb <= 24; nb++) begin
                open(32'h60000000 + 32'(nb) * 32'h10001, 16'd1460, "fin+data");
                send_data(rnd_bytes(nb), nb % 3, F_FIN|F_PSH|F_ACK, o == 0 ? 16'h0 : 16'd900);
                settle("fin+data");
                finish("fin+data");
            end
        end

        $display("axi_stream_tcp_socket_64b_tb: %0d checks, %0d frames", checks, fcount);
        if (errors == 0) $display("axi_stream_tcp_socket_64b_tb: ALL TESTS PASSED");
        else             $display("axi_stream_tcp_socket_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // A run that has gone wrong is not worth its time
    always @(posedge clock) begin
        if (errors > 200) begin
            $display("axi_stream_tcp_socket_64b_tb: run abandoned");
            $display("axi_stream_tcp_socket_64b_tb: %0d ERROR(S)", errors);
            $finish;
        end
    end

    initial begin
        #400_000_000;
        errors = errors + 1;
        $error("watchdog: %0d checks, fcount %0d, conn %0b", checks, fcount, conn);
        $display("axi_stream_tcp_socket_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

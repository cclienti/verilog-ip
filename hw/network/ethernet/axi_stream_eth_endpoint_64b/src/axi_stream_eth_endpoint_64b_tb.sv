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
// Title         : AXI Stream Ethernet Endpoint Testbench, 64-bit stream
//-----------------------------------------------------------------------------
// Description :
// Testbench of axi_stream_eth_endpoint_64b, the whole 64-bit chain,
// against a byte model that plays the MAC on both streams. Frames go
// in as a receiver delivers them -- destination MAC to FCS, eight
// bytes a beat without a gap, padded to the minimum frame -- in bursts
// of one to four, the next burst once the replies are back.
//
// ARP requests for the local IP and ICMP echo requests to it must each
// come back as one frame, byte for byte, padding and FCS included:
// the model builds the reply and its CRC-32 bit by bit. Echo requests
// cover every message length from 8 to 72 bytes, so every alignment of
// the reply, the padded ones included. Every valid ARP packet must
// pulse the learn port with the sender's addresses. Two frames in five
// must stay silent: a wrong FCS, tuser from the MAC, another unicast
// destination, an unknown EtherType, an ARP request for another IP, an
// echo to another IP, an IP header checksum off by one bit, an echo
// reply instead of a request, a frame a few bytes short of its IP
// total_length.
//
// Replies are matched per protocol, not across them. s_axi_tready must
// never fall. With m_axi_tready held, which is what a transmitter
// does, a reply must leave without a gap.

`timescale 1 ns / 100 ps

module axi_stream_eth_endpoint_64b_tb;

    localparam logic [47:0] LOCAL_MAC = 48'h02_12_34_56_78_9A;
    localparam logic [31:0] LOCAL_IP  = 32'hC0_A8_01_2A;

    localparam int NB_FRAMES = 700;
    localparam int MAX_BYTES = 256; // per frame, FCS included

    integer errors = 0;

    //----------------------------------------------------------------
    // Clock and reset generation
    //----------------------------------------------------------------
    logic clock;
    logic sreset;

    initial begin
        clock       = 0;
        sreset      = 1;
        #40 sreset  = 0;
    end

    always
        #10 clock = !clock;

    // Bit-serial CRC-32 reference, one byte, LSB first
    function automatic logic [31:0] crc_byte(input logic [31:0] crc, input logic [7:0] b);
        logic [31:0] c;
        c = crc;
        for (int i = 0; i < 8; i++) begin
            c = (c[0] ^ b[i]) ? (c >> 1) ^ 32'hEDB88320 : c >> 1;
        end
        return c;
    endfunction

    // Internet checksum of nbytes bytes of a buffer from start, byte i
    // on bit slice [8*i +: 8]
    function automatic logic [15:0] inet_csum(input logic [8*MAX_BYTES-1:0] buffer,
                                              input integer start, input integer nbytes);
        logic [31:0] sum;
        sum = 0;
        for (int i = 0; i < nbytes; i += 2) begin
            sum = sum + {16'h0, buffer[8*(start + i) +: 8],
                         (i + 1 < nbytes) ? buffer[8*(start + i + 1) +: 8] : 8'h00};
        end
        sum = (sum & 32'hFFFF) + (sum >> 16);
        sum = (sum & 32'hFFFF) + (sum >> 16);
        return ~sum[15:0];
    endfunction

    //----------------------------------------------------------------
    // DUT, a small ICMP buffer so that 72 bytes is its exact fit
    //----------------------------------------------------------------
    logic [63:0] s_tdata;
    logic [7:0]  s_tkeep;
    logic        s_tuser;
    logic        s_tvalid;
    logic        s_tlast;
    logic        s_tready;
    logic [63:0] m_tdata;
    logic [7:0]  m_tkeep;
    logic        m_tuser;
    logic        m_tvalid;
    logic        m_tlast;
    logic        m_tready;
    logic        learn_valid;
    logic [47:0] learn_mac;
    logic [31:0] learn_ip;
    logic        ready_always;

    axi_stream_eth_endpoint_64b
    #(
        .LOG2_FIFO_DEPTH (7),
        .LOG2_ICMP_DEPTH (4)
    )
    axi_stream_eth_endpoint_64b_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .local_mac    (LOCAL_MAC),
        .local_ip     (LOCAL_IP),
        .s_axi_tdata  (s_tdata),
        .s_axi_tkeep  (s_tkeep),
        .s_axi_tuser  (s_tuser),
        .s_axi_tvalid (s_tvalid),
        .s_axi_tlast  (s_tlast),
        .s_axi_tready (s_tready),
        .m_axi_tdata  (m_tdata),
        .m_axi_tkeep  (m_tkeep),
        .m_axi_tuser  (m_tuser),
        .m_axi_tvalid (m_tvalid),
        .m_axi_tlast  (m_tlast),
        .m_axi_tready (m_tready),
        // No transport: the layer-4 ports are not in use
        .m_l4_tdata   (),
        .m_l4_tkeep   (),
        .m_l4_tuser   (),
        .m_l4_tvalid  (),
        .m_l4_tlast   (),
        .m_l4_tready  (1'b1),
        .m_l4_src_ip  (),
        .m_l4_dst_ip  (),
        .m_l4_length  (),
        .m_l4_src_mac (),
        .s_l4_tdata   (64'h0),
        .s_l4_tkeep   (8'h00),
        .s_l4_tuser   (1'b0),
        .s_l4_tvalid  (1'b0),
        .s_l4_tlast   (1'b0),
        .s_l4_tready  (),
        .learn_valid  (learn_valid),
        .learn_mac    (learn_mac),
        .learn_ip     (learn_ip)
    );

    always_ff @(posedge clock) begin
        if (sreset) m_tready <= 1'b0;
        else        m_tready <= ready_always || $urandom_range(0, 3) != 0;
    end

    //----------------------------------------------------------------
    // Model: the replies expected, per protocol, and the learn pulses
    //----------------------------------------------------------------
    logic [7:0]  arp_exp [0:NB_FRAMES*MAX_BYTES-1];
    integer      arp_len [0:NB_FRAMES-1];
    integer      arp_expected = 0;
    integer      arp_checked = 0;

    logic [7:0]  icmp_exp [0:NB_FRAMES*MAX_BYTES-1];
    integer      icmp_len [0:NB_FRAMES-1];
    integer      icmp_expected = 0;
    integer      icmp_checked = 0;

    logic [79:0] learn_exp [0:NB_FRAMES-1]; // {mac, ip}
    integer      learn_expected = 0;
    integer      learn_checked = 0;

    integer      nb_silent = 0;

    //----------------------------------------------------------------
    // Driver: one frame as a MAC receiver delivers it
    //----------------------------------------------------------------
    // frame holds nbytes bytes without FCS; the task pads it to 60,
    // appends the FCS and sends the beats back to back. bad_fcs flips
    // one bit of the frame after the FCS is computed, mac_err raises
    // tuser on the last beat.
    task automatic send_frame(input logic [8*MAX_BYTES-1:0] frame, input integer nbytes,
                              input logic bad_fcs, input logic mac_err);
        logic [8*MAX_BYTES-1:0] f;
        logic [31:0]            c;
        integer                 n;
        integer                 nbeats;
        integer                 held;
        integer                 flip;
        logic [63:0]            data;
        logic [7:0]             keep;

        f = frame;
        n = nbytes;
        while (n < 60) begin
            f[8*n +: 8] = 8'h00;
            n = n + 1;
        end
        c = 32'hFFFFFFFF;
        for (int i = 0; i < n; i++) c = crc_byte(c, f[8*i +: 8]);
        c = ~c;
        for (int i = 0; i < 4; i++) begin
            f[8*n +: 8] = c[8*i +: 8];
            n = n + 1;
        end
        if (bad_fcs) begin
            flip = $urandom_range(0, 8*n - 1);
            f[flip] = !f[flip];
        end

        nbeats = (n + 7) / 8;
        for (int k = 0; k < nbeats; k++) begin
            held = (k == nbeats-1) ? n - 8*k : 8;
            data = {$urandom, $urandom};
            keep = '0;
            for (int l = 0; l < held; l++) begin
                data[8*l +: 8] = f[8*(8*k + l) +: 8];
                keep[l]        = 1'b1;
            end
            @(negedge clock);
            s_tvalid = 1'b1;
            s_tdata  = data;
            // tkeep is read on the last beat only
            s_tkeep  = (k == nbeats-1) ? keep : 8'($urandom);
            s_tlast  = k == nbeats-1;
            s_tuser  = mac_err && k == nbeats-1;
        end
        // Preamble and inter-frame gap: twenty bytes, three beats
        @(negedge clock);
        s_tvalid = 1'b0;
        s_tlast  = 1'b0;
        s_tuser  = 1'b0;
        repeat (2) @(negedge clock);
    endtask

    // An Ethernet header at the head of a frame buffer
    function automatic logic [8*MAX_BYTES-1:0] eth_header(input logic [47:0] dst,
                                                          input logic [47:0] src,
                                                          input logic [15:0] etype);
        logic [8*MAX_BYTES-1:0] f;
        f = '0;
        for (int i = 0; i < 6; i++) begin
            f[8*i +: 8]       = dst[8*(5-i) +: 8];
            f[8*(6 + i) +: 8] = src[8*(5-i) +: 8];
        end
        f[8*12 +: 8] = etype[15:8];
        f[8*13 +: 8] = etype[7:0];
        return f;
    endfunction

    // An ARP packet, a request or a reply, and the reply expected.
    // spoil: 0 none, 1 FCS, 2 tuser from the MAC, 3 another target IP,
    // 4 another unicast destination MAC.
    task automatic send_arp(input logic is_request, input integer spoil);
        logic [8*MAX_BYTES-1:0] f;
        logic [8*MAX_BYTES-1:0] r;
        logic [47:0]            sha;
        logic [31:0]            spa;
        logic [31:0]            tpa;
        logic [47:0]            dst;
        logic [31:0]            c;
        integer                 n;

        sha = {8'h02, 8'($urandom), $urandom};
        spa = $urandom;
        tpa = spoil == 3 ? LOCAL_IP ^ 32'h100 : LOCAL_IP;
        dst = is_request ? 48'hFFFF_FFFF_FFFF : LOCAL_MAC;
        if (spoil == 4) dst = LOCAL_MAC ^ 48'h1;

        f = eth_header(dst, sha, 16'h0806);
        f[8*14 +: 64] = {is_request ? 8'h01 : 8'h02, 8'h00, 8'h04, 8'h06, 8'h00, 8'h08, 8'h01, 8'h00};
        for (int i = 0; i < 6; i++) f[8*(22 + i) +: 8] = sha[8*(5-i) +: 8];
        for (int i = 0; i < 4; i++) f[8*(28 + i) +: 8] = spa[8*(3-i) +: 8];
        for (int i = 0; i < 6; i++) f[8*(32 + i) +: 8] = 8'h00;
        for (int i = 0; i < 4; i++) f[8*(38 + i) +: 8] = tpa[8*(3-i) +: 8];

        if (spoil == 0) begin
            learn_exp[learn_expected] = {sha, spa};
            learn_expected = learn_expected + 1;
        end
        if (spoil == 0 && is_request) begin
            r = eth_header(sha, LOCAL_MAC, 16'h0806);
            r[8*14 +: 64] = {8'h02, 8'h00, 8'h04, 8'h06, 8'h00, 8'h08, 8'h01, 8'h00};
            for (int i = 0; i < 6; i++) r[8*(22 + i) +: 8] = LOCAL_MAC[8*(5-i) +: 8];
            for (int i = 0; i < 4; i++) r[8*(28 + i) +: 8] = LOCAL_IP[8*(3-i) +: 8];
            for (int i = 0; i < 6; i++) r[8*(32 + i) +: 8] = sha[8*(5-i) +: 8];
            for (int i = 0; i < 4; i++) r[8*(38 + i) +: 8] = spa[8*(3-i) +: 8];
            // Padded to 60 by the zeros of the buffer, then the FCS
            c = 32'hFFFFFFFF;
            for (int i = 0; i < 60; i++) c = crc_byte(c, r[8*i +: 8]);
            c = ~c;
            r[8*60 +: 32] = c;
            for (int i = 0; i < 64; i++) arp_exp[arp_expected*MAX_BYTES + i] = r[8*i +: 8];
            arp_len[arp_expected] = 64;
            arp_expected = arp_expected + 1;
        end
        else if (spoil != 0 || !is_request) begin
            nb_silent = nb_silent + 1;
        end

        send_frame(f, 42, spoil == 1, spoil == 2);
    endtask

    // An ICMP echo request of len message bytes, and the reply
    // expected. spoil: 0 none, 1 FCS, 2 tuser from the MAC, 3 another
    // destination IP, 4 another unicast destination MAC, 5 IP header
    // checksum, 6 an echo reply, 7 an unknown EtherType, 8 a frame one
    // to seven bytes short of the IP total_length -- for a message
    // long enough to go unpadded, so that only the lanes of the last
    // beat tell.
    task automatic send_ping(input integer len, input integer spoil);
        logic [8*MAX_BYTES-1:0] f;
        logic [8*MAX_BYTES-1:0] r;
        logic [47:0]            req_mac;
        logic [31:0]            req_ip;
        logic [31:0]            dst_ip;
        logic [15:0]            cs;
        logic [31:0]            c;
        integer                 n;

        req_mac = {8'h02, 8'($urandom), $urandom};
        req_ip  = $urandom;
        dst_ip  = spoil == 3 ? LOCAL_IP ^ 32'h100 : LOCAL_IP;

        f = eth_header(spoil == 4 ? LOCAL_MAC ^ 48'h1 : LOCAL_MAC, req_mac,
                       spoil == 7 ? 16'h86DD : 16'h0800);
        f[8*14 +: 8] = 8'h45;
        f[8*16 +: 8] = 8'((20 + len) >> 8);
        f[8*17 +: 8] = 8'(20 + len);
        f[8*18 +: 8] = 8'($urandom);
        f[8*19 +: 8] = 8'($urandom);
        f[8*22 +: 8] = 8'd57;
        f[8*23 +: 8] = 8'h01;
        for (int i = 0; i < 4; i++) begin
            f[8*(26 + i) +: 8] = req_ip[8*(3-i) +: 8];
            f[8*(30 + i) +: 8] = dst_ip[8*(3-i) +: 8];
        end
        cs = inet_csum(f, 14, 20);
        if (spoil == 5) cs = cs ^ (16'h1 << $urandom_range(0, 15));
        f[8*24 +: 8] = cs[15:8];
        f[8*25 +: 8] = cs[7:0];
        for (int i = 4; i < len; i++) f[8*(34 + i) +: 8] = 8'($urandom);
        f[8*34 +: 8] = spoil == 6 ? 8'h00 : 8'h08;
        cs = inet_csum(f, 34, len);
        f[8*36 +: 8] = cs[15:8];
        f[8*37 +: 8] = cs[7:0];

        if (spoil == 0) begin
            r = eth_header(req_mac, LOCAL_MAC, 16'h0800);
            r[8*14 +: 8] = 8'h45;
            r[8*16 +: 8] = 8'((20 + len) >> 8);
            r[8*17 +: 8] = 8'(20 + len);
            r[8*20 +: 8] = 8'h40;
            r[8*22 +: 8] = 8'd64;
            r[8*23 +: 8] = 8'h01;
            for (int i = 0; i < 4; i++) begin
                r[8*(26 + i) +: 8] = LOCAL_IP[8*(3-i) +: 8];
                r[8*(30 + i) +: 8] = req_ip[8*(3-i) +: 8];
            end
            cs = inet_csum(r, 14, 20);
            r[8*24 +: 8] = cs[15:8];
            r[8*25 +: 8] = cs[7:0];
            for (int i = 4; i < len; i++) r[8*(34 + i) +: 8] = f[8*(34 + i) +: 8];
            cs = inet_csum(r, 34, len);
            r[8*36 +: 8] = cs[15:8];
            r[8*37 +: 8] = cs[7:0];
            n = 34 + len < 60 ? 60 : 34 + len;
            c = 32'hFFFFFFFF;
            for (int i = 0; i < n; i++) c = crc_byte(c, r[8*i +: 8]);
            c = ~c;
            r[8*n +: 32] = c;
            for (int i = 0; i < n + 4; i++) icmp_exp[icmp_expected*MAX_BYTES + i] = r[8*i +: 8];
            icmp_len[icmp_expected] = n + 4;
            icmp_expected = icmp_expected + 1;
        end
        else begin
            nb_silent = nb_silent + 1;
        end

        send_frame(f, 34 + len - (spoil == 8 ? $urandom_range(1, 7) : 0), spoil == 1, spoil == 2);
    endtask

    //----------------------------------------------------------------
    // Monitor
    //----------------------------------------------------------------
    logic [7:0] got_byte [0:MAX_BYTES+15];
    integer     got_len = 0;
    logic       in_reply = 1'b0;
    logic       keep_ok;
    logic       is_arp;
    integer     idx;
    integer     len;

    always @(posedge clock) begin
        if (sreset === 1'b0) begin
            if (s_tready !== 1'b1) begin
                errors = errors + 1;
                $error("s_axi_tready fell: a MAC cannot pause the wire");
            end
            // A transmitter holds tready and needs the frame whole
            if (ready_always && in_reply && m_tready === 1'b1 && m_tvalid !== 1'b1) begin
                errors = errors + 1;
                $error("a gap inside a reply with m_axi_tready held");
            end
        end

        if (sreset === 1'b0 && m_tvalid === 1'b1 && m_tready === 1'b1) begin
            in_reply = m_tlast !== 1'b1;
            // A run of lanes from lane 0, all of them before the end
            keep_ok = m_tkeep[0];
            for (int l = 1; l < 8; l++) begin
                if (m_tkeep[l] && !m_tkeep[l-1]) keep_ok = 1'b0;
            end
            if (!m_tlast && m_tkeep !== 8'hFF) keep_ok = 1'b0;
            if (!keep_ok) begin
                errors = errors + 1;
                $error("reply beat: tkeep %02x, last %b", m_tkeep, m_tlast);
            end
            if (m_tuser !== 1'b0) begin
                errors = errors + 1;
                $error("reply beat: tuser raised");
            end
            for (int l = 0; l < 8; l++) begin
                if (m_tkeep[l] && got_len < MAX_BYTES + 16) begin
                    got_byte[got_len] = m_tdata[8*l +: 8];
                    got_len = got_len + 1;
                end
            end

            if (m_tlast === 1'b1) begin
                // Matched by EtherType against its own protocol's list
                is_arp = got_len > 13 && got_byte[12] == 8'h08 && got_byte[13] == 8'h06;
                idx    = is_arp ? arp_checked : icmp_checked;
                if (idx >= (is_arp ? arp_expected : icmp_expected)) begin
                    errors = errors + 1;
                    $error("%s reply %0d to no request", is_arp ? "ARP" : "ICMP", idx);
                end
                else begin
                    len = is_arp ? arp_len[idx] : icmp_len[idx];
                    if (got_len != len) begin
                        errors = errors + 1;
                        $error("%s reply %0d: %0d bytes, expected %0d",
                               is_arp ? "ARP" : "ICMP", idx, got_len, len);
                    end
                    else begin
                        for (int i = 0; i < got_len; i++) begin
                            if (got_byte[i] !== (is_arp ? arp_exp[idx*MAX_BYTES + i]
                                                        : icmp_exp[idx*MAX_BYTES + i])) begin
                                errors = errors + 1;
                                $error("%s reply %0d byte %0d of %0d: %02x, expected %02x",
                                       is_arp ? "ARP" : "ICMP", idx, i, got_len, got_byte[i],
                                       is_arp ? arp_exp[idx*MAX_BYTES + i]
                                              : icmp_exp[idx*MAX_BYTES + i]);
                            end
                        end
                    end
                end
                if (is_arp) arp_checked = arp_checked + 1;
                else        icmp_checked = icmp_checked + 1;
                got_len = 0;
            end
        end

        if (sreset === 1'b0 && learn_valid === 1'b1) begin
            if (learn_checked >= learn_expected) begin
                errors = errors + 1;
                $error("learn pulse %0d for no packet", learn_checked);
            end
            else if ({learn_mac, learn_ip} !== learn_exp[learn_checked]) begin
                errors = errors + 1;
                $error("learn pulse %0d: %012x %08x, expected %020x",
                       learn_checked, learn_mac, learn_ip, learn_exp[learn_checked]);
            end
            learn_checked = learn_checked + 1;
        end
    end

    //----------------------------------------------------------------
    // Sequence
    //----------------------------------------------------------------
    initial begin : sequence_blk
        integer burst;
        integer sent;
        integer wait_cycles;

        s_tvalid = 1'b0; s_tdata = '0; s_tkeep = '0; s_tlast = 1'b0; s_tuser = 1'b0;
        ready_always = 1'b0;
        wait (sreset === 1'b0);
        repeat (2) @(posedge clock);

        sent = 0;
        while (sent < NB_FRAMES) begin
            // The second half as a transmitter takes it: tready held
            ready_always = sent >= NB_FRAMES / 2;

            burst = sent < 65 ? 1 : $urandom_range(1, 4);
            for (int b = 0; b < burst; b++) begin
                if (sent < 65) begin
                    // Every message length up to the buffer's exact fit
                    send_ping(8 + sent, 0);
                end
                else begin
                    case ($urandom_range(0, 9))
                        0, 1, 2: send_arp(1'b1, 0);
                        3:       send_arp(1'b0, 0);
                        4:       send_arp(1'b1, $urandom_range(1, 4));
                        5, 6, 7: send_ping($urandom_range(8, 72), 0);
                        8:       send_ping($urandom_range(8, 72), $urandom_range(1, 7));
                        default: send_ping($urandom_range(40, 72), 8);
                    endcase
                end
                sent = sent + 1;
            end

            // The replies of the burst, before the next one
            wait_cycles = 0;
            while ((arp_checked != arp_expected || icmp_checked != icmp_expected)
                   && wait_cycles < 2000) begin
                @(posedge clock);
                wait_cycles = wait_cycles + 1;
            end
            repeat ($urandom_range(0, 20)) @(posedge clock);
        end

        repeat (200) @(posedge clock);
        if (arp_checked != arp_expected || icmp_checked != icmp_expected
            || learn_checked != learn_expected) begin
            errors = errors + 1;
            $error("%0d of %0d ARP replies, %0d of %0d ICMP replies, %0d of %0d learn pulses",
                   arp_checked, arp_expected, icmp_checked, icmp_expected,
                   learn_checked, learn_expected);
        end
        if (arp_expected < 100 || icmp_expected < 200 || nb_silent < 100) begin
            errors = errors + 1;
            $error("thin coverage: %0d ARP, %0d ICMP, %0d silent",
                   arp_expected, icmp_expected, nb_silent);
        end

        if (errors == 0)
          $display("axi_stream_eth_endpoint_64b_tb: ALL TESTS PASSED");
        else
          $display("axi_stream_eth_endpoint_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // Watchdog
    initial begin
        #100000000;
        errors = errors + 1;
        $error("watchdog: test sequence did not finish");
        $display("axi_stream_eth_endpoint_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

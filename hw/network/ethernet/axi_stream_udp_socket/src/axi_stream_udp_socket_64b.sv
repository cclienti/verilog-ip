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
// Title         : AXI Stream UDP Socket, 64-bit stream
//-----------------------------------------------------------------------------
// File          : axi_stream_udp_socket_64b.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: axi_stream_udp_socket on 64-bit streams, for 10G
// Ethernet: one UDP listener on listen_port, eight bytes a beat on all
// four streams. Byte n of a frame is in beat n / 8, lane n % 8, lane 0
// in the low bits; tkeep is read on the last beat only, where the lanes
// held start from lane 0, and every other beat is full.
//
// The rules are those of axi_stream_udp_socket: see its README. A
// datagram is delivered to the application when it is addressed to
// local_ip and listen_port, its length field and its real length both
// equal s_length, no beat carries tuser, and its checksum verifies or
// its checksum field is zero. Anything else is dropped without an
// answer, and so is a datagram the receive buffer has no room or no
// frame slot for. A datagram without payload delivers nothing. What
// the application presents on s_app is sent to s_app_dst_*, read with
// its first beat, with a checksum.
//
// Receive. The UDP header is the first beat, so the payload needs no
// realignment. s_axi_tready is constant one: the receive buffer runs
// in DROP_ON_FULL mode and drops by itself, whole, a datagram it
// cannot hold, so nothing here checks the room beforehand. The
// checksum runs through a register per adder, and the payload follows
// it through as many registers to meet the verdict on its last beat,
// where tuser dooms it in the buffer. The side-bands are read on the
// first beat and on the last.
//
// Transmit. The payload waits in a buffer in backpressure mode while
// its checksum is summed, a register per adder again; the checksum
// follows the commit by a few cycles and waits in a FIFO of its own,
// a word per datagram, and a frame starts once both are there. The 42
// header bytes fill five beats and two lanes, so the payload leaves
// two lanes up, through an axi_stream_head_pad that leaves the two
// lanes of the UDP checksum free in its first beat:
//
//   beats 0..4: header bytes 0..39
//   beat 5:     header bytes 40..41, payload bytes 0..5
//   beat 5 + j: payload bytes 8j - 2 .. 8j + 5
//
// local_mac, local_ip and listen_port must hold still while a datagram
// is queued for transmission. A buffer of more than 2**12 beats does
// not fit the 16-bit length fields.

`timescale 1 ns / 100 ps

module axi_stream_udp_socket_64b #(
    parameter int LOG2_RX_DEPTH  = 8, // receive buffer size in beats, log2
    parameter int LOG2_RX_FRAMES = 6, // receive buffer capacity in datagrams, log2
    parameter int LOG2_TX_DEPTH  = 8, // transmit buffer size in beats, log2, 12 at most
    parameter int LOG2_TX_FRAMES = 6  // transmit buffer capacity in datagrams, log2
)(
    input logic         clock,
    input logic         sreset,

    input logic [47:0]  local_mac,
    input logic [31:0]  local_ip,
    input logic [15:0]  listen_port,

    // AXI Stream slave: UDP datagrams from the IPv4 demux
    input logic [63:0]  s_axi_tdata,
    input logic [7:0]   s_axi_tkeep,
    input logic         s_axi_tuser,
    input logic         s_axi_tvalid,
    input logic         s_axi_tlast,
    output logic        s_axi_tready,  // constant one
    input logic [31:0]  s_src_ip,
    input logic [31:0]  s_dst_ip,
    input logic [15:0]  s_length,
    input logic [47:0]  s_src_mac,

    // AXI Stream master: complete Ethernet frames
    output logic [63:0] m_axi_tdata,
    output logic [7:0]  m_axi_tkeep,
    output logic        m_axi_tuser,   // constant zero
    output logic        m_axi_tvalid,
    output logic        m_axi_tlast,
    input logic         m_axi_tready,

    // AXI Stream master to the application: one received datagram per frame
    output logic [63:0] m_app_tdata,
    output logic [7:0]  m_app_tkeep,
    output logic        m_app_tvalid,
    output logic        m_app_tlast,
    input logic         m_app_tready,
    output logic [47:0] m_app_peer_mac,
    output logic [31:0] m_app_peer_ip,
    output logic [15:0] m_app_peer_port,

    // AXI Stream slave from the application: one datagram to send per frame
    input logic [63:0]  s_app_tdata,
    input logic [7:0]   s_app_tkeep,
    input logic         s_app_tvalid,
    input logic         s_app_tlast,
    output logic        s_app_tready,
    input logic [47:0]  s_app_dst_mac,
    input logic [31:0]  s_app_dst_ip,
    input logic [15:0]  s_app_dst_port
);

    localparam int          UDP_HDR_LEN  = 8;
    localparam logic [7:0]  IP_PROTO_UDP = 8'd17;

    // One encoding of the fixed IP header halfwords: the checksum sum
    // and the header image below must never diverge
    localparam logic [15:0] IP_VER_LEN  = 16'h4500;               // version 4, IHL 5, TOS 0
    localparam logic [15:0] IP_FLAGS    = 16'h4000;               // DF set, offset 0
    localparam logic [15:0] IP_TTL_PROT = {8'd64, IP_PROTO_UDP};  // TTL 64, protocol UDP

    // The bytes of a 64-bit word, the first in lane 0
    function automatic logic [63:0] to_lanes(input logic [63:0] word);
        for (int l = 0; l < 8; l++)
            to_lanes[8*l +: 8] = word[63 - 8*l -: 8];
    endfunction

    // The sum of halfwords 2h and 2h+1 of a beat, lanes not held left out
    function automatic logic [16:0] pair_sum(input logic [63:0] data, input logic [7:0] keep,
                                             input int h);
        logic [15:0] a;
        logic [15:0] b;
        a = {keep[4*h]   ? data[32*h    +: 8] : 8'h00, keep[4*h+1] ? data[32*h+8  +: 8] : 8'h00};
        b = {keep[4*h+2] ? data[32*h+16 +: 8] : 8'h00, keep[4*h+3] ? data[32*h+24 +: 8] : 8'h00};
        return 17'(a) + 17'(b);
    endfunction

    //================================================================
    // Receive
    //================================================================
    localparam int RX_STAGES = 5;  // registers from the input to the receive buffer

    logic [12:0] rx_beat;       // beat index within the datagram
    logic        rx_first;      // the beat on the input is the UDP header
    logic [15:0] rx_dst_port;   // header fields, live on the first beat
    logic [15:0] rx_len_field;
    logic        rx_first_drop; // not for this socket, or a length field that lies
    logic [15:0] rx_len_m1;     // s_length - 1
    logic [7:0]  rx_len_keep;   // the lanes of the last beat s_length calls for
    logic        rx_len_ok;     // the datagram ends where s_length says, to the lane
    logic        rx_kill;       // the beat on the input dooms its datagram
    logic        rx_drop_q;     // the datagram under way was doomed by its first beat
    logic        rx_czero_q;    // its checksum field is zero: RFC 768, no checksum
    logic [15:0] rx_src_port_q; // its source port

    assign s_axi_tready = 1'b1;

    assign rx_first     = rx_beat == '0;
    assign rx_dst_port  = {s_axi_tdata[23:16], s_axi_tdata[31:24]};
    assign rx_len_field = {s_axi_tdata[39:32], s_axi_tdata[47:40]};

    assign rx_first_drop = rx_dst_port != listen_port
                        || s_dst_ip != local_ip
                        || rx_len_field != s_length;

    assign rx_len_m1 = s_length - 16'd1;

    always_comb begin
        for (int l = 0; l < 8; l++)
            rx_len_keep[l] = l <= 32'(rx_len_m1[2:0]);
    end

    assign rx_len_ok = rx_beat == rx_len_m1[15:3] && s_axi_tkeep == rx_len_keep;

    // Never read on a first beat: the header is not written. The
    // buffer remembers by itself a tuser on a beat it was offered
    assign rx_kill = rx_drop_q || s_axi_tuser || (s_axi_tlast && !rx_len_ok);

    always_ff @(posedge clock) begin
        if (sreset) begin
            rx_beat   <= '0;
            rx_drop_q <= 1'b0;
        end
        else if (s_axi_tvalid) begin
            rx_beat <= rx_beat + 13'd1;
            if (rx_first) begin
                rx_drop_q <= rx_first_drop || s_axi_tuser;
            end
            if (s_axi_tlast) begin
                rx_beat <= '0;
            end
        end
    end

    always_ff @(posedge clock) begin
        if (s_axi_tvalid && rx_first) begin
            rx_czero_q    <= s_axi_tdata[63:48] == 16'h0000;
            rx_src_port_q <= {s_axi_tdata[7:0], s_axi_tdata[15:8]};
        end
    end

    //-------------------------------------------
    // Checksum, a register per adder. It never
    // stalls: a beat accepted at one edge has its
    // sum folded four edges later
    //-------------------------------------------
    logic [7:0]  rx_keep_eff;   // lanes of the beat that count
    logic        rx_cv1;        // a beat is in the pair sums
    logic        rx_cf1;        // and it is a first beat
    logic [16:0] rx_p01_q;      // halfwords 0 and 1 of the beat, summed
    logic [16:0] rx_p23_q;      // halfwords 2 and 3
    logic [16:0] rx_psa_q;      // pseudo-header: source IP halfwords
    logic [16:0] rx_psb_q;      // destination IP halfwords
    logic [16:0] rx_psc_q;      // protocol and length
    logic        rx_cv2;
    logic        rx_cf2;
    logic [17:0] rx_bs_q;       // the four halfwords of a beat
    logic [18:0] rx_ps_q;       // the pseudo-header
    logic [31:0] rx_acc_q;      // sum of the datagram so far
    logic [16:0] rx_f1_q;       // folded once

    assign rx_keep_eff = s_axi_tlast ? s_axi_tkeep : 8'hFF;

    always_ff @(posedge clock) begin
        if (sreset) begin
            rx_cv1 <= 1'b0;
            rx_cv2 <= 1'b0;
        end
        else begin
            rx_cv1 <= s_axi_tvalid;
            rx_cv2 <= rx_cv1;
        end
    end

    always_ff @(posedge clock) begin
        // Stage 1. The side-bands are read with the first beat
        rx_cf1   <= rx_first;
        rx_p01_q <= pair_sum(s_axi_tdata, rx_keep_eff, 0);
        rx_p23_q <= pair_sum(s_axi_tdata, rx_keep_eff, 1);
        rx_psa_q <= 17'(s_src_ip[31:16]) + 17'(s_src_ip[15:0]);
        rx_psb_q <= 17'(s_dst_ip[31:16]) + 17'(s_dst_ip[15:0]);
        rx_psc_q <= 17'(s_length) + 17'(IP_PROTO_UDP);
        // Stage 2
        rx_cf2   <= rx_cf1;
        rx_bs_q  <= 18'(rx_p01_q) + 18'(rx_p23_q);
        rx_ps_q  <= 19'(rx_psa_q) + 19'(rx_psb_q) + 19'(rx_psc_q);
        // Stage 3: a first beat restarts the sum from its pseudo-header
        if (rx_cv2) begin
            rx_acc_q <= (rx_cf2 ? 32'(rx_ps_q) : rx_acc_q) + 32'(rx_bs_q);
        end
        // Stage 4: the fold, of use one edge after the last beat went
        // into the sum. A datagram verifies when this is 0xFFFF and
        // nothing else: the end-around carry could only make 0xFFFF out
        // of 0x1FFFE, two halves of all ones, and the 64 KiB a datagram
        // holds at most do not sum past 31 bits.
        rx_f1_q <= 17'(rx_acc_q[15:0]) + 17'(rx_acc_q[31:16]);
    end

    //-------------------------------------------
    // The payload, as many registers behind
    //-------------------------------------------
    logic [RX_STAGES:1] rx_v;                 // a payload beat is in the stage
    logic [63:0]        rx_d  [1:RX_STAGES];
    logic [7:0]         rx_k  [1:RX_STAGES];
    logic [RX_STAGES:1] rx_l;                 // it is the last
    logic [RX_STAGES:1] rx_x;                 // it dooms the datagram
    logic [RX_STAGES:1] rx_z;                 // no checksum to verify
    logic [95:0]        rx_i  [1:RX_STAGES];  // the sender

    always_ff @(posedge clock) begin
        if (sreset) begin
            rx_v <= '0;
        end
        else begin
            rx_v <= {rx_v[RX_STAGES-1:1], s_axi_tvalid && !rx_first};
        end
    end

    always_ff @(posedge clock) begin
        rx_d[1] <= s_axi_tdata;
        rx_k[1] <= s_axi_tkeep;
        rx_l[1] <= s_axi_tlast;
        rx_x[1] <= rx_kill;
        rx_z[1] <= rx_czero_q;
        // The side-bands hold to the last beat, the only one read here
        rx_i[1] <= {s_src_mac, s_src_ip, rx_src_port_q};
        for (int s = 2; s <= RX_STAGES; s++) begin
            rx_d[s] <= rx_d[s-1];
            rx_k[s] <= rx_k[s-1];
            rx_l[s] <= rx_l[s-1];
            rx_z[s] <= rx_z[s-1];
            rx_i[s] <= rx_i[s-1];
        end
        for (int s = 2; s < RX_STAGES; s++) begin
            rx_x[s] <= rx_x[s-1];
        end
        // The verdict meets the last beat as it enters the last stage
        rx_x[RX_STAGES] <= rx_x[RX_STAGES-1]
                        || (rx_l[RX_STAGES-1] && !rx_z[RX_STAGES-1] && rx_f1_q != 17'h0FFFF);
    end

    //-------------------------------------------
    // Receive buffer: commit or roll back, the
    // sender riding as INFO
    //-------------------------------------------
    logic [95:0] rxf_m_info;

    axi_stream_packet_fifo #(
        .DATA_WIDTH   (64),
        .KEEP_WIDTH   (8),
        .LOG2_DEPTH   (LOG2_RX_DEPTH),
        .LOG2_FRAMES  (LOG2_RX_FRAMES),
        .INFO_WIDTH   (96),
        .DROP_ON_FULL (1)
    ) rxfifo (
        .clock        (clock),
        .sreset       (sreset),
        .s_axi_tdata  (rx_d[RX_STAGES]),
        .s_axi_tkeep  (rx_k[RX_STAGES]),
        .s_axi_tuser  (rx_x[RX_STAGES]),
        .s_axi_tvalid (rx_v[RX_STAGES]),
        .s_axi_tlast  (rx_l[RX_STAGES]),
        .s_axi_tready (),
        .s_info       (rx_i[RX_STAGES]),
        .m_axi_tdata  (m_app_tdata),
        .m_axi_tkeep  (m_app_tkeep),
        .m_axi_tvalid (m_app_tvalid),
        .m_axi_tlast  (m_app_tlast),
        .m_axi_tready (m_app_tready),
        .m_info       (rxf_m_info),
        .m_length     (),
        .level        (),
        .frames       ()
    );

    assign {m_app_peer_mac, m_app_peer_ip, m_app_peer_port} = rxf_m_info;

    //================================================================
    // Transmit buffer, the destination riding as INFO
    //================================================================
    localparam int TX_LEN_W = LOG2_TX_DEPTH + 4;

    logic                tx_beat;        // an s_app beat is accepted this cycle
    logic                tx_first_q;     // the next one starts a datagram
    logic [47:0]         tx_dst_mac_q;   // destination, latched on the first beat
    logic [31:0]         tx_dst_ip_q;
    logic [15:0]         tx_dst_port_q;
    logic [95:0]         txf_s_info;     // live on the first beat, the latch after
    logic [63:0]         txf_m_tdata;
    logic [7:0]          txf_m_tkeep;
    logic                txf_m_tvalid;
    logic                txf_m_tlast;
    logic                txf_m_tready;
    logic [95:0]         txf_m_info;     // stable for the frame
    logic [TX_LEN_W-1:0] txf_m_length;   // its payload in bytes

    assign tx_beat = s_app_tvalid && s_app_tready;

    // A one-beat datagram is first and last at once: INFO takes the
    // live value on that beat, the latch otherwise
    assign txf_s_info = tx_first_q ? {s_app_dst_mac, s_app_dst_ip, s_app_dst_port}
                                   : {tx_dst_mac_q, tx_dst_ip_q, tx_dst_port_q};

    always_ff @(posedge clock) begin
        if (sreset) begin
            tx_first_q <= 1'b1;
        end
        else if (tx_beat) begin
            tx_first_q <= s_app_tlast;
        end
    end

    always_ff @(posedge clock) begin
        if (tx_beat && tx_first_q) begin
            tx_dst_mac_q  <= s_app_dst_mac;
            tx_dst_ip_q   <= s_app_dst_ip;
            tx_dst_port_q <= s_app_dst_port;
        end
    end

    axi_stream_packet_fifo #(
        .DATA_WIDTH   (64),
        .KEEP_WIDTH   (8),
        .LOG2_DEPTH   (LOG2_TX_DEPTH),
        .LOG2_FRAMES  (LOG2_TX_FRAMES),
        .INFO_WIDTH   (96),
        .DROP_ON_FULL (0)
    ) txfifo (
        .clock        (clock),
        .sreset       (sreset),
        .s_axi_tdata  (s_app_tdata),
        .s_axi_tkeep  (s_app_tkeep),
        .s_axi_tuser  (1'b0),
        .s_axi_tvalid (s_app_tvalid),
        .s_axi_tlast  (s_app_tlast),
        .s_axi_tready (s_app_tready),
        .s_info       (txf_s_info),
        .m_axi_tdata  (txf_m_tdata),
        .m_axi_tkeep  (txf_m_tkeep),
        .m_axi_tvalid (txf_m_tvalid),
        .m_axi_tlast  (txf_m_tlast),
        .m_axi_tready (txf_m_tready),
        .m_info       (txf_m_info),
        .m_length     (txf_m_length),
        .level        (),
        .frames       ()
    );

    //-------------------------------------------
    // Checksum of what is written, a register per
    // adder: the pseudo-header, the UDP header
    // without its checksum, and the payload. The
    // length is in both headers, so it counts
    // twice
    //-------------------------------------------
    logic [7:0]  tx_keep_eff;   // lanes of the beat that count
    logic [3:0]  tx_lanes;      // and how many they are
    logic [12:0] tx_beats_q;    // beats of the datagram before this one
    logic        tx_cv1;        // a beat is in the pair sums
    logic        tx_cf1;        // it is a first beat
    logic        tx_cl1;        // it is a last beat
    logic [16:0] tx_p01_q;
    logic [16:0] tx_p23_q;
    logic [15:0] tx_len1_q;     // UDP length of the datagram it ends
    logic        tx_cv2;
    logic        tx_cf2;
    logic        tx_cl2;
    logic [17:0] tx_bs_q;       // the four halfwords of a beat
    logic [17:0] tx_dst_q;      // destination IP halfwords and port
    logic [15:0] tx_len2_q;
    logic        tx_cl3;
    logic [31:0] tx_acc_q;      // sum of the payload so far
    logic [19:0] tx_hdr_q;      // everything that is not payload
    logic        tx_cl4;
    logic [31:0] tx_tot_q;      // the whole sum
    logic        tx_cl5;
    logic [16:0] tx_f1_q;       // folded once
    logic        tx_cl6;
    logic [15:0] tx_f2_q;       // and with its end-around carry
    logic [16:0] loc_ip_q;      // local IP halfwords summed
    logic [18:0] loc_sum_q;     // with the source port and the protocol
    logic [15:0] tx_csum;       // the checksum field of the datagram
    logic [15:0] txc_rdata;     // the checksum of the frame at the head of the buffer
    logic        txc_rempty;
    logic        txc_ren;

    assign tx_keep_eff = s_app_tlast ? s_app_tkeep : 8'hFF;

    always_comb begin
        tx_lanes = '0;
        for (int l = 0; l < 8; l++) begin
            tx_lanes = tx_lanes + 4'(tx_keep_eff[l]);
        end
    end

    always_ff @(posedge clock) begin
        if (sreset) begin
            tx_beats_q <= '0;
            tx_cv1     <= 1'b0;
            tx_cl1     <= 1'b0;
            tx_cv2     <= 1'b0;
            tx_cl2     <= 1'b0;
            tx_cl3     <= 1'b0;
            tx_cl4     <= 1'b0;
            tx_cl5     <= 1'b0;
            tx_cl6     <= 1'b0;
        end
        else begin
            if (tx_beat) begin
                tx_beats_q <= s_app_tlast ? '0 : tx_beats_q + 13'd1;
            end
            tx_cv1 <= tx_beat;
            tx_cl1 <= tx_beat && s_app_tlast;
            tx_cv2 <= tx_cv1;
            tx_cl2 <= tx_cl1;
            tx_cl3 <= tx_cl2;
            tx_cl4 <= tx_cl3;
            tx_cl5 <= tx_cl4;
            tx_cl6 <= tx_cl5;
        end
    end

    always_ff @(posedge clock) begin
        // What does not change with the datagram
        loc_ip_q  <= 17'(local_ip[31:16]) + 17'(local_ip[15:0]);
        loc_sum_q <= 19'(loc_ip_q) + 19'(listen_port) + 19'(IP_PROTO_UDP);

        // Stage 1
        tx_cf1    <= tx_first_q;
        tx_p01_q  <= pair_sum(s_app_tdata, tx_keep_eff, 0);
        tx_p23_q  <= pair_sum(s_app_tdata, tx_keep_eff, 1);
        tx_len1_q <= 16'(UDP_HDR_LEN) + {tx_beats_q, 3'b000} + 16'(tx_lanes);
        // Stage 2. The destination latches hold the datagram of the
        // beat in stage 1, a first beat included: the next datagram
        // loads them an edge later at the soonest
        tx_cf2    <= tx_cf1;
        tx_bs_q   <= 18'(tx_p01_q) + 18'(tx_p23_q);
        tx_dst_q  <= 18'(tx_dst_ip_q[31:16]) + 18'(tx_dst_ip_q[15:0]) + 18'(tx_dst_port_q);
        tx_len2_q <= tx_len1_q;
        // Stage 3
        if (tx_cv2) begin
            tx_acc_q <= (tx_cf2 ? 32'd0 : tx_acc_q) + 32'(tx_bs_q);
        end
        tx_hdr_q  <= 20'(tx_dst_q) + 20'(loc_sum_q) + {3'b000, tx_len2_q, 1'b0};
        // Stage 4, 5, 6: the whole sum, its fold, the end-around carry
        tx_tot_q  <= tx_acc_q + 32'(tx_hdr_q);
        tx_f1_q   <= 17'(tx_tot_q[15:0]) + 17'(tx_tot_q[31:16]);
        tx_f2_q   <= tx_f1_q[15:0] + 16'(tx_f1_q[16]);
    end

    // RFC 768: a checksum that comes out zero is sent as all ones,
    // zero on the wire meaning none
    assign tx_csum = tx_f2_q == 16'hFFFF ? 16'hFFFF : ~tx_f2_q;

    // A word per datagram, in the order of the commits. It never
    // fills: a word waits here no longer than its datagram waits in
    // the buffer, which holds 2**LOG2_TX_FRAMES of them
    sclkfifolut #(
        .LOG2_FIFO_DEPTH (LOG2_TX_FRAMES),
        .FIFO_WIDTH      (16),
        .OUTPUT_REG      (0)
    ) txcsum (
        .clk    (clock),
        .srst   (sreset),
        .level  (),
        .ren    (txc_ren),
        .rdata  (txc_rdata),
        .rempty (txc_rempty),
        .wen    (tx_cl6),
        .wdata  (tx_csum),
        .wfull  ()
    );

    //================================================================
    // Transmit walker
    //================================================================
    typedef enum logic [1:0] {TX_IDLE, TX_HEADER, TX_PAYLOAD} tx_state_t;

    tx_state_t   tx_state;
    logic [2:0]  tx_hcnt;        // header beat index, 0..4
    logic        tx_pfirst_q;    // the payload beat presented is the first
    logic [15:0] tx_csum_q;      // UDP checksum of the frame under way
    logic        m_accept;       // an output beat is accepted this cycle
    logic [47:0] txp_dst_mac;    // the frame at the head of the buffer
    logic [31:0] txp_dst_ip;
    logic [15:0] txp_dst_port;
    logic [15:0] txp_udp_len;
    logic [15:0] txp_ip_len;
    logic [17:0] ip_const_q;     // IP header halfwords that do not change
    logic [16:0] ip_a_q;         // destination IP halfwords
    logic [17:0] ip_b_q;         // total length and the constant part
    logic [18:0] ip_s_q;         // the nine halfwords
    logic [16:0] ip_f_q;         // folded once
    logic [15:0] ip_csum_q;      // IP header checksum
    logic [319:0] hdr_vec;       // header bytes 0..39
    logic [63:0] hdr_beats [5];  // by lane
    logic [63:0] pad_tdata;      // the payload, two lanes up
    logic [7:0]  pad_tkeep;
    logic        pad_tvalid;
    logic        pad_tlast;
    logic        pad_tready;

    assign {txp_dst_mac, txp_dst_ip, txp_dst_port} = txf_m_info;

    assign txp_udp_len = 16'(UDP_HDR_LEN) + 16'(txf_m_length);
    assign txp_ip_len  = 16'(UDP_HDR_LEN + 20) + 16'(txf_m_length);

    // The header checksum, a register per adder from the head of the
    // buffer. Its last register follows by four edges the first cycle
    // a frame shows there, and the checksum leaves in the fourth
    // header beat, four cycles at least after that one: the header
    // waits for nothing. The three constants sum to 0xC511, which
    // leaves ip_b_q its 18 bits whatever the addresses and the length.
    always_ff @(posedge clock) begin
        ip_const_q <= 18'(loc_ip_q) + 18'(16'(IP_VER_LEN + IP_FLAGS + IP_TTL_PROT));
        ip_a_q     <= 17'(txp_dst_ip[31:16]) + 17'(txp_dst_ip[15:0]);
        ip_b_q     <= 18'(txp_ip_len) + ip_const_q;
        ip_s_q     <= 19'(ip_a_q) + 19'(ip_b_q);
        ip_f_q     <= 17'(ip_s_q[15:0]) + 17'(ip_s_q[18:16]);
        ip_csum_q  <= ~(ip_f_q[15:0] + 16'(ip_f_q[16]));
    end

    assign hdr_vec = {txp_dst_mac, local_mac, 16'h0800,
                      IP_VER_LEN, txp_ip_len, 16'h0000, IP_FLAGS,
                      IP_TTL_PROT, ip_csum_q, local_ip, txp_dst_ip,
                      listen_port, txp_dst_port, txp_udp_len};

    for (genvar b = 0; b < 5; b++) begin : gen_hdr_beat
        assign hdr_beats[b] = to_lanes(hdr_vec[319 - 64*b -: 64]);
    end

    // Two lanes of zeros ahead of the payload, where the UDP checksum goes
    axi_stream_head_pad #(
        .DATA_WIDTH (64),
        .KEEP_WIDTH (8),
        .USER_WIDTH (1)
    ) txpad (
        .clock        (clock),
        .sreset       (sreset),
        .s_offset     (3'd2),
        .s_axi_tdata  (txf_m_tdata),
        .s_axi_tkeep  (txf_m_tkeep),
        .s_axi_tuser  (1'b0),
        .s_axi_tvalid (txf_m_tvalid),
        .s_axi_tlast  (txf_m_tlast),
        .s_axi_tready (txf_m_tready),
        .m_axi_tdata  (pad_tdata),
        .m_axi_tkeep  (pad_tkeep),
        .m_axi_tuser  (),
        .m_axi_tvalid (pad_tvalid),
        .m_axi_tlast  (pad_tlast),
        .m_axi_tready (pad_tready)
    );

    assign pad_tready = tx_state == TX_PAYLOAD && m_axi_tready;
    assign m_accept   = m_axi_tvalid && m_axi_tready;

    // A frame starts once its checksum has caught up with its commit
    assign txc_ren = tx_state == TX_IDLE && txf_m_tvalid && !txc_rempty;

    always_comb begin
        m_axi_tuser = 1'b0;
        case (tx_state)
            TX_HEADER: begin
                m_axi_tvalid = 1'b1;
                m_axi_tdata  = hdr_beats[tx_hcnt];
                m_axi_tkeep  = 8'hFF;
                m_axi_tlast  = 1'b0;
            end
            TX_PAYLOAD: begin
                m_axi_tvalid = pad_tvalid;
                m_axi_tdata  = pad_tdata;
                m_axi_tkeep  = pad_tkeep;
                m_axi_tlast  = pad_tlast;
                if (tx_pfirst_q) begin
                    m_axi_tdata[15:0] = {tx_csum_q[7:0], tx_csum_q[15:8]};
                end
            end
            default: begin
                m_axi_tvalid = 1'b0;
                m_axi_tdata  = '0;
                m_axi_tkeep  = 8'hFF;
                m_axi_tlast  = 1'b0;
            end
        endcase
    end

    always_ff @(posedge clock) begin
        if (sreset) begin
            tx_state <= TX_IDLE;
            tx_hcnt  <= '0;
        end
        else begin
            case (tx_state)
                TX_IDLE: begin
                    tx_hcnt <= '0;
                    if (txc_ren) begin
                        tx_state <= TX_HEADER;
                    end
                end
                TX_HEADER: begin
                    if (m_accept) begin
                        tx_hcnt <= tx_hcnt + 3'd1;
                        if (tx_hcnt == 3'd4) begin
                            tx_state <= TX_PAYLOAD;
                        end
                    end
                end
                default: begin // TX_PAYLOAD
                    if (m_accept && m_axi_tlast) begin
                        tx_state <= TX_IDLE;
                    end
                end
            endcase
        end
    end

    always_ff @(posedge clock) begin
        if (txc_ren) begin
            tx_csum_q <= txc_rdata;
        end
        if (tx_state == TX_HEADER) begin
            tx_pfirst_q <= 1'b1;
        end
        else if (m_accept) begin
            tx_pfirst_q <= 1'b0;
        end
    end

endmodule

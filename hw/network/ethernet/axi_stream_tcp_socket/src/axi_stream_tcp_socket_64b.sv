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
// Title         : AXI Stream TCP Socket, 64-bit streams
//-----------------------------------------------------------------------------
// File          : axi_stream_tcp_socket_64b.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: axi_stream_tcp_socket on 64-bit streams, for 10G
// Ethernet: one passive TCP connection between the IPv4 layer and an
// application. The connection machine tcp_connection_fsm is the one
// of the byte-wide socket, and so are the record, the scheduler and
// the timers; the datapath around them is eight bytes wide:
//
//   s_axi --> tcp_rx_parser_64b --> receive FIFO, a frame --> m_app
//                                   a segment
//   s_app --> tcp_tx_ring_64b --> tcp_tx_frame_64b --> m_axi
//
// Byte n of a frame is in beat n / 8, lane n % 8, lane 0 in the low
// bits; tkeep is read on the last beat only, where the lanes held
// start from lane 0, and every other beat is full. A sequence number
// counts bytes, so the ring is written and read to the byte: a push
// of any length, a segment cut anywhere.
//
// What differs from the byte-wide socket:
//
//   - s_axi_tready is constant one: the parser takes a segment at the
//     rate of the line. A segment with data is stored when the receive
//     FIFO has room for it as its header ends, and is otherwise left
//     unacknowledged for the peer to send again.
//   - The receive FIFO is sized in beats and a segment takes whole
//     beats, so a segment of one byte costs eight. The window
//     advertised is the free beats, in bytes.
//   - A segment is staged in the frame builder, and counted as sent,
//     before it is on the wire: the builder stages the next one while
//     it leaves.
//   - The application's pushes in flight are bounded: s_app_tready
//     also waits for room in the push-boundary FIFO.
//   - Only an MSS option that comes first in the SYN is read.
//
// The close tokens are frames of one beat with tuser set, whose data
// means nothing: m_app_tuser marks the peer's FIN, in order behind its
// data, and a beat with s_app_tuser set closes our side. A wire from
// m_app to s_app is the echo server.
//
// Pointers live in the sequence-number domain: the ring byte for a
// send sequence S is at (S - data_base), data_base = iss + 1 being
// the sequence of the first data byte.

`timescale 1 ns / 100 ps

module axi_stream_tcp_socket_64b #(
    parameter int LOG2_RX_DEPTH    = 8,   // receive FIFO in beats, log2
    parameter int LOG2_RX_FRAMES   = 6,   // segments held for the application, log2
    parameter int LOG2_TX_DEPTH    = 11,  // transmit ring in bytes, log2
    parameter int LOG2_TX_PUSHES   = 6,   // pushes not yet sent, log2
    parameter int MSS              = 1460,
    parameter int RTO_CLOCKS       = 31250000,           // 200 ms at 156.25 MHz
    parameter int MAX_RETRIES      = 8,
    parameter longint IDLE_CLOCKS  = 64'd93750000000,    // 600 s; 0: no limit
    parameter int ACK_DELAY_CLOCKS = 12800
)(
    input logic         clock,
    input logic         sreset,

    input logic [47:0]  local_mac,
    input logic [31:0]  local_ip,
    input logic [15:0]  listen_port,

    // TCP segments from the IPv4 layer, with their side-bands
    input logic [63:0]  s_axi_tdata,
    input logic [7:0]   s_axi_tkeep,
    input logic         s_axi_tuser,
    input logic         s_axi_tvalid,
    input logic         s_axi_tlast,
    output logic        s_axi_tready,   // constant one
    input logic [31:0]  s_src_ip,
    input logic [31:0]  s_dst_ip,
    input logic [15:0]  s_length,
    input logic [47:0]  s_src_mac,

    // Ethernet frames out
    output logic [63:0] m_axi_tdata,
    output logic [7:0]  m_axi_tkeep,
    output logic        m_axi_tuser,
    output logic        m_axi_tvalid,
    output logic        m_axi_tlast,
    input logic         m_axi_tready,

    // Received data, a frame a segment; tuser: the peer closed
    output logic [63:0] m_app_tdata,
    output logic [7:0]  m_app_tkeep,
    output logic        m_app_tuser,
    output logic        m_app_tvalid,
    output logic        m_app_tlast,
    input logic         m_app_tready,

    // Data to send, tlast a push; tuser: close
    input logic [63:0]  s_app_tdata,
    input logic [7:0]   s_app_tkeep,
    input logic         s_app_tuser,
    input logic         s_app_tvalid,
    input logic         s_app_tlast,
    output logic        s_app_tready,

    output logic        connected,
    output logic [31:0] peer_ip,
    output logic [15:0] peer_port
);

    localparam int DEPTH = LOG2_TX_DEPTH;
    localparam logic [31:0] TX_CAP = 32'(1) << LOG2_TX_DEPTH;
    localparam logic [LOG2_RX_DEPTH:0] RX_CAP = (LOG2_RX_DEPTH+1)'(1) << LOG2_RX_DEPTH;
    // The builder stages a whole segment
    localparam int LOG2_STAGING = $clog2((MSS + 7) / 8 + 1);
    localparam int FIN_B = 0, SYN_B = 1, RST_B = 2, ACK_B = 4;

    //================================================================
    // Connection FSM
    //================================================================
    logic fsm_clear, fsm_listening, fsm_syn_ack_pending, fsm_connected;
    logic fsm_rx_open, fsm_tx_open, fsm_fin_pending;
    logic ev_syn_rx, ev_ctl_acked, ev_fin_rx, ev_rst_rx, ev_give_up;
    logic close_ready;

    tcp_connection_fsm fsm (
        .clock (clock), .sreset (sreset),
        .listen (1'b1), .clear_done (1'b1), .close_ready (close_ready),
        .syn_rx (ev_syn_rx), .ctl_acked (ev_ctl_acked), .fin_rx (ev_fin_rx),
        .rst_rx (ev_rst_rx), .give_up (ev_give_up),
        .clear (fsm_clear), .listening (fsm_listening),
        .syn_ack_pending (fsm_syn_ack_pending), .connected (fsm_connected),
        .rx_open (fsm_rx_open), .tx_open (fsm_tx_open), .fin_pending (fsm_fin_pending)
    );

    assign connected = fsm_connected;
    logic clr;
    assign clr = fsm_clear;   // CLOSED: one-cycle clean-up of the record

    //================================================================
    // Connection record and sequence bookkeeping
    //================================================================
    logic [47:0] peer_mac;
    logic [31:0] peer_ip_q;
    logic [15:0] peer_port_q;
    logic [31:0] rcv_nxt;      // next expected receive sequence
    logic [31:0] snd_una;      // oldest unacknowledged send sequence
    logic [31:0] snd_nxt;      // next send sequence for new data
    logic [31:0] data_base;    // sequence of the first ring data byte, iss+1
    logic [31:0] wr_seq;       // sequence one past the last byte the app wrote
    logic [15:0] snd_wnd;      // peer's advertised window
    logic [15:0] eff_mss;      // min(MSS, peer MSS, 536)
    logic [31:0] isn_ctr;      // free-running initial-sequence source
    logic        app_closed;   // the application's close token has arrived

    assign peer_ip   = peer_ip_q;
    assign peer_port = peer_port_q;

    always_ff @(posedge clock) isn_ctr <= sreset ? 32'h12340000 : isn_ctr + 32'h1;

    //================================================================
    // Receive parser: fields and side-bands stable from hdr_valid to
    // seg_done, the payload realigned, nothing stalls
    //================================================================
    logic [63:0] rxp_pl_tdata;
    logic [7:0]  rxp_pl_tkeep;
    logic        rxp_pl_tvalid, rxp_pl_tlast, rxp_pl_tuser;
    logic [15:0] rx_src_port, rx_dst_port, rx_window, rx_mss, rx_paylen;
    logic [31:0] rx_seq, rx_ack, rx_src_ip, rx_dst_ip;
    logic [47:0] rx_src_mac;
    logic [7:0]  rx_flags;
    logic        rx_hdr_valid, rx_seg_done, rx_seg_ok;

    tcp_rx_parser_64b rxp (
        .clock (clock), .sreset (sreset || clr),
        .s_axi_tdata (s_axi_tdata), .s_axi_tkeep (s_axi_tkeep), .s_axi_tuser (s_axi_tuser),
        .s_axi_tvalid (s_axi_tvalid), .s_axi_tlast (s_axi_tlast), .s_axi_tready (s_axi_tready),
        .s_src_ip (s_src_ip), .s_dst_ip (s_dst_ip), .s_length (s_length), .s_src_mac (s_src_mac),
        .m_pl_tdata (rxp_pl_tdata), .m_pl_tkeep (rxp_pl_tkeep), .m_pl_tvalid (rxp_pl_tvalid),
        .m_pl_tlast (rxp_pl_tlast), .m_pl_tuser (rxp_pl_tuser),
        .src_port (rx_src_port), .dst_port (rx_dst_port), .seq_num (rx_seq), .ack_num (rx_ack),
        .flags (rx_flags), .window (rx_window), .urgent (), .mss (rx_mss),
        .payload_len (rx_paylen),
        .m_src_ip (rx_src_ip), .m_dst_ip (rx_dst_ip), .m_src_mac (rx_src_mac),
        .hdr_valid (rx_hdr_valid), .seg_done (rx_seg_done), .seg_ok (rx_seg_ok)
    );

    //================================================================
    // Receive FIFO: a frame a segment, the info bit marks the token
    //================================================================
    logic [63:0]             rxf_s_tdata;
    logic [7:0]              rxf_s_tkeep;
    logic                    rxf_s_tuser, rxf_s_tvalid, rxf_s_tlast, rxf_s_tready, rxf_s_info;
    logic [LOG2_RX_DEPTH:0]  rxf_level;
    logic [LOG2_RX_FRAMES:0] rxf_frames;

    axi_stream_packet_fifo #(
        .DATA_WIDTH (64), .KEEP_WIDTH (8), .LOG2_DEPTH (LOG2_RX_DEPTH),
        .LOG2_FRAMES (LOG2_RX_FRAMES), .INFO_WIDTH (1), .DROP_ON_FULL (0)
    ) rxfifo (
        .clock (clock), .sreset (sreset || clr),
        .s_axi_tdata (rxf_s_tdata), .s_axi_tkeep (rxf_s_tkeep), .s_axi_tuser (rxf_s_tuser),
        .s_axi_tvalid (rxf_s_tvalid), .s_axi_tlast (rxf_s_tlast), .s_axi_tready (rxf_s_tready),
        .s_info (rxf_s_info),
        .m_axi_tdata (m_app_tdata), .m_axi_tkeep (m_app_tkeep), .m_axi_tvalid (m_app_tvalid),
        .m_axi_tlast (m_app_tlast), .m_axi_tready (m_app_tready),
        .m_info (m_app_tuser), .m_length (),
        .level (rxf_level), .frames (rxf_frames)
    );

    logic [LOG2_RX_DEPTH:0] rx_free;       // beats
    logic                   rx_frame_free;
    logic [12:0]            rx_need;       // beats the payload takes
    assign rx_free       = RX_CAP - rxf_level;
    assign rx_frame_free = !rxf_frames[LOG2_RX_FRAMES];
    assign rx_need       = 13'((17'(rx_paylen) + 17'd7) >> 3);

    //================================================================
    // Receive classification (combinational, valid with the header)
    //================================================================
    logic is_syn, is_ack, is_rst, is_fin, to_us, peer_match;
    assign is_syn = rx_flags[SYN_B];
    assign is_ack = rx_flags[ACK_B];
    assign is_rst = rx_flags[RST_B];
    assign is_fin = rx_flags[FIN_B];
    assign to_us  = (rx_dst_port == listen_port) && (rx_dst_ip == local_ip);
    assign peer_match = (rx_src_ip == peer_ip_q) && (rx_src_port == peer_port_q);

    // Room is judged once, as the header ends, and that answer holds
    // to the end of the segment: the payload is stored or not on it,
    // and rcv_nxt must follow the same answer, not a FIFO that the
    // application has drained meanwhile
    logic in_order, fits_now, fits_q, fits;
    assign in_order = (rx_seq == rcv_nxt);
    assign fits_now = (32'(rx_need) <= 32'(rx_free)) && rx_frame_free;
    assign fits     = rx_hdr_valid ? fits_now : fits_q;

    // Stable from hdr_valid to seg_done, as the parser holds the
    // fields: a segment without payload may fire both in one cycle
    logic acc_syn, acc_data, acc_fin, acc_ack, acc_rst, is_foreign;
    assign acc_syn  = fsm_listening && to_us && is_syn && !is_ack;
    assign acc_data = fsm_rx_open && peer_match && to_us && in_order
                      && (rx_paylen != 16'h0) && fits;
    assign acc_fin  = fsm_rx_open && peer_match && to_us && in_order && is_fin
                      && (rx_paylen == 16'h0 || fits);
    assign acc_ack  = (fsm_connected || fsm_syn_ack_pending) && peer_match && to_us && is_ack;
    assign acc_rst  = fsm_connected && peer_match && to_us && is_rst;
    assign is_foreign = !is_rst && ( (!to_us)
                                   || (fsm_listening && is_ack)
                                   || (fsm_connected && !peer_match) );

    // Latched per-segment decisions, set on hdr_valid, held to seg_done
    logic accept_data_q, foreign_q;
    logic pending_token;       // an accepted FIN owes a receive-side token

    logic ack_adv;             // this segment's ack advances snd_una
    assign ack_adv = acc_ack && ($signed(rx_ack - snd_una) > 0)
                                && ($signed(rx_ack - snd_nxt) <= 0);

    //================================================================
    // Transmit ring, written by the application to the byte
    //================================================================
    logic        app_data_beat, app_close_beat;
    logic [7:0]  app_keep;     // lanes written: one at least
    logic [3:0]  app_nk;       // how many
    logic [31:0] ring_used;
    logic [31:0] wr_off;
    logic        bnd_full;

    assign app_data_beat  = s_app_tvalid && s_app_tready && !s_app_tuser;
    assign app_close_beat = s_app_tvalid && s_app_tready &&  s_app_tuser;
    assign app_keep       = s_app_tlast ? (s_app_tkeep | 8'h01) : 8'hFF;
    assign app_nk         = 4'($countones(app_keep));

    // Room for a whole beat, and for its push
    assign ring_used    = wr_seq - snd_una;
    assign s_app_tready = fsm_tx_open && (ring_used <= TX_CAP - 32'd8) && !bnd_full;
    assign wr_off       = wr_seq - data_base;

    logic              ring_rd_start;
    logic [DEPTH-1:0]  ring_rd_addr;
    logic [15:0]       ring_rd_len;
    logic [63:0]       ring_tdata;
    logic [7:0]        ring_tkeep;
    logic              ring_tvalid, ring_tlast, ring_tready;

    tcp_tx_ring_64b #(
        .LOG2_DEPTH (DEPTH)
    ) ring (
        .clock (clock), .sreset (sreset),
        .wr_en (app_data_beat), .wr_addr (wr_off[DEPTH-1:0]),
        .wr_data (s_app_tdata), .wr_keep (app_keep),
        .rd_start (ring_rd_start), .rd_addr (ring_rd_addr), .rd_len (ring_rd_len), .rd_busy (),
        .m_axi_tdata (ring_tdata), .m_axi_tkeep (ring_tkeep), .m_axi_tvalid (ring_tvalid),
        .m_axi_tlast (ring_tlast), .m_axi_tready (ring_tready)
    );

    // Push-boundary FIFO: send sequences at which a push landed
    localparam int BND = (1 << LOG2_TX_PUSHES);
    logic [31:0] bnd [0:BND-1];
    logic [LOG2_TX_PUSHES:0] bnd_wr, bnd_rd;
    logic        bnd_have;
    logic [31:0] bnd_head;
    assign bnd_have = bnd_wr != bnd_rd;
    assign bnd_head = bnd[bnd_rd[LOG2_TX_PUSHES-1:0]];
    assign bnd_full = (bnd_wr ^ bnd_rd) == {1'b1, {LOG2_TX_PUSHES{1'b0}}};

    //================================================================
    // Transmit frame builder: a segment is staged, then leaves
    //================================================================
    logic        tx_start, tx_with_mss, tx_inflight;
    logic        txf_ready, txf_done, tx_take, tx_done;
    logic [15:0] tx_pl_len;
    logic [47:0] tx_dst_mac;
    logic [15:0] tx_ip_id;
    logic [15:0] tx_src_port, tx_dst_port;
    logic [31:0] tx_seq, tx_ack;
    logic [7:0]  tx_flags;
    logic [15:0] tx_window, tx_mss;
    logic [31:0] tx_base;      // send sequence the payload starts at
    logic [31:0] tx_dst_ip;    // reset targets the offender, else the peer
    logic [31:0] tx_rd_off;

    assign tx_take       = tx_start && txf_ready;
    assign tx_rd_off     = tx_base - data_base;
    assign ring_rd_start = tx_take && tx_pl_len != 16'h0;
    assign ring_rd_addr  = tx_rd_off[DEPTH-1:0];
    assign ring_rd_len   = tx_pl_len;

    // Not cleared with the record: a segment staged as the connection
    // ends, the reset that ends it for one, still leaves
    tcp_tx_frame_64b #(
        .LOG2_DEPTH (LOG2_STAGING), .LOG2_FRAMES (2)
    ) txf (
        .clock (clock), .sreset (sreset),
        .start (tx_start), .ready (txf_ready), .with_mss (tx_with_mss), .pl_len (tx_pl_len),
        .dst_mac (tx_dst_mac), .src_mac (local_mac), .ip_id (tx_ip_id),
        .src_ip (local_ip), .dst_ip (tx_dst_ip),
        .src_port (tx_src_port), .dst_port (tx_dst_port),
        .seq (tx_seq), .ack (tx_ack), .flags (tx_flags), .window (tx_window), .mss (tx_mss),
        .done (txf_done),
        .s_pl_tdata (ring_tdata), .s_pl_tkeep (ring_tkeep), .s_pl_tvalid (ring_tvalid),
        .s_pl_tlast (ring_tlast), .s_pl_tready (ring_tready),
        .m_axi_tdata (m_axi_tdata), .m_axi_tkeep (m_axi_tkeep), .m_axi_tuser (m_axi_tuser),
        .m_axi_tvalid (m_axi_tvalid), .m_axi_tlast (m_axi_tlast), .m_axi_tready (m_axi_tready)
    );

    assign tx_done = txf_done;   // the segment is staged: it counts as sent

    //================================================================
    // Timers, retries, ack hold-off
    //================================================================
    logic [63:0] rto_ctr, idle_ctr;
    logic [15:0] ack_ctr;
    logic [7:0]  retries;
    logic        outstanding, zero_wnd_wait, rto_run, rto_expired;
    logic        ack_owed, idle_expired;

    assign outstanding   = ($signed(snd_nxt - snd_una) > 0);
    assign zero_wnd_wait = (snd_wnd == 16'h0) && (wr_seq != snd_nxt);
    assign rto_run       = (fsm_connected && (outstanding || zero_wnd_wait))
                         || fsm_syn_ack_pending || fsm_fin_pending;
    assign rto_expired   = rto_run && (rto_ctr >= 64'(RTO_CLOCKS));
    assign idle_expired  = fsm_connected && (IDLE_CLOCKS != 0) && (idle_ctr >= 64'(IDLE_CLOCKS));

    //================================================================
    // Scheduler
    //================================================================
    typedef enum logic [2:0] { K_NONE, K_RST, K_SYNACK, K_FIN, K_RESEND, K_PROBE, K_DATA, K_ACK } kind_t;
    kind_t       kind_q;
    logic        ctrl_sent;    // the pending control segment was sent once

    logic [31:0] unsent, to_bnd, cand;
    logic [15:0] send_len;
    logic        data_ready;
    logic [31:0] iss_val;      // our SYN sequence, data_base - 1
    logic [15:0] resend_len_v; // outstanding data, MSS-capped
    logic        data_outstanding;  // unacked bytes are data, not the SYN/FIN
    assign iss_val          = data_base - 32'h1;
    assign data_outstanding = ($signed(snd_nxt - snd_una) > 0)
                              && ($signed(snd_una - data_base) >= 0)
                              && !fsm_syn_ack_pending && !fsm_fin_pending;
    assign unsent = wr_seq - snd_nxt;
    assign to_bnd = bnd_have ? (bnd_head - snd_nxt) : unsent;
    always_comb begin
        cand = to_bnd;
        if (cand > 32'(eff_mss)) cand = 32'(eff_mss);
        if (cand > {16'h0, snd_wnd}) cand = {16'h0, snd_wnd};
        send_len   = 16'(cand);
        data_ready = fsm_tx_open && (send_len != 16'h0)
                     && (bnd_have || (unsent >= 32'(eff_mss)));
        // Retransmit length: outstanding data capped at the MSS
        resend_len_v = ((snd_nxt - snd_una) > 32'(eff_mss)) ? 16'(eff_mss)
                                                            : 16'(snd_nxt - snd_una);
    end

    logic        reset_pending;
    logic        giving_up;    // a give-up RST is owed before we close
    logic        rto_restart;  // an advancing ack or a sequence-carrying send
    logic        tx_seq_send;  // a sent segment that consumes a sequence
    logic        ack_owed_set; // a peer segment that must be acknowledged
    logic        ack_owed_clr; // a sent segment that carried the ack
    assign tx_seq_send  = tx_done && (kind_q == K_DATA || kind_q == K_RESEND
                          || kind_q == K_SYNACK || kind_q == K_FIN || kind_q == K_PROBE);
    assign rto_restart  = (rx_seg_done && rx_seg_ok && ack_adv) || tx_seq_send;
    assign ack_owed_set = rx_seg_done && rx_seg_ok && fsm_connected && peer_match && to_us
                          && (rx_paylen != 16'h0 || is_fin);
    assign ack_owed_clr = tx_done && (kind_q != K_RST) && (kind_q != K_NONE);

    // The free beats, in bytes
    logic [31:0] rx_free_bytes;
    logic [15:0] adv_wnd;
    assign rx_free_bytes = 32'(rx_free) << 3;
    assign adv_wnd       = (rx_free_bytes > 32'hFFFF) ? 16'hFFFF : 16'(rx_free_bytes);

    kind_t sched_kind;
    always_comb begin
        if      (reset_pending)                                sched_kind = K_RST;
        else if (fsm_syn_ack_pending && !ctrl_sent)            sched_kind = K_SYNACK;
        else if (fsm_fin_pending && !ctrl_sent)                sched_kind = K_FIN;
        else if (rto_expired && data_outstanding)              sched_kind = K_RESEND;
        else if (rto_expired && zero_wnd_wait && !data_outstanding) sched_kind = K_PROBE;
        else if (data_ready)                                   sched_kind = K_DATA;
        else if (ack_owed && ack_ctr >= 16'(ACK_DELAY_CLOCKS)) sched_kind = K_ACK;
        else                                                   sched_kind = K_NONE;
    end

    // Reset-request record from the offending segment
    logic [47:0] rst_mac;
    logic [31:0] rst_ip, rst_seq, rst_ack;
    logic [15:0] rst_sport, rst_dport, rst_len;
    logic        rst_hasack, rst_syn, rst_fin;

    //================================================================
    // Receive FIFO write: the payload a cycle late, so that the
    // decision taken on hdr_valid is there for a payload of one beat,
    // and the FIN token behind it. accept_data_q is up from the
    // header of a segment whose payload is stored to the last beat of
    // that payload, which may come two cycles after seg_done: the
    // token of a FIN waits for it, or it would pass the data it
    // closes.
    //================================================================
    logic [63:0] pl_d_q;
    logic [7:0]  pl_k_q;
    logic        pl_v_q, pl_l_q, pl_u_q;
    logic        token_write;

    always_ff @(posedge clock) begin
        if (sreset || clr) begin
            pl_v_q <= 1'b0;
        end
        else begin
            pl_v_q <= rxp_pl_tvalid;
        end
        pl_d_q <= rxp_pl_tdata;
        pl_k_q <= rxp_pl_tkeep;
        pl_l_q <= rxp_pl_tlast;
        pl_u_q <= rxp_pl_tuser;
    end

    assign token_write = pending_token && !accept_data_q && !pl_v_q && !clr;

    always_comb begin
        if (pl_v_q) begin
            // A payload that was given room: the FIFO takes it
            rxf_s_tvalid = accept_data_q;
            rxf_s_tdata  = pl_d_q;
            rxf_s_tkeep  = pl_k_q;
            rxf_s_tlast  = pl_l_q;
            rxf_s_tuser  = pl_u_q;       // doomed by its checksum
            rxf_s_info   = 1'b0;
        end
        else begin
            rxf_s_tvalid = token_write;
            rxf_s_tdata  = '0;
            rxf_s_tkeep  = 8'h01;
            rxf_s_tlast  = 1'b1;
            rxf_s_tuser  = 1'b0;
            rxf_s_info   = 1'b1;
        end
    end

    // close_ready: the app closed, the ring is empty, all sent is acked
    assign close_ready = app_closed && (wr_seq == snd_una) && (snd_una == snd_nxt);

    always_ff @(posedge clock) begin
        // Default one-cycle pulses
        ev_syn_rx    <= 1'b0;
        ev_ctl_acked <= 1'b0;
        ev_fin_rx    <= 1'b0;
        ev_rst_rx    <= 1'b0;
        ev_give_up   <= 1'b0;

        if (sreset) begin
            rcv_nxt <= 32'h0; snd_una <= 32'h0; snd_nxt <= 32'h0; data_base <= 32'h0;
            wr_seq <= 32'h0; snd_wnd <= 16'h0; eff_mss <= 16'h0;
            peer_ip_q <= 32'h0; peer_port_q <= 16'h0; peer_mac <= 48'h0;
            app_closed <= 1'b0; pending_token <= 1'b0; reset_pending <= 1'b0;
            accept_data_q <= 1'b0; foreign_q <= 1'b0; fits_q <= 1'b0;
            bnd_wr <= '0; bnd_rd <= '0;
            ctrl_sent <= 1'b0; retries <= 8'h0; giving_up <= 1'b0;
            rto_ctr <= 64'h0; idle_ctr <= 64'h0; ack_ctr <= 16'h0; ack_owed <= 1'b0;
            kind_q <= K_NONE; tx_start <= 1'b0; tx_inflight <= 1'b0;
        end
        else if (clr) begin
            // One-cycle clean-up: forget the connection
            snd_una <= 32'h0; snd_nxt <= 32'h0; wr_seq <= 32'h0; data_base <= 32'h0;
            app_closed <= 1'b0; pending_token <= 1'b0; reset_pending <= 1'b0;
            accept_data_q <= 1'b0;
            bnd_wr <= '0; bnd_rd <= '0; ctrl_sent <= 1'b0; retries <= 8'h0; giving_up <= 1'b0;
            rto_ctr <= 64'h0; idle_ctr <= 64'h0; ack_ctr <= 16'h0; ack_owed <= 1'b0;
            peer_ip_q <= 32'h0; peer_port_q <= 16'h0;
            // The builder goes on with what it took, and what it then
            // reports belongs to no connection; a request it has not
            // taken is withdrawn
            kind_q   <= K_NONE;
            tx_start <= 1'b0;
            if (tx_done || (tx_start && !txf_ready)) tx_inflight <= 1'b0;
        end
        else begin
            //--------------------------------------------------------
            // Application close token
            //--------------------------------------------------------
            if (app_close_beat) app_closed <= 1'b1;

            //--------------------------------------------------------
            // Ring write pointer and push boundaries
            //--------------------------------------------------------
            if (app_data_beat)  wr_seq <= wr_seq + 32'(app_nk);
            if (app_data_beat && s_app_tlast) begin
                bnd[bnd_wr[LOG2_TX_PUSHES-1:0]] <= wr_seq + 32'(app_nk);
                bnd_wr <= bnd_wr + 1'b1;
            end

            //--------------------------------------------------------
            // Per-segment decisions, latched as the header lands
            //--------------------------------------------------------
            if (pl_v_q && pl_l_q) accept_data_q <= 1'b0;   // its payload is in
            if (rx_hdr_valid) begin
                fits_q        <= fits_now;
                accept_data_q <= acc_data;
                foreign_q     <= is_foreign;   // for the RST addressing at send time
                // Capture the offending segment for a possible reset
                rst_mac   <= rx_src_mac; rst_ip <= rx_src_ip;
                rst_sport <= rx_src_port; rst_dport <= rx_dst_port;
                rst_seq   <= rx_seq; rst_ack <= rx_ack;
                rst_hasack <= is_ack; rst_len <= rx_paylen;
                rst_syn <= is_syn; rst_fin <= is_fin;
            end

            //--------------------------------------------------------
            // Segment end: apply the verdict
            //--------------------------------------------------------
            if (rx_seg_done) begin

                if (rx_seg_ok && acc_syn) begin
                    // Accept the SYN, open the record
                    peer_ip_q   <= rx_src_ip;
                    peer_port_q <= rx_src_port;
                    peer_mac    <= rx_src_mac;
                    rcv_nxt     <= rx_seq + 32'h1;
                    data_base   <= isn_ctr + 32'h1;
                    snd_una     <= isn_ctr;
                    snd_nxt     <= isn_ctr;
                    wr_seq      <= isn_ctr + 32'h1;
                    snd_wnd     <= rx_window;
                    eff_mss     <= (rx_mss != 16'h0)
                                   ? ((rx_mss < 16'(MSS)) ? rx_mss : 16'(MSS))
                                   : ((16'd536 < 16'(MSS)) ? 16'd536 : 16'(MSS));
                    ctrl_sent   <= 1'b0;
                    ev_syn_rx   <= 1'b1;
                end

                if (rx_seg_ok && acc_ack) begin
                    snd_wnd <= rx_window;
                    if (ack_adv) begin
                        snd_una  <= rx_ack;
                        retries  <= 8'h0;
                        if ((fsm_syn_ack_pending || fsm_fin_pending) && (rx_ack == snd_nxt))
                            ev_ctl_acked <= 1'b1;
                    end
                end

                if (rx_seg_ok && acc_data) begin
                    rcv_nxt  <= rcv_nxt + {16'h0, rx_paylen};
                end

                if (rx_seg_ok && acc_fin) begin
                    // The FIN sits after any data this segment carried
                    rcv_nxt       <= rcv_nxt + {16'h0, rx_paylen} + 32'h1;
                    pending_token <= 1'b1;
                    ev_fin_rx     <= 1'b1;
                end

                // A peer segment that carries data or a FIN but was not
                // accepted (old, out of order, or does not fit) is
                // answered with a pure acknowledgement of rcv_nxt, so the
                // peer learns what we still expect
                if (rx_seg_ok && acc_rst) begin
                    ev_rst_rx <= 1'b1;
                end

                if (rx_seg_ok && is_foreign) begin
                    reset_pending <= 1'b1;
                end
            end

            //--------------------------------------------------------
            // The FIN token has been written into the receive FIFO
            //--------------------------------------------------------
            if (token_write && rxf_s_tready) pending_token <= 1'b0;

            //--------------------------------------------------------
            // Timers, all with their resets in one place so a later
            // assignment cannot silently override an earlier one
            //--------------------------------------------------------
            // RTO / persist: restart on an advancing ack or a
            // sequence-carrying send, otherwise run while something is
            // outstanding or data waits on a zero window
            if (rto_restart)   rto_ctr <= 64'h0;
            else if (rto_run)  rto_ctr <= rto_ctr + 64'h1;
            else               rto_ctr <= 64'h0;
            // Idle limit: any segment end refreshes it
            if (!fsm_connected || rx_seg_done) idle_ctr <= 64'h0;
            else                               idle_ctr <= idle_ctr + 64'h1;
            // Pure-ACK hold-off, and the ack obligation with set over clear
            if (ack_owed_set || !ack_owed) ack_ctr <= 16'h0;
            else                           ack_ctr <= ack_ctr + 16'h1;
            if (ack_owed_set)      ack_owed <= 1'b1;
            else if (ack_owed_clr) ack_owed <= 1'b0;
            // Control retransmit: on RTO expiry with a SYN-ACK or FIN
            // still owed, clear ctrl_sent so the scheduler resends it,
            // and spend a retry
            if (rto_expired && (fsm_syn_ack_pending || fsm_fin_pending) && ctrl_sent) begin
                ctrl_sent <= 1'b0;
                retries   <= retries + 8'h1;
            end

            //--------------------------------------------------------
            // Scheduler: ask for a segment when none is being staged
            //--------------------------------------------------------
            // A control segment is "sent" only while one is pending; once
            // the state has no control owed, forget it so the next state's
            // control is sent afresh
            if (!fsm_syn_ack_pending && !fsm_fin_pending) ctrl_sent <= 1'b0;
            if (tx_take) tx_start <= 1'b0;
            if (!tx_inflight && sched_kind != K_NONE) begin
                tx_start    <= 1'b1;
                tx_inflight <= 1'b1;
                kind_q      <= sched_kind;
                case (sched_kind)
                    K_SYNACK: begin
                        tx_with_mss <= 1'b1; tx_pl_len <= 16'h0; tx_flags <= 8'h12; // SYN|ACK
                        tx_seq <= iss_val; tx_ack <= rcv_nxt; tx_base <= snd_nxt;
                    end
                    K_FIN: begin
                        tx_with_mss <= 1'b0; tx_pl_len <= 16'h0; tx_flags <= 8'h11; // FIN|ACK
                        tx_seq <= snd_nxt; tx_ack <= rcv_nxt; tx_base <= snd_nxt;
                    end
                    K_DATA: begin
                        tx_with_mss <= 1'b0; tx_pl_len <= send_len; tx_flags <= 8'h18; // PSH|ACK
                        tx_seq <= snd_nxt; tx_ack <= rcv_nxt; tx_base <= snd_nxt;
                    end
                    K_RESEND: begin
                        tx_with_mss <= 1'b0;
                        tx_pl_len <= resend_len_v; tx_flags <= 8'h18;
                        tx_seq <= snd_una; tx_ack <= rcv_nxt; tx_base <= snd_una;
                    end
                    K_ACK: begin
                        tx_with_mss <= 1'b0; tx_pl_len <= 16'h0; tx_flags <= 8'h10; // ACK
                        tx_seq <= snd_nxt; tx_ack <= rcv_nxt; tx_base <= snd_nxt;
                    end
                    K_PROBE: begin
                        // Zero-window probe: one byte from the first unsent
                        tx_with_mss <= 1'b0; tx_pl_len <= 16'h1; tx_flags <= 8'h18; // PSH|ACK
                        tx_seq <= snd_nxt; tx_ack <= rcv_nxt; tx_base <= snd_nxt;
                    end
                    K_RST: begin
                        tx_with_mss <= 1'b0; tx_pl_len <= 16'h0;
                        if (giving_up) begin
                            tx_flags <= 8'h14;                                     // RST|ACK to the peer
                            tx_seq <= snd_nxt; tx_ack <= rcv_nxt; tx_base <= snd_nxt;
                        end
                        else begin
                            tx_flags <= rst_hasack ? 8'h04 : 8'h14;                // RST or RST|ACK
                            tx_seq <= rst_hasack ? rst_ack : 32'h0;
                            tx_ack <= rst_seq + {16'h0, rst_len}
                                      + (rst_syn ? 32'h1 : 32'h0) + (rst_fin ? 32'h1 : 32'h0);
                            tx_base <= snd_nxt;
                        end
                    end
                    default: ;
                endcase
                // Common addressing
                tx_ip_id    <= isn_ctr[15:0];
                tx_window   <= adv_wnd;
                tx_mss      <= 16'(MSS);
                if (sched_kind == K_RST && foreign_q && !giving_up) begin
                    // From the port the offender wrote to, which is not
                    // listen_port when nobody listens there: a client
                    // drops a reset that comes from another port
                    tx_src_port <= rst_dport;
                    tx_dst_mac  <= rst_mac;
                    tx_dst_port <= rst_sport;
                    tx_dst_ip   <= rst_ip;
                end
                else begin
                    tx_src_port <= listen_port;
                    tx_dst_mac  <= peer_mac;
                    tx_dst_port <= peer_port_q;
                    tx_dst_ip   <= peer_ip_q;
                end
            end

            //--------------------------------------------------------
            // Segment staged: side effects
            //--------------------------------------------------------
            if (tx_done) begin
                tx_inflight <= 1'b0;
                case (kind_q)
                    K_SYNACK: begin snd_nxt <= iss_val + 32'h1; ctrl_sent <= 1'b1; end
                    K_FIN:    begin snd_nxt <= snd_nxt + 32'h1;   ctrl_sent <= 1'b1; end
                    K_DATA: begin
                        snd_nxt <= snd_nxt + {16'h0, tx_pl_len};
                        if (bnd_have && (snd_nxt + {16'h0, tx_pl_len} == bnd_head))
                            bnd_rd <= bnd_rd + 1'b1;
                    end
                    K_RESEND: retries <= retries + 8'h1;
                    K_PROBE:  retries <= retries + 8'h1;   // unanswered until a window update
                    K_RST: begin
                        reset_pending <= 1'b0;
                        // The give-up RST is staged: now let the machine close
                        if (giving_up) ev_give_up <= 1'b1;
                    end
                    default: ;
                endcase
            end

            //--------------------------------------------------------
            // Give up: retransmission budget or idle limit. Owe a RST to
            // the peer first; ev_give_up is pulsed only once that RST has
            // been staged (in the tx_done above).
            //--------------------------------------------------------
            if (fsm_connected && ((retries >= 8'(MAX_RETRIES)) || idle_expired) && !giving_up) begin
                giving_up     <= 1'b1;
                reset_pending <= 1'b1;
            end
        end
    end

endmodule

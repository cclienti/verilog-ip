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
// Title         : TCP Transmit Frame Builder, 64-bit stream
//-----------------------------------------------------------------------------
// File          : tcp_tx_frame_64b.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: tcp_tx_frame on a 64-bit stream, for 10G Ethernet:
// given the header fields of one segment and its payload, it emits
// one complete Ethernet frame, eight bytes a beat -- MAC and IPv4
// headers (TTL 64, DF set, a fresh header checksum), the TCP header,
// the MSS option when asked for, then the payload -- with both
// checksums in place. Byte n of a frame is in beat n / 8, lane n % 8,
// lane 0 in the low bits; tkeep is read on the last beat only, where
// the lanes held start from lane 0, and every other beat is full.
//
// The byte-wide builder reads its payload twice, once to sum it and
// once to emit it. Here it is read once, as a stream, and staged:
//
//   request --> sums, a register   --> descriptor FIFO --+
//   fields      per adder              a word a segment   |
//                                                         v
//   payload --> staging buffer ---------------------> emitter --> frame
//   stream      axi_stream_packet_fifo                head_pad
//
// start, taken when ready is high, samples the fields. When pl_len is
// not zero the pl_len bytes of the payload are then expected on
// s_pl_*, tlast on the last beat; they go to the staging buffer while
// they are summed. A few cycles after the last one the fields and the
// two checksums are pushed as one word, done pulses, and ready comes
// back: the next segment is staged while this one leaves. Frames
// leave in the order of the requests. done says a segment is owed to
// the wire, not that it is on it.
//
// The 54 header bytes fill six beats and six lanes, so the payload
// leaves six lanes up, through an axi_stream_head_pad:
//
//   beats 0..5: header bytes 0..47
//   beat 6:     header bytes 48..53, payload bytes 0..1
//   beat 6 + j: payload bytes 8j - 6 .. 8j + 1
//
// The MSS option goes with a segment without payload only: with_mss
// is not read when pl_len is not zero. A payload must fit the staging
// buffer, 2**LOG2_DEPTH beats.

`timescale 1 ns / 100 ps

module tcp_tx_frame_64b #(
    parameter int LOG2_DEPTH  = 8, // staging buffer in beats, log2: the largest payload
    parameter int LOG2_FRAMES = 2  // segments staged, log2
)(
    input logic         clock,
    input logic         sreset,

    // Segment request, all sampled on start
    input logic         start,       // begin a segment, taken when ready
    output logic        ready,
    input logic         with_mss,    // include the 4-byte MSS option, pl_len zero
    input logic [15:0]  pl_len,      // payload bytes, 0 for a control segment
    input logic [47:0]  dst_mac,
    input logic [47:0]  src_mac,
    input logic [15:0]  ip_id,
    input logic [31:0]  src_ip,
    input logic [31:0]  dst_ip,
    input logic [15:0]  src_port,
    input logic [15:0]  dst_port,
    input logic [31:0]  seq,
    input logic [31:0]  ack,
    input logic [7:0]   flags,
    input logic [15:0]  window,
    input logic [15:0]  mss,
    output logic        done,        // pulse: the segment is staged

    // Payload of the segment, when pl_len is not zero
    input logic [63:0]  s_pl_tdata,
    input logic [7:0]   s_pl_tkeep,
    input logic         s_pl_tvalid,
    input logic         s_pl_tlast,
    output logic        s_pl_tready,

    // AXI Stream master, complete Ethernet frames
    output logic [63:0] m_axi_tdata,
    output logic [7:0]  m_axi_tkeep,
    output logic        m_axi_tuser, // constant zero
    output logic        m_axi_tvalid,
    output logic        m_axi_tlast,
    input logic         m_axi_tready
);

    // The fixed IP header halfwords, summed once from the encodings
    // the header image uses
    localparam logic [15:0] IP_VER_LEN  = 16'h4500;       // version 4, IHL 5, TOS 0
    localparam logic [15:0] IP_FLAGS    = 16'h4000;       // DF set, offset 0
    localparam logic [15:0] IP_TTL_PROT = {8'd64, 8'd6};  // TTL 64, protocol TCP
    localparam logic [15:0] IP_CONST    = IP_VER_LEN + IP_FLAGS + IP_TTL_PROT;
    localparam logic [15:0] MSS_KIND    = 16'h0204;       // option 2, 4 bytes

    localparam int SETTLE = 6;  // cycles from the last thing summed to the checksums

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

    // A segment as the emitter needs it
    typedef struct packed {
        logic        with_mss;
        logic        has_pl;
        logic [15:0] pl_len;
        logic [47:0] dst_mac;
        logic [47:0] src_mac;
        logic [15:0] ip_id;
        logic [31:0] src_ip;
        logic [31:0] dst_ip;
        logic [15:0] src_port;
        logic [15:0] dst_port;
        logic [31:0] seq;
        logic [31:0] ack;
        logic [7:0]  flags;
        logic [15:0] window;
        logic [15:0] mss;
        logic [15:0] ip_csum;
        logic [15:0] tcp_csum;
    } desc_t;

    //================================================================
    // Staging: the request, its payload, the sums
    //================================================================
    typedef enum logic [1:0] {S_IDLE, S_PAYLOAD, S_SUM} stage_t;

    stage_t      st;
    desc_t       r;           // the request under way; its checksums are not set here
    logic [2:0]  settle_cnt;
    logic        take;        // a request is accepted
    logic        pl_accept;   // a payload beat is accepted
    logic        push;        // the segment goes to the emitter
    logic        desc_full;
    logic        stg_tready;  // the staging buffer takes a beat

    assign ready       = st == S_IDLE && !desc_full;
    assign take        = start && ready;
    assign s_pl_tready = st == S_PAYLOAD && stg_tready;
    assign pl_accept   = s_pl_tvalid && s_pl_tready;
    assign push        = st == S_SUM && settle_cnt == 3'(SETTLE);
    assign done        = push;

    always_ff @(posedge clock) begin
        if (sreset) begin
            st <= S_IDLE;
        end
        else begin
            case (st)
                S_IDLE: begin
                    if (take && pl_len != 16'd0) begin
                        st <= S_PAYLOAD;
                    end
                    else if (take) begin
                        st <= S_SUM;
                    end
                end
                S_PAYLOAD: begin
                    if (pl_accept && s_pl_tlast) begin
                        st <= S_SUM;
                    end
                end
                default: begin // S_SUM
                    if (push) begin
                        st <= S_IDLE;
                    end
                end
            endcase
        end
    end

    always_ff @(posedge clock) begin
        if (take) begin
            r.with_mss <= with_mss && pl_len == 16'd0;
            r.has_pl   <= pl_len != 16'd0;
            r.pl_len   <= pl_len;
            r.dst_mac  <= dst_mac;
            r.src_mac  <= src_mac;
            r.ip_id    <= ip_id;
            r.src_ip   <= src_ip;
            r.dst_ip   <= dst_ip;
            r.src_port <= src_port;
            r.dst_port <= dst_port;
            r.seq      <= seq;
            r.ack      <= ack;
            r.flags    <= flags;
            r.window   <= window;
            r.mss      <= mss;
        end
        // Counts from the request, or from the last payload beat
        if (st == S_SUM) begin
            settle_cnt <= settle_cnt + 3'd1;
        end
        else begin
            settle_cnt <= '0;
        end
    end

    //-------------------------------------------
    // Sums, a register per adder, from the fields
    // of the request: they hold from start to push
    //-------------------------------------------
    logic [5:0]  tcp_hl;      // 20 or 24
    logic [7:0]  keep_eff;    // lanes of a payload beat that count
    logic        pv1;         // a payload beat is in the pair sums
    logic        pv2;
    logic [16:0] p01_q;       // halfwords 0 and 1 of the beat, summed
    logic [16:0] p23_q;       // halfwords 2 and 3
    logic [17:0] bs_q;        // the four halfwords of a beat
    logic [31:0] acc_q;       // sum of the payload
    logic [17:0] a1_q;        // the two IP addresses but a halfword: both sums use it
    logic [17:0] a2_q;        // that halfword and the ports
    logic [17:0] a3_q;        // sequence number, half of the acknowledgement
    logic [17:0] a4_q;        // the other half, data offset and flags, window
    logic [16:0] a5_q;        // protocol, TCP length, MSS option: never both a payload and an option
    logic [19:0] b1_q;
    logic [17:0] b2_q;
    logic [19:0] hsum_q;      // pseudo-header and TCP header: fifteen halfwords at most
    logic [31:0] tot_q;       // and payload
    logic [16:0] tf_q;        // folded once
    logic [15:0] tcp_csum_q;
    logic [17:0] i2_q;        // IP: last address halfword, identification, payload length
    logic [18:0] isum_q;      // the nine IP header halfwords, three of them fixed
    logic [16:0] if_q;        // folded once
    logic [15:0] ip_csum_q;

    assign tcp_hl   = r.with_mss ? 6'd24 : 6'd20;
    assign keep_eff = s_pl_tlast ? s_pl_tkeep : 8'hFF;

    always_ff @(posedge clock) begin
        if (sreset) begin
            pv1 <= 1'b0;
            pv2 <= 1'b0;
        end
        else begin
            pv1 <= pl_accept;
            pv2 <= pv1;
        end
    end

    always_ff @(posedge clock) begin
        // Payload
        p01_q <= pair_sum(s_pl_tdata, keep_eff, 0);
        p23_q <= pair_sum(s_pl_tdata, keep_eff, 1);
        bs_q  <= 18'(p01_q) + 18'(p23_q);
        if (take) begin
            acc_q <= '0;
        end
        else if (pv2) begin
            acc_q <= acc_q + 32'(bs_q);
        end

        // TCP: pseudo-header and header, the checksum field zero
        a1_q <= 18'(r.src_ip[31:16]) + 18'(r.src_ip[15:0]) + 18'(r.dst_ip[31:16]);
        a2_q <= 18'(r.dst_ip[15:0]) + 18'(r.src_port) + 18'(r.dst_port);
        a3_q <= 18'(r.seq[31:16]) + 18'(r.seq[15:0]) + 18'(r.ack[31:16]);
        a4_q <= 18'(r.ack[15:0]) + 18'({tcp_hl[5:2], 4'h0, r.flags}) + 18'(r.window);
        a5_q <= 17'(r.pl_len) + 17'(r.with_mss ? 16'd24 + 16'd6 + MSS_KIND : 16'd20 + 16'd6)
              + 17'(r.with_mss ? r.mss : 16'h0);
        b1_q <= 20'(a1_q) + 20'(a2_q) + 20'(a3_q);
        b2_q <= a4_q + 18'(a5_q);
        hsum_q     <= b1_q + 20'(b2_q);
        tot_q      <= 32'(hsum_q) + acc_q;
        tf_q       <= 17'(tot_q[15:0]) + 17'(tot_q[31:16]);
        tcp_csum_q <= ~(tf_q[15:0] + 16'(tf_q[16]));

        // IPv4 header, the checksum field zero
        i2_q      <= 18'(r.dst_ip[15:0]) + 18'(r.ip_id) + 18'(r.pl_len);
        isum_q    <= 19'(a1_q) + 19'(i2_q) + 19'(16'(IP_CONST + 16'd20 + 16'(tcp_hl)));
        if_q      <= 17'(isum_q[15:0]) + 17'(isum_q[18:16]);
        ip_csum_q <= ~(if_q[15:0] + 16'(if_q[16]));
    end

    //-------------------------------------------
    // Staging buffer and descriptor FIFO
    //-------------------------------------------
    logic [63:0] stg_m_tdata;
    logic [7:0]  stg_m_tkeep;
    logic        stg_m_tvalid;
    logic        stg_m_tlast;
    logic        stg_m_tready;
    desc_t       d_in;
    desc_t       d;           // the segment at the head: the frame under way
    logic        desc_empty;
    logic        desc_pop;

    axi_stream_packet_fifo #(
        .DATA_WIDTH   (64),
        .KEEP_WIDTH   (8),
        .LOG2_DEPTH   (LOG2_DEPTH),
        .LOG2_FRAMES  (LOG2_FRAMES),
        .INFO_WIDTH   (1),
        .DROP_ON_FULL (0)
    ) staging (
        .clock        (clock),
        .sreset       (sreset),
        .s_axi_tdata  (s_pl_tdata),
        .s_axi_tkeep  (s_pl_tkeep),
        .s_axi_tuser  (1'b0),
        .s_axi_tvalid (s_pl_tvalid && st == S_PAYLOAD),
        .s_axi_tlast  (s_pl_tlast),
        .s_axi_tready (stg_tready),
        .s_info       (1'b0),
        .m_axi_tdata  (stg_m_tdata),
        .m_axi_tkeep  (stg_m_tkeep),
        .m_axi_tvalid (stg_m_tvalid),
        .m_axi_tlast  (stg_m_tlast),
        .m_axi_tready (stg_m_tready),
        .m_info       (),
        .m_length     (),
        .level        (),
        .frames       ()
    );

    always_comb begin
        d_in          = r;
        d_in.ip_csum  = ip_csum_q;
        d_in.tcp_csum = tcp_csum_q;
    end

    logic [$bits(desc_t)-1:0] d_bits;

    sclkfifolut #(
        .LOG2_FIFO_DEPTH (LOG2_FRAMES),
        .FIFO_WIDTH      ($bits(desc_t)),
        .OUTPUT_REG      (0)
    ) descriptors (
        .clk    (clock),
        .srst   (sreset),
        .level  (),
        .ren    (desc_pop),
        .rdata  (d_bits),
        .rempty (desc_empty),
        .wen    (push),
        .wdata  (d_in),
        .wfull  (desc_full)
    );

    assign d = desc_t'(d_bits);

    //================================================================
    // Emitter
    //================================================================
    typedef enum logic [1:0] {E_IDLE, E_HEADER, E_TAIL, E_PAYLOAD} emit_t;

    emit_t        em;
    logic [2:0]   hcnt;        // header beat index, 0..5
    logic         tail2;       // the second beat of a header that carries the MSS option
    logic         pfirst_q;    // the payload beat presented is the first
    logic         m_accept;
    logic [5:0]   d_tcp_hl;
    logic [15:0]  d_ip_len;
    logic [463:0] hdr_vec;     // header bytes 0..57, the option included
    logic [63:0]  hdr_beats [8];
    logic [63:0]  pad_tdata;   // the payload, six lanes up
    logic [7:0]   pad_tkeep;
    logic         pad_tvalid;
    logic         pad_tlast;
    logic         pad_tready;

    assign d_tcp_hl = d.with_mss ? 6'd24 : 6'd20;
    assign d_ip_len = 16'd20 + 16'(d_tcp_hl) + d.pl_len;

    assign hdr_vec = {d.dst_mac, d.src_mac, 16'h0800,
                      IP_VER_LEN, d_ip_len, d.ip_id, IP_FLAGS,
                      IP_TTL_PROT, d.ip_csum, d.src_ip, d.dst_ip,
                      d.src_port, d.dst_port, d.seq, d.ack,
                      d_tcp_hl[5:2], 4'h0, d.flags, d.window, d.tcp_csum, 16'h0000,
                      MSS_KIND, d.mss};

    for (genvar b = 0; b < 7; b++) begin : gen_hdr_beat
        assign hdr_beats[b] = to_lanes(hdr_vec[463 - 64*b -: 64]);
    end

    assign hdr_beats[7] = to_lanes({hdr_vec[15:0], 48'h0});

    // Six lanes of zeros ahead of the payload, where the header ends
    axi_stream_head_pad #(
        .DATA_WIDTH (64),
        .KEEP_WIDTH (8),
        .USER_WIDTH (1)
    ) pad (
        .clock        (clock),
        .sreset       (sreset),
        .s_offset     (3'd6),
        .s_axi_tdata  (stg_m_tdata),
        .s_axi_tkeep  (stg_m_tkeep),
        .s_axi_tuser  (1'b0),
        .s_axi_tvalid (stg_m_tvalid),
        .s_axi_tlast  (stg_m_tlast),
        .s_axi_tready (stg_m_tready),
        .m_axi_tdata  (pad_tdata),
        .m_axi_tkeep  (pad_tkeep),
        .m_axi_tuser  (),
        .m_axi_tvalid (pad_tvalid),
        .m_axi_tlast  (pad_tlast),
        .m_axi_tready (pad_tready)
    );

    assign pad_tready = em == E_PAYLOAD && m_axi_tready;
    assign m_accept   = m_axi_tvalid && m_axi_tready;
    assign desc_pop   = m_accept && m_axi_tlast;

    always_comb begin
        m_axi_tuser = 1'b0;
        case (em)
            E_HEADER: begin
                m_axi_tvalid = 1'b1;
                m_axi_tdata  = hdr_beats[hcnt];
                m_axi_tkeep  = 8'hFF;
                m_axi_tlast  = 1'b0;
            end
            E_TAIL: begin
                // Bytes 48 to 53, or to 57 over two beats with the option
                m_axi_tvalid = 1'b1;
                m_axi_tdata  = tail2 ? hdr_beats[7] : hdr_beats[6];
                m_axi_tkeep  = tail2 ? 8'h03 : (d.with_mss ? 8'hFF : 8'h3F);
                m_axi_tlast  = tail2 || !d.with_mss;
            end
            E_PAYLOAD: begin
                m_axi_tvalid = pad_tvalid;
                m_axi_tdata  = pad_tdata;
                m_axi_tkeep  = pad_tkeep;
                m_axi_tlast  = pad_tlast;
                if (pfirst_q) begin
                    m_axi_tdata[47:0] = hdr_beats[6][47:0];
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
            em    <= E_IDLE;
            hcnt  <= '0;
            tail2 <= 1'b0;
        end
        else begin
            case (em)
                E_IDLE: begin
                    hcnt  <= '0;
                    tail2 <= 1'b0;
                    if (!desc_empty) begin
                        em <= E_HEADER;
                    end
                end
                E_HEADER: begin
                    if (m_accept) begin
                        hcnt <= hcnt + 3'd1;
                        if (hcnt == 3'd5 && d.has_pl) begin
                            em <= E_PAYLOAD;
                        end
                        else if (hcnt == 3'd5) begin
                            em <= E_TAIL;
                        end
                    end
                end
                E_TAIL: begin
                    if (m_accept) begin
                        tail2 <= 1'b1;
                        if (m_axi_tlast) begin
                            em <= E_IDLE;
                        end
                    end
                end
                default: begin // E_PAYLOAD
                    if (m_accept && m_axi_tlast) begin
                        em <= E_IDLE;
                    end
                end
            endcase
        end
    end

    always_ff @(posedge clock) begin
        if (em == E_HEADER) begin
            pfirst_q <= 1'b1;
        end
        else if (m_accept) begin
            pfirst_q <= 1'b0;
        end
    end

endmodule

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
// Title         : AXI Stream ICMP Echo Responder, 64-bit stream
//-----------------------------------------------------------------------------
// Description: axi_stream_icmp_echo on a 64-bit stream, for 10G
// Ethernet: answers ICMP echo requests, eight bytes a beat. Byte n of a
// frame is in beat n / 8, lane n % 8, lane 0 in the low bits; tkeep is
// read on the last beat only, where the lanes held start from lane 0,
// and every other beat is full.
//
// The rules are those of axi_stream_icmp_echo. The ICMP message comes
// from the IPv4 parser and its demux, cut at total_length, with the
// side-bands sampled on its first beat. It is consumed and ignored
// when it is not an echo request (type 8 code 0), was sent to another
// destination than local_ip, broadcast included, is shorter than the
// 8-byte echo header, does not fit the buffer, carries tuser on any
// beat, or does not hold exactly s_length bytes.
//
// The whole message is stored, a beat a word, in a RAM of
// 2**LOG2_DEPTH beats. The reply is one Ethernet frame of 34 +
// s_length bytes: the MAC and IP headers built from the side-bands
// (TTL 64, DF set, a fresh header checksum), then the message with
// type 0 and its checksum adjusted per RFC 1624. The 34 header bytes
// fill four beats and two lanes, so the message leaves shifted up by
// two lanes:
//
//   beats 0..3: header bytes 0..31
//   beat 4:     header bytes 32..33, message bytes 0..5
//   beat 4 + j: message bytes 8j - 2 .. 8j + 5
//
// and a message whose last beat holds seven or eight bytes ends in a
// beat of one or two lanes more. The input holds tready low while a
// reply drains. The reply checksums run through a register per adder
// from the sampled fields, so a reply never starts within two cycles of
// its request's first beat.

`timescale 1 ns / 100 ps

module axi_stream_icmp_echo_64b #(
    parameter int LOG2_DEPTH = 8  // message buffer in beats, log2, at most 13 (rx_beat width)
)(
    input logic         clock,
    input logic         sreset,

    // Endpoint identity, sampled with each frame's first beat
    input logic [47:0]  local_mac,
    input logic [31:0]  local_ip,

    // AXI Stream input, ICMP messages from the IPv4 demux, side-bands
    // stable per frame
    input logic [63:0]  s_axi_tdata,
    input logic [7:0]   s_axi_tkeep,
    input logic         s_axi_tuser,
    input logic         s_axi_tvalid,
    input logic         s_axi_tlast,
    output logic        s_axi_tready,
    input logic [31:0]  s_src_ip,
    input logic [31:0]  s_dst_ip,
    input logic [15:0]  s_length,
    input logic [47:0]  s_src_mac,

    // AXI Stream output, complete Ethernet echo reply frames
    output logic [63:0] m_axi_tdata,
    output logic [7:0]  m_axi_tkeep,
    output logic        m_axi_tuser,
    output logic        m_axi_tvalid,
    output logic        m_axi_tlast,
    input logic         m_axi_tready
);

    localparam int DEPTH = 2**LOG2_DEPTH;

    // One encoding of the fixed reply IP header halfwords: the
    // checksum sum and the header image below must never diverge
    localparam logic [15:0] IP_VER_LEN  = 16'h4500;      // version 4, IHL 5, TOS 0
    localparam logic [15:0] IP_FLAGS    = 16'h4000;      // DF set, offset 0
    localparam logic [15:0] IP_TTL_PROT = {8'd64, 8'd1}; // TTL 64, protocol ICMP

    // The bytes of a 64-bit word, the first in lane 0
    function automatic logic [63:0] to_lanes(input logic [63:0] word);
        for (int l = 0; l < 8; l++)
            to_lanes[8*l +: 8] = word[63 - 8*l -: 8];
    endfunction

    typedef enum logic [1:0] {RECEIVE, HDR, DATA} state_t; // frame phase

    state_t               state;
    logic [12:0]          rx_beat;     // request beat index
    logic [1:0]           tx_cnt;      // reply header beat index, 0..3
    logic [13:0]          data_idx;    // reply message beat index, one past the last included
    logic                 s_accept;    // input beat accepted this cycle
    logic                 m_accept;    // output beat accepted this cycle
    logic                 first_drop;  // live mismatch on the first beat
    logic [15:0]          len_m1;      // s_length - 1, live
    logic [12:0]          len_beat;    // index of the last beat s_length calls for
    logic [2:0]           len_lane;    // last lane held in it
    logic [7:0]           len_keep;    // the lanes of the last beat s_length calls for
    logic                 frame_ok;    // whole-frame verdict on the closing beat
    logic                 drop_q;      // sticky drop decision
    logic [15:0]          len_q;       // sampled s_length
    logic [31:0]          src_ip_q;    // sampled requester IP
    logic [47:0]          dst_mac_q;   // sampled requester MAC
    logic [47:0]          my_mac_q;    // identity sample of the frame start
    logic [31:0]          my_ip_q;     // identity sample of the frame start
    logic [15:0]          csum_q;      // request ICMP checksum, echoed adjusted
    logic [63:0]          ram [0:DEPTH-1]; // message store, a beat a word
    logic [63:0]          ram_q;       // registered RAM read
    logic [63:0]          msg_word;    // the word at data_idx, type and checksum replaced in the first
    logic [15:0]          carry_q;     // the two top lanes of the previous reply beat
    logic [1:0]           age;         // cycles since the first beat, saturating at 2
    logic                 settled;     // the reply can start: its checksums will be there
    logic [15:0]          total_q;     // reply IP total_length, 20 + len_q
    logic [13:0]          last_idx_q;  // index of the last message beat
    logic                 extra_q;     // that beat holds 7 or 8 bytes: a beat more follows
    logic [7:0]           last_keep_q; // lanes of the last reply beat
    logic [16:0]          my_sum_q;    // local IP halfwords summed
    logic [16:0]          src_sum_q;   // requester IP halfwords summed
    logic [16:0]          fix_sum_q;   // total_q plus the constant header halfwords
    logic [17:0]          ip_sum_q;    // the two IP address sums
    logic [18:0]          hdr_sum_q;   // all eight header halfwords summed
    logic [16:0]          ip_fold_q;   // hdr_sum_q folded to 16 bits once
    logic [15:0]          ip_csum_q;   // reply IP header checksum
    logic [16:0]          inc_sum_q;   // RFC 1624 incremental accumulator
    logic [15:0]          icmp_csum_q; // adjusted reply ICMP checksum
    logic [271:0]         hdr_vec;     // 34-byte reply header image
    logic [63:0]          hdr_beats[4];// the header beats, by lane
    logic [15:0]          hdr_carry;   // header bytes 32..33, lanes 0..1 of the fifth beat
    logic [63:0]          hdr_beat;    // the header beat at tx_cnt
    logic [63:0]          msg_beat;    // a message beat, two lanes up
    logic [15:0]          msg_carry;   // the two lanes it leaves to the next
    logic                 on_last;     // the reply beat presented is the last
    logic                 on_extra;    // it only holds the lanes carried over

    //-------------------------------------------
    // Handshake: receive stalls while the reply
    // drains, the reply follows its consumer
    //-------------------------------------------
    assign s_axi_tready = state == RECEIVE;
    assign s_accept     = s_axi_tvalid && s_axi_tready;
    assign m_accept     = m_axi_tvalid && m_axi_tready;

    //-------------------------------------------
    // On-the-fly validation of the request
    //-------------------------------------------
    // local_ip is being sampled this very beat, so the broadcast test
    // reads the live input, the same value
    assign first_drop = s_axi_tdata[7:0] != 8'h08
                     || s_axi_tdata[15:8] != 8'h00
                     || s_dst_ip != local_ip
                     || s_length < 16'd8
                     || 32'(s_length) > 32'(8 * DEPTH);

    assign len_m1   = s_length - 16'd1;
    assign len_beat = len_m1[15:3];
    assign len_lane = len_m1[2:0];

    always_comb begin
        for (int l = 0; l < 8; l++)
            len_keep[l] = l <= 32'(len_lane);
    end

    // The whole verdict on the closing beat: nothing dropped so far or
    // live, no tuser, and exactly the announced length, to the lane.
    // The live s_length, stable to the last beat, not len_q: on a
    // single-beat frame len_q is being sampled this very edge
    assign frame_ok = !drop_q && !(rx_beat == '0 && first_drop) && !s_axi_tuser
                   && rx_beat == len_beat && s_axi_tkeep == len_keep;

    //-------------------------------------------
    // Reply checksums and lengths, a register per
    // adder, from the sampled fields: they hold
    // still from the first request beat to the
    // end of the reply
    //-------------------------------------------

    // The three constant halfwords, summed once from the same
    // encodings the header image uses
    localparam logic [15:0] IP_CONST_SUM = IP_VER_LEN + IP_FLAGS + IP_TTL_PROT;

    logic [15:0] len_q_m1;

    assign len_q_m1 = len_q - 16'd1;

    always_ff @(posedge clock) begin
        // Stage 1, from the sampled fields
        total_q     <= 16'd20 + len_q;
        last_idx_q  <= {1'b0, len_q_m1[15:3]};
        extra_q     <= len_q_m1[2:0] >= 3'd6;
        // Two header lanes ahead of the message: its last beat fills
        // two lanes more, or leaves one or two bytes to a beat of their own
        for (int l = 0; l < 8; l++) begin
            last_keep_q[l] <= l <= 32'(3'(len_q_m1[2:0] + 3'd2));
        end
        my_sum_q    <= 17'(my_ip_q[31:16]) + 17'(my_ip_q[15:0]);
        src_sum_q   <= 17'(src_ip_q[31:16]) + 17'(src_ip_q[15:0]);
        // Stage 2
        fix_sum_q   <= 17'(total_q) + 17'(IP_CONST_SUM);
        ip_sum_q    <= 18'(my_sum_q) + 18'(src_sum_q);
        // Stage 3, 4, 5: the full sum, its fold, and the end-around carry
        hdr_sum_q   <= 19'(fix_sum_q) + 19'(ip_sum_q);
        ip_fold_q   <= 17'(hdr_sum_q[15:0]) + 17'(hdr_sum_q[18:16]);
        ip_csum_q   <= ~(16'(ip_fold_q[15:0]) + 16'(ip_fold_q[16]));

        // Type 8 -> 0 is the only change: HC' = ~(~HC + ~0x0800). The
        // concatenation, not a 17-bit cast: 17'(~csum_q) would invert
        // the zero-extended value, set bit 16 and flip the end-around
        // carry
        inc_sum_q   <= {1'b0, ~csum_q} + 17'h0F7FF;
        icmp_csum_q <= ~(16'(inc_sum_q[15:0]) + 16'(inc_sum_q[16]));
    end

    // The deepest register, ip_csum_q, follows the request's first beat
    // by five cycles and leaves in the fourth reply beat, three cycles
    // at least after the first: the reply may start once two cycles
    // have gone by, which only a request of a single beat has to wait
    // for. total_q, in the third beat, and the message checksum, in the
    // fifth, are ready sooner than that.
    always_ff @(posedge clock) begin
        if (s_accept && rx_beat == '0) begin
            age <= '0;
        end
        else if (!settled) begin
            age <= age + 2'd1;
        end
    end

    assign settled = age == 2'd2;

    //-------------------------------------------
    // The reply frame header, oldest byte in the
    // MSBs: Ethernet, then IPv4
    //-------------------------------------------
    assign hdr_vec = {dst_mac_q, my_mac_q, 16'h0800,
                      IP_VER_LEN, total_q, 16'h0000, IP_FLAGS,
                      IP_TTL_PROT, ip_csum_q, my_ip_q, src_ip_q};

    // Four whole beats, and two lanes carried into the fifth
    for (genvar b = 0; b < 4; b++) begin : gen_hdr_beat
        assign hdr_beats[b] = to_lanes(hdr_vec[271 - 64*b -: 64]);
    end

    assign hdr_carry = {hdr_vec[7:0], hdr_vec[15:8]};
    assign hdr_beat  = hdr_beats[tx_cnt];

    //-------------------------------------------
    // The message, two lanes up
    //-------------------------------------------
    // Type, code and checksum are lanes 0 to 3 of the first word
    assign msg_word = data_idx == '0
                      ? {ram_q[63:32], icmp_csum_q[7:0], icmp_csum_q[15:8], 16'h0000}
                      : ram_q;

    assign msg_beat  = {msg_word[47:0], carry_q};
    assign msg_carry = msg_word[63:48];

    assign on_extra = data_idx == last_idx_q + 14'd1;
    assign on_last  = on_extra || (data_idx == last_idx_q && !extra_q);

    always_comb begin
        m_axi_tkeep = on_last ? last_keep_q : 8'hFF;
        if (state == HDR) begin
            m_axi_tdata = hdr_beat;
            m_axi_tkeep = 8'hFF;
        end
        else if (on_extra) begin
            m_axi_tdata = {48'h0, carry_q};
        end
        else begin
            m_axi_tdata = msg_beat;
        end
    end

    assign m_axi_tvalid = state != RECEIVE && settled;
    assign m_axi_tlast  = state == DATA && on_last;
    assign m_axi_tuser  = 1'b0;

    //-------------------------------------------
    // Receive, decide, emit
    //-------------------------------------------
    always_ff @(posedge clock) begin
        if (sreset) begin
            state    <= RECEIVE;
            rx_beat  <= '0;
            tx_cnt   <= '0;
            data_idx <= '0;
            drop_q   <= 1'b0;
        end
        else begin
            case (state)
                RECEIVE: begin
                    if (s_accept) begin
                        rx_beat <= rx_beat + 13'd1;
                        if (rx_beat == '0) begin
                            len_q     <= s_length;
                            src_ip_q  <= s_src_ip;
                            dst_mac_q <= s_src_mac;
                            my_mac_q  <= local_mac;
                            my_ip_q   <= local_ip;
                            csum_q    <= {s_axi_tdata[23:16], s_axi_tdata[31:24]};
                            if (first_drop) begin
                                drop_q <= 1'b1;
                            end
                        end
                        if (s_axi_tuser) begin
                            drop_q <= 1'b1;
                        end
                        if (s_axi_tlast) begin
                            rx_beat <= '0;
                            drop_q  <= 1'b0;
                            if (frame_ok) begin
                                state    <= HDR;
                                tx_cnt   <= '0;
                                data_idx <= '0;
                            end
                        end
                    end
                end

                HDR: begin
                    if (m_accept) begin
                        if (tx_cnt == 2'd3) begin
                            state  <= DATA;
                            tx_cnt <= '0;
                        end
                        else begin
                            tx_cnt <= tx_cnt + 2'd1;
                        end
                    end
                end

                default: begin // DATA
                    if (m_accept) begin
                        if (on_last) begin
                            state    <= RECEIVE;
                            data_idx <= '0;
                        end
                        else begin
                            data_idx <= data_idx + 14'd1;
                        end
                    end
                end
            endcase
        end
    end

    // The two lanes that do not fit a reply beat lead the next one:
    // the end of the header first, then the top of each message word
    always_ff @(posedge clock) begin
        if (m_accept) begin
            if (state == HDR) begin
                carry_q <= hdr_carry;
            end
            else begin
                carry_q <= msg_carry;
            end
        end
    end

    //-------------------------------------------
    // Message store, prefetched so ram_q always
    // holds the word at data_idx when the DATA
    // phase reads it. No upper bound on the
    // write: a frame that runs past the buffer
    // wraps, but it is doomed (oversize
    // announcements drop on the first beat,
    // over-runs fail the length verdict) and no
    // write can land while a reply reads
    //-------------------------------------------
    always_ff @(posedge clock) begin
        if (s_accept) begin
            ram[rx_beat[LOG2_DEPTH-1:0]] <= s_axi_tdata;
        end
        ram_q <= ram[state == DATA && m_accept ? data_idx[LOG2_DEPTH-1:0] + LOG2_DEPTH'(1)
                                               : data_idx[LOG2_DEPTH-1:0]];
    end

endmodule

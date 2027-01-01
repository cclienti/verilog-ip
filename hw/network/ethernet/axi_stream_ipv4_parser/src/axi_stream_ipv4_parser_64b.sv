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
// Title         : AXI Stream IPv4 Parser, 64-bit stream
//-----------------------------------------------------------------------------
// Description: axi_stream_ipv4_parser on a 64-bit stream, for 10G
// Ethernet: strips the IPv4 header and decodes it for a second packet
// demux, eight bytes a beat. Byte n of a packet is in beat n / 8, lane
// n % 8, lane 0 in the low bits; tkeep is read on the last beat only,
// where the lanes held start from lane 0, and every other beat is full.
// The same holds for the payload on the output.
//
// The 20-byte header ends in the middle of the third beat:
//
//   beat 0: version/IHL, TOS, total_length (2..3), ID, flags/offset (6..7)
//   beat 1: TTL, protocol (9), header checksum, source IP (12..15)
//   beat 2: destination IP (16..19), payload 0..3
//
// so the payload is shifted down by four lanes: the four top lanes of a
// beat are held and leave as lanes 0 to 3 of the output beat built with
// the four low lanes of the next one.
//
// Validation, m_sel and the side-band are those of
// axi_stream_ipv4_parser: version/IHL 0x45, no fragment, a header
// checksum that verifies, a destination equal to local_ip or limited
// broadcast, no tuser in the header beats; anything else takes the
// discard code. The checksum is summed beat by beat and folded in a
// cycle of its own after the third beat, the input waiting, so the
// side-band is registered one cycle at least before the first payload
// beat and no adder sits between the input and m_sel.
//
// The payload is cut at total_length: the Ethernet padding behind it
// is consumed silently. When the input ends with payload bytes still
// among the lanes held, they leave in a beat of their own. A packet
// that ends before total_length is closed with tuser
// on its last beat; one with no payload byte, total_length of 20 or
// less or a tlast inside the header, emits nothing. tuser passes
// through on payload beats, the blind spot of the byte-wide parser
// included: one arriving on a padding beat comes after the payload
// left clean.

`timescale 1 ns / 100 ps

module axi_stream_ipv4_parser_64b #(
    parameter int NB_PROTOCOLS = 1,
    // Element i on bit slice [i*8 +: 8], matched to select code i
    parameter logic [NB_PROTOCOLS*8-1:0] PROTOCOLS = {8'h01},
    // Wide enough to hold NB_PROTOCOLS itself, the discard code
    localparam int SEL_W = $clog2(NB_PROTOCOLS + 1)
)(
    input logic                     clock,
    input logic                     sreset,

    // Endpoint identity, sampled once per packet with its first beat
    input logic [31:0]              local_ip,

    // AXI Stream input, IPv4 packets from the packet demux
    input logic [63:0]              s_axi_tdata,
    input logic [7:0]               s_axi_tkeep,
    input logic                     s_axi_tuser,
    input logic                     s_axi_tvalid,
    input logic                     s_axi_tlast,
    output logic                    s_axi_tready,

    // AXI Stream output, the payload, with the decoded header beside it
    output logic [63:0]             m_axi_tdata,
    output logic [7:0]              m_axi_tkeep,
    output logic                    m_axi_tuser,
    output logic                    m_axi_tvalid,
    output logic                    m_axi_tlast,
    input logic                     m_axi_tready,
    output logic [SEL_W-1:0]        m_sel,
    output logic [31:0]             m_src_ip,
    output logic [31:0]             m_dst_ip,
    output logic [7:0]              m_protocol,
    output logic [15:0]             m_length      // payload bytes
);

    typedef enum logic [2:0] {
        HDR0,    // first header beat
        HDR1,    // second header beat
        HDR2,    // end of the header, four payload bytes
        CHECK,   // checksum fold and side-band, the input waits
        PAYLOAD, // payload beats pass through, four lanes down
        TAIL,    // the input ended: the payload bytes left among the lanes held
        PAD      // padding behind total_length, consumed
    } state_t;

    state_t            state;
    logic              s_accept;      // input beat accepted this cycle
    logic [7:0]        lane_byte[8];  // the input beat's bytes, by lane
    logic [15:0]       halfword[4];   // the input beat's halfwords, first byte high
    logic [7:0]        keep_in;       // lanes of the input beat
    logic [2:0]        low_lanes;     // count of its four low lanes held, 0..4
    logic [2:0]        high_lanes;    // count of its four top lanes held, 0..4
    logic              beat_bad;      // live field mismatch on the current beat

    logic [31:0]       my_ip_q;       // identity sample of the packet start
    logic [15:0]       total_q;       // captured total_length
    logic              bad_q;         // sticky field mismatch or header tuser
    logic [7:0]        proto_q;       // captured protocol
    logic [31:0]       src_q;         // captured source IP
    logic [31:0]       dst_q;         // captured destination IP
    logic [19:0]       sum_q;         // sum of the header halfwords so far
    logic [16:0]       fold1;         // first fold of the whole sum
    logic [15:0]       fold2;         // ones-complement sum of the header
    logic              frame_good;    // routable header verdict, in CHECK
    logic [SEL_W-1:0]  type_sel;      // matched protocol index or discard

    logic [15:0]       remain_q;      // payload bytes not yet sent
    logic [31:0]       hold;          // the four top lanes of the previous beat
    logic [2:0]        hold_lanes;    // count of them held, 0..4
    logic              hold_user;     // tuser of the beat they came with
    logic              in_done;       // that beat was the last of the input packet
    logic [7:0]        remain_keep;   // the lanes remain_q bytes fill, all of them from 8 up
    logic              ends_here;     // the payload ends in the beat being built
    logic              cut_short;     // the input ends before it can fill that beat
    logic [63:0]       pay_data;      // payload beat, four lanes down

    always_comb begin
        for (int l = 0; l < 8; l++)
            lane_byte[l] = s_axi_tdata[8*l +: 8];
        for (int h = 0; h < 4; h++)
            halfword[h] = {s_axi_tdata[16*h +: 8], s_axi_tdata[16*h + 8 +: 8]};
    end

    assign keep_in = s_axi_tlast ? s_axi_tkeep : 8'hFF;

    always_comb begin
        low_lanes  = 3'd0;
        high_lanes = 3'd0;
        for (int l = 0; l < 4; l++) begin
            if (keep_in[l])     low_lanes  = 3'(l + 1);
            if (keep_in[4 + l]) high_lanes = 3'(l + 1);
        end
    end

    always_comb begin
        for (int l = 0; l < 8; l++)
            remain_keep[l] = remain_q > 16'(l);
    end

    //-------------------------------------------
    // Handshake
    //-------------------------------------------
    always_comb begin
        case (state)
            CHECK:   s_axi_tready = 1'b0;
            PAYLOAD: s_axi_tready = m_axi_tready;
            TAIL:    s_axi_tready = 1'b0;
            default: s_axi_tready = 1'b1;
        endcase
    end

    assign s_accept = s_axi_tvalid && s_axi_tready;

    // In PAYLOAD the input has not ended: the four lanes held are all
    // there, and a beat is built with each input beat, padding or not.
    // The payload ends in it with eight bytes or fewer to go; the input
    // fails it when it ends without the lanes that takes.
    assign ends_here = remain_q <= 16'd8;
    assign cut_short = s_axi_tlast && (ends_here ? remain_q > 16'(4 + 32'(low_lanes))
                                                 : !keep_in[3]);
    assign pay_data  = {s_axi_tdata[31:0], hold};

    always_comb begin
        if (state == TAIL) begin
            // The bytes held close the packet; too few of them, when
            // the input ended there, and it is closed with tuser
            m_axi_tvalid = 1'b1;
            m_axi_tdata  = {32'h0, hold};
            m_axi_tkeep  = remain_keep;
            m_axi_tlast  = 1'b1;
            m_axi_tuser  = hold_user || remain_q > 16'(hold_lanes);
        end
        else begin
            m_axi_tvalid = state == PAYLOAD && s_axi_tvalid;
            m_axi_tdata  = pay_data;
            m_axi_tkeep  = remain_keep;
            m_axi_tlast  = ends_here || cut_short;
            m_axi_tuser  = s_axi_tuser || cut_short;
        end
    end

    //-------------------------------------------
    // On-the-fly validation of the header
    //-------------------------------------------
    always_comb begin
        case (state)
            // Version/IHL; MF or a fragment offset: only DF may be set
            HDR0:    beat_bad = lane_byte[0] != 8'h45
                                || (lane_byte[6] & 8'h3F) != 8'h00
                                || lane_byte[7] != 8'h00;
            default: beat_bad = 1'b0;
        endcase
    end

    // Ones-complement sum of the ten header halfwords, four with each
    // of the first two beats and two with the third: a valid header
    // sums to 0xFFFF once folded, checksum field included
    assign fold1 = 17'(sum_q[15:0]) + 17'(sum_q[19:16]);
    assign fold2 = 16'(fold1[15:0]) + 16'(fold1[16]);

    assign frame_good = !bad_q && fold2 == 16'hFFFF
                        && (dst_q == my_ip_q || dst_q == 32'hFFFF_FFFF);

    //-------------------------------------------
    // Protocol decode
    //-------------------------------------------
    // Downward so the lowest matching index wins on duplicate entries
    always_comb begin
        type_sel = SEL_W'(NB_PROTOCOLS);
        for (int i = NB_PROTOCOLS - 1; i >= 0; i--) begin
            if (proto_q == PROTOCOLS[i*8 +: 8]) begin
                type_sel = SEL_W'(i);
            end
        end
    end

    //-------------------------------------------
    // Packet phases and captures
    //-------------------------------------------
    always_ff @(posedge clock) begin
        if (sreset) begin
            state <= HDR0;
        end
        else begin
            case (state)
                HDR0: begin
                    if (s_accept) begin
                        my_ip_q <= local_ip;
                        total_q <= {lane_byte[2], lane_byte[3]};
                        bad_q   <= beat_bad || s_axi_tuser;
                        sum_q   <= 20'(halfword[0]) + 20'(halfword[1])
                                   + 20'(halfword[2]) + 20'(halfword[3]);
                        if (!s_axi_tlast) begin
                            state <= HDR1;
                        end
                    end
                end

                HDR1: begin
                    if (s_accept) begin
                        proto_q  <= lane_byte[1];
                        src_q    <= {lane_byte[4], lane_byte[5], lane_byte[6], lane_byte[7]};
                        remain_q <= total_q - 16'd20;
                        bad_q    <= bad_q || s_axi_tuser;
                        sum_q    <= sum_q + 20'(halfword[0]) + 20'(halfword[1])
                                    + 20'(halfword[2]) + 20'(halfword[3]);
                        if (s_axi_tlast) begin
                            state <= HDR0;
                        end
                        else begin
                            state <= HDR2;
                        end
                    end
                end

                HDR2: begin
                    if (s_accept) begin
                        dst_q      <= {lane_byte[0], lane_byte[1], lane_byte[2], lane_byte[3]};
                        bad_q      <= bad_q || s_axi_tuser;
                        sum_q      <= sum_q + 20'(halfword[0]) + 20'(halfword[1]);
                        hold       <= s_axi_tdata[63:32];
                        hold_lanes <= high_lanes;
                        hold_user  <= s_axi_tuser;
                        in_done    <= s_axi_tlast;
                        // Ending with the header or inside it: swallowed
                        if (s_axi_tlast && !keep_in[4]) begin
                            state <= HDR0;
                        end
                        else begin
                            state <= CHECK;
                        end
                    end
                end

                CHECK: begin
                    m_sel      <= frame_good ? type_sel : SEL_W'(NB_PROTOCOLS);
                    m_src_ip   <= src_q;
                    m_dst_ip   <= dst_q;
                    m_protocol <= proto_q;
                    m_length   <= remain_q;
                    if (total_q <= 16'd20) begin
                        // No payload byte to route: swallow the padding
                        if (in_done) begin
                            state <= HDR0;
                        end
                        else begin
                            state <= PAD;
                        end
                    end
                    else if (in_done) begin
                        state <= TAIL;
                    end
                    else begin
                        state <= PAYLOAD;
                    end
                end

                PAYLOAD: begin
                    if (s_accept) begin
                        hold       <= s_axi_tdata[63:32];
                        hold_lanes <= high_lanes;
                        hold_user  <= s_axi_tuser;
                        in_done    <= s_axi_tlast;
                        remain_q   <= remain_q - 16'd8;
                        if (ends_here || cut_short) begin
                            if (s_axi_tlast) begin
                                state <= HDR0;
                            end
                            else begin
                                state <= PAD;
                            end
                        end
                        else if (s_axi_tlast) begin
                            // What remains is held, or never came
                            state <= TAIL;
                        end
                    end
                end

                TAIL: begin
                    if (m_axi_tready) begin
                        if (in_done) begin
                            state <= HDR0;
                        end
                        else begin
                            state <= PAD;
                        end
                    end
                end

                default: begin // PAD
                    if (s_accept && s_axi_tlast) begin
                        state <= HDR0;
                    end
                end
            endcase
        end
    end

endmodule

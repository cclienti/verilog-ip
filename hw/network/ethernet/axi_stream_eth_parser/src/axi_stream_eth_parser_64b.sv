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
// Title         : AXI Stream Ethernet Parser, 64-bit stream
//-----------------------------------------------------------------------------
// Description: axi_stream_eth_parser on a 64-bit stream, for 10G
// Ethernet: strips the 14-byte Ethernet header and decodes it for the
// packet demux downstream, eight bytes a beat. Byte n of a frame is in
// beat n / 8, lane n % 8, lane 0 in the low bits; tkeep is read on the
// last beat only, where the lanes held start from lane 0, and every
// other beat is full. The same holds for the payload on the output: its
// byte n is in beat n / 8, lane n % 8.
//
// The header ends in the middle of the second beat:
//
//   beat 0: destination MAC (bytes 0..5), source MAC high (6..7)
//   beat 1: source MAC low (8..11), EtherType (12..13), payload 0..1
//
// so the payload is shifted down by six lanes. The two top lanes of a
// beat are held and leave as lanes 0 and 1 of the output beat built
// with the six low lanes of the next one. An input frame whose last
// beat holds seven or eight bytes leaves one or two of them behind:
// they follow in a last beat of their own, the input waiting one cycle.
//
// The side-band outputs, m_sel and the filter rules are those of
// axi_stream_eth_parser: registered with the second beat, before the
// first payload beat, and stable to the last. m_length is s_length
// minus the header, in bytes. A frame without a payload byte, tlast in
// the header included, is consumed and nothing is emitted. tuser
// passes through on payload beats, the one of the last input beat on
// the beat that follows it when there is one.

`timescale 1 ns / 100 ps

module axi_stream_eth_parser_64b #(
    parameter int NB_ETHERTYPES = 2,
    // Element i on bit slice [i*16 +: 16], matched to select code i
    parameter logic [NB_ETHERTYPES*16-1:0] ETHERTYPES = {16'h0806, 16'h0800},
    parameter int LENGTH_WIDTH = 15,
    // Widen the broadcast accept to any group address (I/G bit)
    parameter bit ACCEPT_MULTICAST = 0,
    // Wide enough to hold NB_ETHERTYPES itself, the discard code
    localparam int SEL_W = $clog2(NB_ETHERTYPES + 1)
)(
    input logic                     clock,
    input logic                     sreset,

    // Endpoint identity, sampled once per frame with the second beat
    input logic [47:0]              local_mac,
    input logic                     promiscuous,

    // AXI Stream input, whole frames from the destination MAC on
    input logic [63:0]              s_axi_tdata,
    input logic [7:0]               s_axi_tkeep,
    input logic                     s_axi_tuser,
    input logic                     s_axi_tvalid,
    input logic                     s_axi_tlast,
    output logic                    s_axi_tready,
    input logic [LENGTH_WIDTH-1:0]  s_length,     // frame bytes, sampled on the first beat

    // AXI Stream output, the payload, with the decoded header beside it
    output logic [63:0]             m_axi_tdata,
    output logic [7:0]              m_axi_tkeep,
    output logic                    m_axi_tuser,
    output logic                    m_axi_tvalid,
    output logic                    m_axi_tlast,
    input logic                     m_axi_tready,
    output logic [SEL_W-1:0]        m_sel,
    output logic [47:0]             m_dst_mac,
    output logic [47:0]             m_src_mac,
    output logic [15:0]             m_ethertype,
    output logic [LENGTH_WIDTH-1:0] m_length      // payload bytes
);

    localparam int HDR_BYTES = 14;

    typedef enum logic [1:0] {
        HDR0,    // first beat: destination MAC, start of the source MAC
        HDR1,    // second beat: end of the header, two payload bytes
        PAYLOAD, // payload beats pass through, six lanes down
        FLUSH    // the one or two bytes a long last beat left behind
    } state_t;

    state_t                  state;
    logic                    s_accept;      // input beat accepted this cycle
    logic [7:0]              lane_byte[8];  // the input beat's bytes, by lane
    logic [7:0]              keep_in;       // lanes of the input beat
    logic                    left_behind;   // a last beat with bytes in its two top lanes
    logic [63:0]             pay_data;      // payload beat, six lanes down
    logic [7:0]              pay_keep;
    logic [15:0]             hold;          // the two top lanes of the previous beat
    logic [1:0]              hold_keep;     // the lanes of them held, for FLUSH
    logic                    hold_user;     // tuser of the last input beat, for FLUSH
    logic [63:0]             head_q;        // first beat: destination MAC, source MAC high
    logic [LENGTH_WIDTH-1:0] len_q;         // s_length sampled on the first beat
    logic [47:0]             cur_dst;       // destination MAC
    logic [47:0]             cur_src;       // source MAC, live on the second beat
    logic [15:0]             cur_ethertype; // EtherType, live on the second beat
    logic [SEL_W-1:0]        type_sel;      // matched EtherType index or discard
    logic                    da_ok;         // destination filter verdict

    always_comb begin
        for (int l = 0; l < 8; l++)
            lane_byte[l] = s_axi_tdata[8*l +: 8];
    end

    assign keep_in     = s_axi_tlast ? s_axi_tkeep : 8'hFF;
    assign left_behind = s_axi_tlast && s_axi_tkeep[6];

    //-------------------------------------------
    // Handshake: the header is consumed at full
    // rate, the payload passes through
    //-------------------------------------------
    always_comb begin
        case (state)
            PAYLOAD: s_axi_tready = m_axi_tready;
            FLUSH:   s_axi_tready = 1'b0;
            default: s_axi_tready = 1'b1;
        endcase
    end

    assign s_accept = s_axi_tvalid && s_axi_tready;

    // The two lanes held, then the six low lanes of the input beat
    assign pay_data = {s_axi_tdata[47:0], hold};
    assign pay_keep = {keep_in[5:0], 2'b11};

    always_comb begin
        if (state == FLUSH) begin
            m_axi_tvalid = 1'b1;
            m_axi_tdata  = {48'h0, hold};
            m_axi_tkeep  = {6'h00, hold_keep};
            m_axi_tlast  = 1'b1;
            m_axi_tuser  = hold_user;
        end
        else begin
            m_axi_tvalid = state == PAYLOAD && s_axi_tvalid;
            m_axi_tdata  = pay_data;
            m_axi_tkeep  = pay_keep;
            m_axi_tlast  = s_axi_tlast && !left_behind;
            m_axi_tuser  = s_axi_tuser;
        end
    end

    //-------------------------------------------
    // Frame phase and the lanes held
    //-------------------------------------------
    always_ff @(posedge clock) begin
        if (sreset) begin
            state <= HDR0;
        end
        else if (state == FLUSH) begin
            if (m_axi_tready) begin
                state <= HDR0;
            end
        end
        else if (s_accept) begin
            if (s_axi_tlast) begin
                // Bytes in the two top lanes are payload still to send,
                // from the second beat on
                if (left_behind && state != HDR0) begin
                    state <= FLUSH;
                end
                else begin
                    state <= HDR0;
                end
            end
            else if (state == HDR0) begin
                state <= HDR1;
            end
            else begin
                state <= PAYLOAD;
            end
        end
    end

    always_ff @(posedge clock) begin
        if (s_accept) begin
            hold      <= s_axi_tdata[63:48];
            hold_keep <= keep_in[7:6];
            hold_user <= s_axi_tuser;
            if (state == HDR0) begin
                head_q <= s_axi_tdata;
                len_q  <= s_length;
            end
        end
    end

    //-------------------------------------------
    // Header fields, first byte in the MSBs
    //-------------------------------------------
    assign cur_dst       = {head_q[7:0], head_q[15:8], head_q[23:16],
                            head_q[31:24], head_q[39:32], head_q[47:40]};
    assign cur_src       = {head_q[55:48], head_q[63:56], lane_byte[0],
                            lane_byte[1], lane_byte[2], lane_byte[3]};
    assign cur_ethertype = {lane_byte[4], lane_byte[5]};

    //-------------------------------------------
    // Select decode and side-band registers
    //-------------------------------------------
    // Downward so the lowest matching index wins on duplicate entries
    always_comb begin
        type_sel = SEL_W'(NB_ETHERTYPES);
        for (int i = NB_ETHERTYPES - 1; i >= 0; i--) begin
            if (cur_ethertype == ETHERTYPES[i*16 +: 16]) begin
                type_sel = SEL_W'(i);
            end
        end
    end

    // Broadcast is the all-ones group address: with ACCEPT_MULTICAST
    // the I/G bit subsumes it, without it only broadcast passes
    assign da_ok = promiscuous || cur_dst == local_mac
                || (ACCEPT_MULTICAST ? cur_dst[40] : cur_dst == '1);

    // With the second beat, one cycle at least before the first payload
    // beat. A frame that ends there without a payload byte loads them
    // too, for no beat to show
    always_ff @(posedge clock) begin
        if (sreset) begin
            m_sel       <= SEL_W'(NB_ETHERTYPES);
            m_dst_mac   <= '0;
            m_src_mac   <= '0;
            m_ethertype <= '0;
            m_length    <= '0;
        end
        else if (s_accept && state == HDR1) begin
            m_sel       <= da_ok ? type_sel : SEL_W'(NB_ETHERTYPES);
            m_dst_mac   <= cur_dst;
            m_src_mac   <= cur_src;
            m_ethertype <= cur_ethertype;
            m_length    <= len_q - LENGTH_WIDTH'(HDR_BYTES);
        end
    end

endmodule

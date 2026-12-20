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
// Title         : AXI Stream Ethernet ARP Responder, 64-bit stream
//-----------------------------------------------------------------------------
// Description: axi_stream_eth_arp on a 64-bit stream, for 10G Ethernet:
// the same validation, learn pulse and 42-byte reply, eight bytes a beat.
// Byte n of a frame is in beat n / 8, lane n % 8, lane 0 in the low bits;
// tkeep marks the lanes held, all of them but on a last beat, where they
// start from lane 0. The reply's last beat keeps lanes 0 and 1.
//
// The ARP payload fills four beats, each field at a fixed lane:
//
//   beat 0: HTYPE, PTYPE, HLEN, PLEN, OPER (bytes 0..7)
//   beat 1: SHA (bytes 8..13), SPA high half (14..15)
//   beat 2: SPA low half (16..17), THA (18..23, ignored)
//   beat 3: TPA (24..27), then padding
//
// A frame holds the 28 ARP bytes when its last beat is beat 3 with lane 3
// kept, or a later beat. A beat cut short before that fails the frame
// whatever its bytes, so the field checks ignore tkeep.

`timescale 1 ns / 100 ps

module axi_stream_eth_arp_64b (
    input logic         clock,
    input logic         sreset,

    // Endpoint identity, sampled with each frame's first beat
    input logic [47:0]  local_mac,
    input logic [31:0]  local_ip,

    // AXI Stream input, ARP payload frames from the packet demux
    input logic [63:0]  s_axi_tdata,
    input logic [7:0]   s_axi_tkeep,
    input logic         s_axi_tuser,
    input logic         s_axi_tvalid,
    input logic         s_axi_tlast,
    output logic        s_axi_tready,

    // AXI Stream output, complete Ethernet reply frames
    output logic [63:0] m_axi_tdata,
    output logic [7:0]  m_axi_tkeep,
    output logic        m_axi_tuser,
    output logic        m_axi_tvalid,
    output logic        m_axi_tlast,
    input logic         m_axi_tready,

    // Sender mapping of every valid packet, one-cycle pulse
    output logic        learn_valid,
    output logic [47:0] learn_mac,
    output logic [31:0] learn_ip
);

    // ARP constants, bytes 0..6 of the payload (OPER low byte apart),
    // as lanes 0..6 of beat 0
    localparam logic [55:0] ARP_HEAD_LANES = {8'h00, 8'h04, 8'h06, 8'h00, 8'h08, 8'h01, 8'h00};

    // The bytes of a 64-bit word, the first in lane 0
    function automatic logic [63:0] to_lanes(input logic [63:0] word);
        for (int l = 0; l < 8; l++)
            to_lanes[8*l +: 8] = word[63 - 8*l -: 8];
    endfunction

    logic         in_reply;     // a reply drains, the receive side stalls
    logic [2:0]   rx_cnt;       // beat index, saturates at 4
    logic [2:0]   tx_cnt;       // reply beat index, 0..5
    logic         s_accept;     // input beat accepted this cycle
    logic [7:0]   lane_byte[8]; // the input beat's bytes, by lane
    logic         beat_bad;     // live mismatch on the current beat
    logic         frame_ok;     // whole-frame verdict on the closing beat
    logic         bad_q;        // sticky field mismatch
    logic         err_q;        // sticky input tuser
    logic         oper_reply_q; // OPER said reply, learn without answering
    logic [47:0]  sha_q;        // captured sender MAC
    logic [31:0]  spa_q;        // captured sender IPv4
    logic [47:0]  my_mac_q;     // identity sample of the frame start
    logic [31:0]  my_ip_q;      // identity sample of the frame start
    logic [335:0] reply_vec;    // 42-byte reply frame image, oldest byte in the MSBs

    //-------------------------------------------
    // Handshake: receive stalls while the reply
    // drains, the reply follows its consumer
    //-------------------------------------------
    assign s_axi_tready = !in_reply;
    assign s_accept     = s_axi_tvalid && s_axi_tready;

    always_comb begin
        for (int l = 0; l < 8; l++)
            lane_byte[l] = s_axi_tdata[8*l +: 8];
    end

    //-------------------------------------------
    // On-the-fly validation of the request
    //-------------------------------------------
    always_comb begin
        case (rx_cnt)
            3'd0:    beat_bad = s_axi_tdata[55:0] != ARP_HEAD_LANES
                                || (lane_byte[7] != 8'h01 && lane_byte[7] != 8'h02);
            3'd3:    beat_bad = {lane_byte[0], lane_byte[1], lane_byte[2], lane_byte[3]} != my_ip_q;
            default: beat_bad = 1'b0;
        endcase
    end

    // The whole verdict on the closing beat: nothing bad so far or
    // live, no error flag, and the 28 ARP bytes all seen
    assign frame_ok = !bad_q && !beat_bad && !err_q && !s_axi_tuser
                      && (rx_cnt == 3'd4 || (rx_cnt == 3'd3 && s_axi_tkeep[3]));

    //-------------------------------------------
    // Receive, decide, emit
    //-------------------------------------------
    always_ff @(posedge clock) begin
        if (sreset) begin
            in_reply     <= 1'b0;
            rx_cnt       <= '0;
            tx_cnt       <= '0;
            bad_q        <= 1'b0;
            err_q        <= 1'b0;
            oper_reply_q <= 1'b0;
            learn_valid  <= 1'b0;
        end
        else begin
            learn_valid <= 1'b0;

            if (!in_reply && s_accept) begin
                rx_cnt <= rx_cnt == 3'd4 ? 3'd4 : rx_cnt + 3'd1;

                case (rx_cnt)
                    3'd0: begin
                        // One identity per frame: the target-IP compare
                        // and the emitted reply use the same sample
                        my_mac_q <= local_mac;
                        my_ip_q  <= local_ip;
                        if (lane_byte[7] == 8'h02) begin
                            oper_reply_q <= 1'b1;
                        end
                    end
                    3'd1: begin
                        sha_q        <= {lane_byte[0], lane_byte[1], lane_byte[2],
                                         lane_byte[3], lane_byte[4], lane_byte[5]};
                        spa_q[31:16] <= {lane_byte[6], lane_byte[7]};
                    end
                    3'd2: begin
                        spa_q[15:0]  <= {lane_byte[0], lane_byte[1]};
                    end
                    default: begin
                    end
                endcase
                if (beat_bad) begin
                    bad_q <= 1'b1;
                end
                if (s_axi_tuser) begin
                    err_q <= 1'b1;
                end

                if (s_axi_tlast) begin
                    rx_cnt       <= '0;
                    bad_q        <= 1'b0;
                    err_q        <= 1'b0;
                    oper_reply_q <= 1'b0;
                    if (frame_ok) begin
                        learn_valid <= 1'b1;
                        learn_mac   <= sha_q;
                        learn_ip    <= spa_q;
                        if (!oper_reply_q) begin
                            in_reply <= 1'b1;
                            tx_cnt   <= '0;
                        end
                    end
                end
            end
            else if (in_reply && m_axi_tready) begin
                if (tx_cnt == 3'd5) begin
                    in_reply <= 1'b0;
                    tx_cnt   <= '0;
                end
                else begin
                    tx_cnt <= tx_cnt + 3'd1;
                end
            end
        end
    end

    //-------------------------------------------
    // The reply frame, six beats, the last of
    // two bytes
    //-------------------------------------------
    assign reply_vec = {sha_q, my_mac_q, 16'h0806,
                        16'h0001, 16'h0800, 8'd6, 8'd4, 16'h0002,
                        my_mac_q, my_ip_q, sha_q, spa_q};

    always_comb begin
        case (tx_cnt)
            3'd0:    m_axi_tdata = to_lanes(reply_vec[335:272]);
            3'd1:    m_axi_tdata = to_lanes(reply_vec[271:208]);
            3'd2:    m_axi_tdata = to_lanes(reply_vec[207:144]);
            3'd3:    m_axi_tdata = to_lanes(reply_vec[143:80]);
            3'd4:    m_axi_tdata = to_lanes(reply_vec[79:16]);
            default: m_axi_tdata = to_lanes({reply_vec[15:0], 48'h0});
        endcase
    end

    assign m_axi_tkeep  = tx_cnt == 3'd5 ? 8'h03 : 8'hff;
    assign m_axi_tvalid = in_reply;
    assign m_axi_tlast  = tx_cnt == 3'd5;
    assign m_axi_tuser  = 1'b0;

endmodule

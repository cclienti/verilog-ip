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
// Title         : ARP responder, 64-bit stream, behavioural form
//-----------------------------------------------------------------------------
// Description: axi_stream_eth_arp_64b written as one process that
// verilower lowers: take the four beats holding the 28 ARP bytes, a last
// beat ending the frame anywhere, take the padding, decide, then send
// the six beats of the reply when the frame is a valid request. Each beat
// is a state; the fields sit at the lanes of the hand-written form:
//
//   beat 0: HTYPE, PTYPE, HLEN, PLEN, OPER (bytes 0..7)
//   beat 1: SHA (bytes 8..13), SPA high half (14..15)
//   beat 2: SPA low half (16..17), THA (18..23, ignored)
//   beat 3: TPA (24..27), then padding
//
// The field checks and the reply slices are datapath, outside the
// process, on the beat indices it decodes. The state register is made of
// those indices and the handshake flag (output encoding), as the beat
// counters of the hand-written form are.

`timescale 1 ns / 100 ps

module axi_stream_eth_arp_64b_lw (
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
    logic [2:0]   rx_beat;      // beat index, 4 in the padding
    logic [2:0]   tx_beat;      // reply beat index, 0..5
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
    // Handshake
    //-------------------------------------------
    assign s_axi_tready = !in_reply;

    always_comb begin
        for (int l = 0; l < 8; l++)
            lane_byte[l] = s_axi_tdata[8*l +: 8];
    end

    //-------------------------------------------
    // On-the-fly validation of the request
    //-------------------------------------------
    always_comb begin
        case (rx_beat)
            3'd0:    beat_bad = s_axi_tdata[55:0] != ARP_HEAD_LANES
                                || (lane_byte[7] != 8'h01 && lane_byte[7] != 8'h02);
            3'd3:    beat_bad = {lane_byte[0], lane_byte[1], lane_byte[2], lane_byte[3]} != my_ip_q;
            default: beat_bad = 1'b0;
        endcase
    end

    // The whole verdict on the closing beat: nothing bad so far or
    // live, no error flag, and the 28 ARP bytes all seen
    assign frame_ok = !bad_q && !beat_bad && !err_q && !s_axi_tuser
                      && (rx_beat == 3'd4 || (rx_beat == 3'd3 && s_axi_tkeep[3]));

    //-------------------------------------------
    // Receive, decide, emit
    //-------------------------------------------

    // The state's handshake and beat indices, decoded; each assignment
    // takes the low bits of its index
    task automatic flags(input logic reply, input int rx, input int tx);
        in_reply = reply;
        rx_beat  = rx;
        tx_beat  = tx;
    endtask

    // Beat b accepted: its fields, and its sticky flags, cleared instead
    // on the last beat of the frame
    task automatic take(input int b);
        if (b == 0) begin
            my_mac_q <= local_mac;
            my_ip_q  <= local_ip;
        end
        if (b == 1) begin
            sha_q        <= {lane_byte[0], lane_byte[1], lane_byte[2],
                             lane_byte[3], lane_byte[4], lane_byte[5]};
            spa_q[31:16] <= {lane_byte[6], lane_byte[7]};
        end
        if (b == 2)
            spa_q[15:0] <= {lane_byte[0], lane_byte[1]};
        if (s_axi_tlast) begin
            bad_q        <= 1'b0;
            err_q        <= 1'b0;
            oper_reply_q <= 1'b0;
        end
        else begin
            if (b == 0 && lane_byte[7] == 8'h02)
                oper_reply_q <= 1'b1;
            if (beat_bad)
                bad_q <= 1'b1;
            if (s_axi_tuser)
                err_q <= 1'b1;
        end
    endtask

    // A cycle of the receive side, until a beat is accepted; the learn
    // pulse follows a valid last beat. tready is high in these states, so
    // a valid beat is accepted.
    task automatic receive(input int b);
        do begin
            flags(1'b0, b, 0);
            @(posedge clock);
            learn_valid <= s_axi_tvalid && s_axi_tlast && frame_ok;
        end while (!s_axi_tvalid);
    endtask

    (* veriparse_fsm, veriparse_reset = "sreset", veriparse_encoding = "output" *)
    initial begin
        bad_q        <= 1'b0;
        err_q        <= 1'b0;
        oper_reply_q <= 1'b0;
        learn_valid  <= 1'b0;
        sha_q        <= '0;    // read by the verdict of a frame cut before beat 1
        spa_q        <= '0;
        forever begin
            // The four beats holding ARP bytes; a last beat ends the frame
            for (int i = 0; i < 4; i++) begin
                receive(i);
                take(i);
                if (s_axi_tlast)
                    break;
            end

            // The padding, up to the last beat
            if (!s_axi_tlast) begin
                do begin
                    receive(4);
                    take(4);
                end while (!s_axi_tlast);
            end

            // The verdict, on the last beat
            if (frame_ok) begin
                learn_mac <= sha_q;
                learn_ip  <= spa_q;
                // The reply to a request, a beat per transfer
                if (!oper_reply_q) begin
                    for (int j = 0; j < 6; j++) begin
                        do begin
                            flags(1'b1, 0, j);
                            @(posedge clock);
                            learn_valid <= 1'b0;
                        end while (!m_axi_tready);
                    end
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
        case (tx_beat)
            3'd0:    m_axi_tdata = to_lanes(reply_vec[335:272]);
            3'd1:    m_axi_tdata = to_lanes(reply_vec[271:208]);
            3'd2:    m_axi_tdata = to_lanes(reply_vec[207:144]);
            3'd3:    m_axi_tdata = to_lanes(reply_vec[143:80]);
            3'd4:    m_axi_tdata = to_lanes(reply_vec[79:16]);
            default: m_axi_tdata = to_lanes({reply_vec[15:0], 48'h0});
        endcase
    end

    assign m_axi_tkeep  = tx_beat == 3'd5 ? 8'h03 : 8'hff;
    assign m_axi_tvalid = in_reply;
    assign m_axi_tlast  = tx_beat == 3'd5;
    assign m_axi_tuser  = 1'b0;

endmodule

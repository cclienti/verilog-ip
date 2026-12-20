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
// Title         : ARP responder, behavioural form, byte loops kept
//-----------------------------------------------------------------------------
// File          : axi_stream_eth_arp_lw_roll.beh.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-19
//-----------------------------------------------------------------------------
// Description: The same responder as the hand-written axi_stream_eth_arp,
// written as one process that verilower lowers: take the 28 ARP bytes,
// a last beat ending the frame anywhere, take the padding, decide, then
// send the 42 bytes of the reply when the frame is a valid request.
// The byte loops stay loops: verilower keeps their indices as registers,
// the two counters of the hand-written form.
//
// The byte checks and the reply image are datapath, outside the process,
// as in the hand-written form, and read the loop indices; tready and
// tvalid are decoded outputs.

`timescale 1 ns / 100 ps

module axi_stream_eth_arp_lw_roll (
    input logic        clock,
    input logic        sreset,

    // Endpoint identity, sampled with each frame's first beat
    input logic [47:0] local_mac,
    input logic [31:0] local_ip,

    // AXI Stream input, ARP payload frames from the packet demux
    input logic [7:0]  s_axi_tdata,
    input logic        s_axi_tuser,
    input logic        s_axi_tvalid,
    input logic        s_axi_tlast,
    output logic       s_axi_tready,

    // AXI Stream output, complete Ethernet reply frames
    output logic [7:0] m_axi_tdata,
    output logic       m_axi_tuser,
    output logic       m_axi_tvalid,
    output logic       m_axi_tlast,
    input logic        m_axi_tready,

    // Sender mapping of every valid packet, one-cycle pulse
    output logic        learn_valid,
    output logic [47:0] learn_mac,
    output logic [31:0] learn_ip
);

    // ARP constants, bytes 0..6 of the payload (OPER low byte apart)
    localparam logic [55:0] ARP_HEAD = {16'h0001, 16'h0800, 8'd6, 8'd4, 8'h00};
    localparam int          ARP_LEN   = 28;   // ARP payload bytes
    localparam int          REPLY_LEN = 42;   // reply frame bytes

    logic         in_reply;     // a reply drains, the receive side stalls
    logic [4:0]   rx_cnt;       // payload byte index, 28 in the padding
    logic [5:0]   tx_cnt;       // reply byte index, 0..41
    logic         s_accept;     // input beat accepted this cycle
    logic         byte_bad;     // live mismatch on the current byte
    logic         frame_ok;     // whole-frame verdict on the closing beat
    logic         bad_q;        // sticky field mismatch
    logic         err_q;        // sticky input tuser
    logic         oper_reply_q; // OPER said reply, learn without answering
    logic [47:0]  sha_q;        // captured sender MAC
    logic [31:0]  spa_q;        // captured sender IPv4
    logic [47:0]  my_mac_q;     // identity sample of the frame start
    logic [31:0]  my_ip_q;      // identity sample of the frame start
    logic [335:0] reply_vec;    // 42-byte reply frame image
    logic [4:0]   i;           // payload byte index, a register
    logic [5:0]   j;           // reply byte index, a register

    //-------------------------------------------
    // Handshake
    //-------------------------------------------
    assign s_axi_tready = !in_reply;
    assign s_accept     = s_axi_tvalid && s_axi_tready;

    //-------------------------------------------
    // On-the-fly validation of the request
    //-------------------------------------------
    always_comb begin
        byte_bad = 1'b0;
        if (rx_cnt <= 5'd6) begin
            byte_bad = s_axi_tdata != ARP_HEAD[8*(6 - 32'(rx_cnt)) +: 8];
        end
        else if (rx_cnt == 5'd7) begin
            byte_bad = s_axi_tdata != 8'h01 && s_axi_tdata != 8'h02;
        end
        else if (rx_cnt >= 5'd24 && rx_cnt <= 5'd27) begin
            byte_bad = s_axi_tdata != my_ip_q[8*(27 - 32'(rx_cnt)) +: 8];
        end
    end

    // The whole verdict on the closing beat: nothing bad so far or
    // live, no error flag, and the 28 ARP bytes all seen
    assign frame_ok = !bad_q && !byte_bad && !err_q && !s_axi_tuser && rx_cnt >= 5'd27;

    //-------------------------------------------
    // Receive, decide, emit
    //-------------------------------------------

    // The state's handshake, decoded; the byte indices are the loop indices
    task automatic flags(input logic reply, input int rx, input int tx);
        in_reply = reply;
    endtask

    assign rx_cnt = i;
    assign tx_cnt = j;

    // The beat accepted at payload byte index n: its captures, and its
    // sticky flags, cleared instead on the last beat of the frame
    task automatic take(input int n);
        if (n == 0) begin
            my_mac_q <= local_mac;
            my_ip_q  <= local_ip;
        end
        if (n >= 8 && n <= 13)
            sha_q <= {sha_q[39:0], s_axi_tdata};
        if (n >= 14 && n <= 17)
            spa_q <= {spa_q[23:0], s_axi_tdata};
        if (s_axi_tlast) begin
            bad_q        <= 1'b0;
            err_q        <= 1'b0;
            oper_reply_q <= 1'b0;
        end
        else begin
            if (n == 7 && s_axi_tdata == 8'h02)
                oper_reply_q <= 1'b1;
            if (byte_bad)
                bad_q <= 1'b1;
            if (s_axi_tuser)
                err_q <= 1'b1;
        end
    endtask

    // A cycle of the receive side, until a beat is accepted; the learn
    // pulse follows a valid last beat. tready is high in these states, so
    // a valid beat is accepted.
    task automatic receive(input int n);
        do begin
            flags(1'b0, n, 0);
            @(posedge clock);
            learn_valid <= s_axi_tvalid && s_axi_tlast && frame_ok;
        end while (!s_axi_tvalid);
    endtask

    (* veriparse_fsm, veriparse_reset = "sreset" *)
    initial begin
        bad_q        <= 1'b0;
        err_q        <= 1'b0;
        oper_reply_q <= 1'b0;
        learn_valid  <= 1'b0;
        sha_q        <= '0;    // shifted in, so read before the frame fills it
        spa_q        <= '0;
        j            <= '0;    // the reply index, read by the idle reply mux
        forever begin
            // The ARP bytes, a beat each; a last beat ends the frame
        (* veriparse_no_unroll *)
            for (i = 0; i < ARP_LEN; i++) begin
                receive(i);
                take(i);
                if (s_axi_tlast)
                    break;
            end

            // The padding, up to the last beat
            if (!s_axi_tlast) begin
                do begin
                    receive(ARP_LEN);
                    take(ARP_LEN);
                end while (!s_axi_tlast);
            end

            // The verdict, on the last beat
            if (frame_ok) begin
                learn_mac   <= sha_q;
                learn_ip    <= spa_q;
                // The reply to a request, a byte per beat taken
                if (!oper_reply_q) begin
            (* veriparse_no_unroll *)
                    for (j = 0; j < REPLY_LEN; j++) begin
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
    // The reply frame, oldest byte in the MSBs
    //-------------------------------------------
    assign reply_vec = {sha_q, my_mac_q, 16'h0806,
                        ARP_HEAD, 8'h02,
                        my_mac_q, my_ip_q, sha_q, spa_q};

    assign m_axi_tdata  = reply_vec[8*(41 - 32'(tx_cnt)) +: 8];
    assign m_axi_tvalid = in_reply;
    assign m_axi_tlast  = tx_cnt == 6'd41;
    assign m_axi_tuser  = 1'b0;

endmodule

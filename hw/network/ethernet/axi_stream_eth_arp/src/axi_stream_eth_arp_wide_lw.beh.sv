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
// Title         : ARP responder, any stream width, behavioural form
//-----------------------------------------------------------------------------
// Description: axi_stream_eth_arp on a stream of DATA_WIDTH bits, 8 to
// 64, written as one process that verilower lowers, once per width: take
// the beats holding the 28 ARP bytes, a last beat ending the frame
// anywhere, take the padding, decide, then send the beats of the 42-byte
// reply when the frame is a valid request. Byte n of a frame is in beat
// n / BYTES, lane n % BYTES, lane 0 in the low bits; tkeep marks the lanes
// held, all of them but on a last beat, where they start from lane 0.
//
// Each check is a function of the byte index, applied to every lane of
// a beat. The beat loops unroll: each beat is a state, its byte offset a
// constant, decoded for the datapath.

`timescale 1 ns / 100 ps

module axi_stream_eth_arp_wide_lw #(
    parameter int DATA_WIDTH = 64
) (
    input logic                      clock,
    input logic                      sreset,

    // Endpoint identity, sampled with each frame's first beat
    input logic [47:0]               local_mac,
    input logic [31:0]               local_ip,

    // AXI Stream input, ARP payload frames from the packet demux
    input logic [DATA_WIDTH-1:0]     s_axi_tdata,
    input logic [DATA_WIDTH/8-1:0]   s_axi_tkeep,
    input logic                      s_axi_tuser,
    input logic                      s_axi_tvalid,
    input logic                      s_axi_tlast,
    output logic                     s_axi_tready,

    // AXI Stream output, complete Ethernet reply frames
    output logic [DATA_WIDTH-1:0]    m_axi_tdata,
    output logic [DATA_WIDTH/8-1:0]  m_axi_tkeep,
    output logic                     m_axi_tuser,
    output logic                     m_axi_tvalid,
    output logic                     m_axi_tlast,
    input logic                      m_axi_tready,

    // Sender mapping of every valid packet, one-cycle pulse
    output logic                     learn_valid,
    output logic [47:0]              learn_mac,
    output logic [31:0]              learn_ip
);

    localparam int BYTES     = DATA_WIDTH / 8;
    localparam int ARP_LEN   = 28;                              // ARP payload bytes
    localparam int REPLY_LEN = 42;                              // reply frame bytes
    localparam int RX_BEATS  = (ARP_LEN + BYTES - 1) / BYTES;   // beats holding ARP bytes
    localparam int TX_BEATS  = (REPLY_LEN + BYTES - 1) / BYTES; // reply beats
    localparam int RXW       = $clog2(RX_BEATS + 1);
    localparam int TXW       = $clog2(TX_BEATS);

    // ARP constants, bytes 0..6 of the payload (OPER low byte apart)
    localparam logic [55:0] ARP_HEAD = {16'h0001, 16'h0800, 8'd6, 8'd4, 8'h00};

    initial begin
        if (DATA_WIDTH != 8 && DATA_WIDTH != 16 && DATA_WIDTH != 32 && DATA_WIDTH != 64)
            $error("%m: DATA_WIDTH must be 8, 16, 32 or 64");
    end

    //-------------------------------------------
    // The bytes of a frame, by index
    //-------------------------------------------

    // Byte k of the IPv4 address, k = 0 the first sent
    function automatic logic [7:0] ip_byte(input logic [31:0] ip, input int k);
        case (k)
            0:       ip_byte = ip[31:24];
            1:       ip_byte = ip[23:16];
            2:       ip_byte = ip[15:8];
            default: ip_byte = ip[7:0];
        endcase
    endfunction

    // Payload byte n, value d, breaks the request
    function automatic logic byte_bad(input int n, input logic [7:0] d, input logic [31:0] ip);
        byte_bad = 1'b0;
        if (n <= 6)
            byte_bad = d != ARP_HEAD[55 - 8*n -: 8];
        else if (n == 7)
            byte_bad = d != 8'h01 && d != 8'h02;
        else if (n >= 24 && n <= 27)
            byte_bad = d != ip_byte(ip, n - 24);
    endfunction

    // A byte held by the beat starting at byte base breaks the request
    function automatic logic beat_bad(input int base, input logic [DATA_WIDTH-1:0] d,
                                      input logic [BYTES-1:0] keep, input logic [31:0] ip);
        beat_bad = 1'b0;
        for (int l = 0; l < BYTES; l++)
            if (keep[l] && byte_bad(base + l, d[8*l +: 8], ip))
                beat_bad = 1'b1;
    endfunction

    // The beat starting at byte base holds the last ARP byte, or a byte
    // past it
    function automatic logic beat_ends_arp(input int base, input logic [BYTES-1:0] keep);
        beat_ends_arp = 1'b0;
        for (int l = 0; l < BYTES; l++)
            if (keep[l] && base + l >= ARP_LEN - 1)
                beat_ends_arp = 1'b1;
    endfunction

    // The OPER byte of the beat starting at byte base says reply
    function automatic logic beat_oper_reply(input int base, input logic [DATA_WIDTH-1:0] d);
        beat_oper_reply = 1'b0;
        for (int l = 0; l < BYTES; l++)
            if (base + l == 7 && d[8*l +: 8] == 8'h02)
                beat_oper_reply = 1'b1;
    endfunction

    // The bytes first..last of the frame shifted into a field, oldest
    // in the MSBs, from the beat starting at byte base
    function automatic logic [47:0] shift_in(input logic [47:0] field, input int first, input int last,
                                             input int base, input logic [DATA_WIDTH-1:0] d);
        shift_in = field;
        for (int l = 0; l < BYTES; l++)
            if (base + l >= first && base + l <= last)
                shift_in = {shift_in[39:0], d[8*l +: 8]};
    endfunction

    //-------------------------------------------
    // State
    //-------------------------------------------
    logic                           in_reply;     // a reply drains, the receive side stalls
    logic [5:0]                     rx_base;      // payload index of the beat's lane 0
    logic [TXW-1:0]                 tx_beat;      // reply beat index
    logic                           frame_ok;     // whole-frame verdict on the closing beat
    logic                           bad_q;        // sticky field mismatch
    logic                           err_q;        // sticky input tuser
    logic                           oper_reply_q; // OPER said reply, learn without answering
    logic [47:0]                    sha_q;        // captured sender MAC
    logic [31:0]                    spa_q;        // captured sender IPv4
    logic [47:0]                    my_mac_q;     // identity sample of the frame start
    logic [31:0]                    my_ip_q;      // identity sample of the frame start
    logic [8*REPLY_LEN-1:0]         reply_vec;    // reply frame image, oldest byte in the MSBs
    logic [8*TX_BEATS*BYTES-1:0]    reply_le;     // the same, byte i at bits 8*i, zero past it

    assign s_axi_tready = !in_reply;

    // The whole verdict on the closing beat: nothing bad so far or
    // live, no error flag, and the 28 ARP bytes all seen
    assign frame_ok = !bad_q && !beat_bad(int'(rx_base), s_axi_tdata, s_axi_tkeep, my_ip_q)
                      && !err_q && !s_axi_tuser
                      && (rx_base >= RX_BEATS * BYTES || beat_ends_arp(int'(rx_base), s_axi_tkeep));

    //-------------------------------------------
    // Receive, decide, emit
    //-------------------------------------------

    // The state's handshake and beat indices, decoded
    task automatic flags(input logic reply, input int rx, input int tx);
        in_reply = reply;
        rx_base  = 6'(rx);
        tx_beat  = TXW'(tx);
    endtask

    // The beat accepted at payload index base: its captures, and its
    // sticky flags, cleared instead on the last beat of the frame
    task automatic take(input int base);
        if (base == 0) begin
            my_mac_q <= local_mac;
            my_ip_q  <= local_ip;
        end
        if (base <= 13 && base + BYTES > 8)
            sha_q <= shift_in(sha_q, 8, 13, base, s_axi_tdata);
        if (base <= 17 && base + BYTES > 14)
            spa_q <= 32'(shift_in(48'(spa_q), 14, 17, base, s_axi_tdata));
        if (s_axi_tlast) begin
            bad_q        <= 1'b0;
            err_q        <= 1'b0;
            oper_reply_q <= 1'b0;
        end
        else begin
            if (beat_oper_reply(base, s_axi_tdata))
                oper_reply_q <= 1'b1;
            if (beat_bad(base, s_axi_tdata, s_axi_tkeep, my_ip_q))
                bad_q <= 1'b1;
            if (s_axi_tuser)
                err_q <= 1'b1;
        end
    endtask

    // A cycle of the receive side, until a beat is accepted; the learn
    // pulse follows a valid last beat. tready is high in these states, so
    // a valid beat is accepted.
    task automatic receive(input int base);
        do begin
            flags(1'b0, base, 0);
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
        my_ip_q      <= '0;    // an argument of the first beat's check, unused there
        forever begin
            // The beats holding ARP bytes; a last beat ends the frame
            for (int i = 0; i < RX_BEATS; i++) begin
                receive(i * BYTES);
                take(i * BYTES);
                if (s_axi_tlast)
                    break;
            end

            // The padding, up to the last beat
            if (!s_axi_tlast) begin
                do begin
                    receive(RX_BEATS * BYTES);
                    take(RX_BEATS * BYTES);
                end while (!s_axi_tlast);
            end

            // The verdict, on the last beat
            if (frame_ok) begin
                learn_mac <= sha_q;
                learn_ip  <= spa_q;
                // The reply to a request, a beat per transfer
                if (!oper_reply_q) begin
                    for (int j = 0; j < TX_BEATS; j++) begin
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
    // The reply frame
    //-------------------------------------------
    assign reply_vec = {sha_q, my_mac_q, 16'h0806,
                        ARP_HEAD, 8'h02,
                        my_mac_q, my_ip_q, sha_q, spa_q};

    always_comb begin
        reply_le = '0;
        for (int i = 0; i < REPLY_LEN; i++)
            reply_le[8*i +: 8] = reply_vec[8*(REPLY_LEN - 1 - i) +: 8];
    end

    always_comb begin
        for (int l = 0; l < BYTES; l++)
            m_axi_tkeep[l] = int'(tx_beat) * BYTES + l < REPLY_LEN;
    end

    assign m_axi_tdata  = reply_le[DATA_WIDTH*int'(tx_beat) +: DATA_WIDTH];
    assign m_axi_tvalid = in_reply;
    assign m_axi_tlast  = tx_beat == TX_BEATS - 1;
    assign m_axi_tuser  = 1'b0;

endmodule

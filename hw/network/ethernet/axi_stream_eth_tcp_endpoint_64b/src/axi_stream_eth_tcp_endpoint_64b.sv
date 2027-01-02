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
// Title         : AXI Stream Ethernet TCP Endpoint, 64-bit streams
//-----------------------------------------------------------------------------
// File          : axi_stream_eth_tcp_endpoint_64b.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: axi_stream_eth_endpoint_64b with one passive TCP
// connection behind it: everything between the two streams of a 10G
// Ethernet MAC and an application that reads and writes a byte
// stream. ARP and ICMP echo are answered as the endpoint answers
// them; TCP segments for local_ip go to an axi_stream_tcp_socket_64b,
// whose frames join the two responders' in the transmit mux. Nothing
// is added here but the wiring: see the two modules for what each
// does.
//
// m_app carries the received data, a frame a segment, and the close
// token, a beat with tuser set; s_app the data to send, tlast a push,
// and the application's close token. Wiring m_app to s_app is the
// echo server.

`timescale 1 ns / 100 ps

module axi_stream_eth_tcp_endpoint_64b #(
    parameter int LOG2_FIFO_DEPTH  = 9,  // receive packet FIFO in beats, log2
    parameter int LOG2_ICMP_DEPTH  = 8,  // ICMP message buffer in beats, log2
    parameter int LOG2_RX_DEPTH    = 8,  // socket receive FIFO in beats, log2
    parameter int LOG2_RX_FRAMES   = 6,  // segments held for the application, log2
    parameter int LOG2_TX_DEPTH    = 11, // socket transmit ring in bytes, log2
    parameter int LOG2_TX_PUSHES   = 6,  // pushes not yet sent, log2
    parameter int MSS              = 1460,
    parameter int RTO_CLOCKS       = 31250000,
    parameter int MAX_RETRIES      = 8,
    parameter longint IDLE_CLOCKS  = 64'd93750000000,
    parameter int ACK_DELAY_CLOCKS = 12800
)(
    input logic         clock,
    input logic         sreset,

    // Endpoint identity and the port listened on
    input logic [47:0]  local_mac,
    input logic [31:0]  local_ip,
    input logic [15:0]  listen_port,

    // AXI Stream input, received frames with their FCS
    input logic [63:0]  s_axi_tdata,
    input logic [7:0]   s_axi_tkeep,
    input logic         s_axi_tuser,
    input logic         s_axi_tvalid,
    input logic         s_axi_tlast,
    output logic        s_axi_tready,  // constant one

    // AXI Stream output, frames to transmit with their FCS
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
    output logic [15:0] peer_port,

    // Sender mapping of every valid ARP packet, one-cycle pulse
    output logic        learn_valid,
    output logic [47:0] learn_mac,
    output logic [31:0] learn_ip
);

    //-------------------------------------------
    // The endpoint, its transport ports in use
    //-------------------------------------------
    logic [63:0] l4r_tdata;    // datagrams for the socket
    logic [7:0]  l4r_tkeep;
    logic        l4r_tuser;
    logic        l4r_tvalid;
    logic        l4r_tlast;
    logic        l4r_tready;   // constant one
    logic [31:0] l4r_src_ip;
    logic [31:0] l4r_dst_ip;
    logic [15:0] l4r_length;
    logic [47:0] l4r_src_mac;
    logic [63:0] l4t_tdata;    // frames of the socket
    logic [7:0]  l4t_tkeep;
    logic        l4t_tuser;
    logic        l4t_tvalid;
    logic        l4t_tlast;
    logic        l4t_tready;

    axi_stream_eth_endpoint_64b
    #(
        .LOG2_FIFO_DEPTH (LOG2_FIFO_DEPTH),
        .LOG2_ICMP_DEPTH (LOG2_ICMP_DEPTH),
        .L4_PROTOCOL     (8'd6)
    )
    axi_stream_eth_endpoint_64b_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .local_mac    (local_mac),
        .local_ip     (local_ip),
        .s_axi_tdata  (s_axi_tdata),
        .s_axi_tkeep  (s_axi_tkeep),
        .s_axi_tuser  (s_axi_tuser),
        .s_axi_tvalid (s_axi_tvalid),
        .s_axi_tlast  (s_axi_tlast),
        .s_axi_tready (s_axi_tready),
        .m_axi_tdata  (m_axi_tdata),
        .m_axi_tkeep  (m_axi_tkeep),
        .m_axi_tuser  (m_axi_tuser),
        .m_axi_tvalid (m_axi_tvalid),
        .m_axi_tlast  (m_axi_tlast),
        .m_axi_tready (m_axi_tready),
        .m_l4_tdata   (l4r_tdata),
        .m_l4_tkeep   (l4r_tkeep),
        .m_l4_tuser   (l4r_tuser),
        .m_l4_tvalid  (l4r_tvalid),
        .m_l4_tlast   (l4r_tlast),
        .m_l4_tready  (l4r_tready),
        .m_l4_src_ip  (l4r_src_ip),
        .m_l4_dst_ip  (l4r_dst_ip),
        .m_l4_length  (l4r_length),
        .m_l4_src_mac (l4r_src_mac),
        .s_l4_tdata   (l4t_tdata),
        .s_l4_tkeep   (l4t_tkeep),
        .s_l4_tuser   (l4t_tuser),
        .s_l4_tvalid  (l4t_tvalid),
        .s_l4_tlast   (l4t_tlast),
        .s_l4_tready  (l4t_tready),
        .learn_valid  (learn_valid),
        .learn_mac    (learn_mac),
        .learn_ip     (learn_ip)
    );

    //-------------------------------------------
    // TCP socket
    //-------------------------------------------
    axi_stream_tcp_socket_64b
    #(
        .LOG2_RX_DEPTH    (LOG2_RX_DEPTH),
        .LOG2_RX_FRAMES   (LOG2_RX_FRAMES),
        .LOG2_TX_DEPTH    (LOG2_TX_DEPTH),
        .LOG2_TX_PUSHES   (LOG2_TX_PUSHES),
        .MSS              (MSS),
        .RTO_CLOCKS       (RTO_CLOCKS),
        .MAX_RETRIES      (MAX_RETRIES),
        .IDLE_CLOCKS      (IDLE_CLOCKS),
        .ACK_DELAY_CLOCKS (ACK_DELAY_CLOCKS)
    )
    axi_stream_tcp_socket_64b_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .local_mac    (local_mac),
        .local_ip     (local_ip),
        .listen_port  (listen_port),
        .s_axi_tdata  (l4r_tdata),
        .s_axi_tkeep  (l4r_tkeep),
        .s_axi_tuser  (l4r_tuser),
        .s_axi_tvalid (l4r_tvalid),
        .s_axi_tlast  (l4r_tlast),
        .s_axi_tready (l4r_tready),
        .s_src_ip     (l4r_src_ip),
        .s_dst_ip     (l4r_dst_ip),
        .s_length     (l4r_length),
        .s_src_mac    (l4r_src_mac),
        .m_axi_tdata  (l4t_tdata),
        .m_axi_tkeep  (l4t_tkeep),
        .m_axi_tuser  (l4t_tuser),
        .m_axi_tvalid (l4t_tvalid),
        .m_axi_tlast  (l4t_tlast),
        .m_axi_tready (l4t_tready),
        .m_app_tdata  (m_app_tdata),
        .m_app_tkeep  (m_app_tkeep),
        .m_app_tuser  (m_app_tuser),
        .m_app_tvalid (m_app_tvalid),
        .m_app_tlast  (m_app_tlast),
        .m_app_tready (m_app_tready),
        .s_app_tdata  (s_app_tdata),
        .s_app_tkeep  (s_app_tkeep),
        .s_app_tuser  (s_app_tuser),
        .s_app_tvalid (s_app_tvalid),
        .s_app_tlast  (s_app_tlast),
        .s_app_tready (s_app_tready),
        .connected    (connected),
        .peer_ip      (peer_ip),
        .peer_port    (peer_port)
    );

endmodule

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
// Title         : AXI Stream Ethernet Endpoint, 64-bit stream
//-----------------------------------------------------------------------------
// Description: The ARP/ICMP endpoint of rmii_eth_endpoint on a 64-bit
// stream, without a MAC: everything between the receive and the
// transmit stream of a 10G Ethernet MAC, one clock domain. It answers
// ARP requests and ICMP echo requests for local_ip and consumes
// everything else silently. Byte n of a frame is in beat n / 8, lane
// n % 8, lane 0 in the low bits; tkeep is read on the last beat only,
// where the lanes held start from lane 0, and every other beat is full.
//
// Receive: s_axi carries whole frames from the destination MAC to the
// FCS, tuser on any beat flagging one the MAC knows is bad. The FCS
// checker strips the FCS and flags bad frames with tuser on their last
// beat, and the packet FIFO in DROP_ON_FULL mode absorbs them: behind
// it only complete valid frames exist, with their length in bytes on
// the first beat. s_axi_tready never falls, since a MAC cannot pause
// the wire. The eth parser steers the packet demux (IPv4 on output 0,
// ARP on output 1, everything else at the discard code), and the IPv4
// parser repeats the pattern one layer up into the ICMP echo responder.
//
// Transmit: the packet mux merges the two responders' reply frames and
// the FCS generator pads them to the minimum frame and appends the
// FCS. m_axi carries whole frames from the destination MAC to the FCS.
//
// While a responder drains a reply the receive chain behind the FIFO
// stalls; the FIFO's slack absorbs it and DROP_ON_FULL sheds the
// excess. local_mac/local_ip are sampled per frame inside the protocol
// blocks. The eth parser's promiscuous mode and multicast accept are
// left off.

`timescale 1 ns / 100 ps

module axi_stream_eth_endpoint_64b #(
    parameter int LOG2_FIFO_DEPTH = 9, // receive packet FIFO in beats, log2
    parameter int LOG2_ICMP_DEPTH = 8  // ICMP message buffer in beats, log2
)(
    input logic         clock,
    input logic         sreset,

    // Endpoint identity, sampled per frame by the protocol blocks
    input logic [47:0]  local_mac,
    input logic [31:0]  local_ip,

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

    // Sender mapping of every valid ARP packet, one-cycle pulse
    output logic        learn_valid,
    output logic [47:0] learn_mac,
    output logic [31:0] learn_ip
);

    // FIFO m_length port width in bytes, the eth parser length side-band
    localparam int LENGTH_W = LOG2_FIFO_DEPTH + 4;

    //-------------------------------------------
    // FCS check and drop FIFO
    //-------------------------------------------
    logic [63:0]         chk_tdata;   // frame without its FCS
    logic [7:0]          chk_tkeep;   // lanes of the last beat
    logic                chk_tuser;   // bad frame, with tlast
    logic                chk_tvalid;  // beat valid
    logic                chk_tlast;   // last beat of the frame
    logic                chk_tready;  // FIFO ready, constant one

    logic [63:0]         pf_tdata;    // complete valid frames only
    logic [7:0]          pf_tkeep;    // lanes of the last beat
    logic                pf_tvalid;   // beat valid
    logic                pf_tlast;    // last beat of the frame
    logic                pf_tready;   // eth parser ready
    logic                pf_info;     // unused side-band word
    logic [LENGTH_W-1:0] pf_length;   // frame length in bytes, first beat onward

    axi_stream_eth_fcs_check_64b axi_stream_eth_fcs_check_64b_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .s_axi_tdata  (s_axi_tdata),
        .s_axi_tkeep  (s_axi_tkeep),
        .s_axi_tuser  (s_axi_tuser),
        .s_axi_tvalid (s_axi_tvalid),
        .s_axi_tlast  (s_axi_tlast),
        .s_axi_tready (s_axi_tready),
        .m_axi_tdata  (chk_tdata),
        .m_axi_tkeep  (chk_tkeep),
        .m_axi_tuser  (chk_tuser),
        .m_axi_tvalid (chk_tvalid),
        .m_axi_tlast  (chk_tlast),
        .m_axi_tready (chk_tready)
    );

    axi_stream_packet_fifo
    #(
        .DATA_WIDTH   (64),
        .LOG2_DEPTH   (LOG2_FIFO_DEPTH),
        .LOG2_FRAMES  (6),
        .INFO_WIDTH   (1),
        .DROP_ON_FULL (1),
        .KEEP_WIDTH   (8)
    )
    axi_stream_packet_fifo_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .s_axi_tdata  (chk_tdata),
        .s_axi_tkeep  (chk_tkeep),
        .s_axi_tuser  (chk_tuser),
        .s_axi_tvalid (chk_tvalid),
        .s_axi_tlast  (chk_tlast),
        .s_axi_tready (chk_tready),
        .s_info       (1'b0),
        .m_axi_tdata  (pf_tdata),
        .m_axi_tkeep  (pf_tkeep),
        .m_axi_tvalid (pf_tvalid),
        .m_axi_tlast  (pf_tlast),
        .m_axi_tready (pf_tready),
        .m_info       (pf_info),
        .m_length     (pf_length),
        .level        (),
        .frames       ()
    );

    //-------------------------------------------
    // Eth parser and demux: IPv4 on 0, ARP on 1
    //-------------------------------------------
    logic [63:0]         ethp_tdata;     // eth payload stream
    logic [7:0]          ethp_tkeep;     // lanes of the last beat
    logic                ethp_tuser;     // receive drop flag
    logic                ethp_tvalid;    // beat valid
    logic                ethp_tlast;     // last payload beat
    logic                ethp_tready;    // demux ready
    logic [1:0]          ethp_sel;       // demux select, 2 the discard code
    logic [47:0]         ethp_dst_mac;   // frame destination MAC, unused
    logic [47:0]         ethp_src_mac;   // requester MAC, rides to the ICMP echo
    logic [15:0]         ethp_ethertype; // decoded EtherType, unused
    logic [LENGTH_W-1:0] ethp_length;    // payload length, unused

    logic [127:0]        ethd_tdata;     // demux outputs, IPv4 low word, ARP high
    logic [15:0]         ethd_tkeep;     // per-output lanes
    logic [1:0]          ethd_tuser;     // per-output drop flags
    logic [1:0]          ethd_tvalid;    // per-output valids
    logic [1:0]          ethd_tlast;     // per-output lasts
    logic [1:0]          ethd_tready;    // per-output readies
    logic                ethd_info;      // unused side-band word

    axi_stream_eth_parser_64b
    #(
        .NB_ETHERTYPES    (2),
        .ETHERTYPES       ({16'h0806, 16'h0800}),
        .LENGTH_WIDTH     (LENGTH_W),
        .ACCEPT_MULTICAST (0)
    )
    axi_stream_eth_parser_64b_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .local_mac    (local_mac),
        .promiscuous  (1'b0),
        .s_axi_tdata  (pf_tdata),
        .s_axi_tkeep  (pf_tkeep),
        .s_axi_tuser  (1'b0),
        .s_axi_tvalid (pf_tvalid),
        .s_axi_tlast  (pf_tlast),
        .s_axi_tready (pf_tready),
        .s_length     (pf_length),
        .m_axi_tdata  (ethp_tdata),
        .m_axi_tkeep  (ethp_tkeep),
        .m_axi_tuser  (ethp_tuser),
        .m_axi_tvalid (ethp_tvalid),
        .m_axi_tlast  (ethp_tlast),
        .m_axi_tready (ethp_tready),
        .m_sel        (ethp_sel),
        .m_dst_mac    (ethp_dst_mac),
        .m_src_mac    (ethp_src_mac),
        .m_ethertype  (ethp_ethertype),
        .m_length     (ethp_length)
    );

    axi_stream_packet_demux
    #(
        .NB_OUTPUTS (2),
        .DATA_WIDTH (64),
        .INFO_WIDTH (1),
        .KEEP_WIDTH (8)
    )
    axi_stream_eth_demux_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .s_axi_tdata  (ethp_tdata),
        .s_axi_tkeep  (ethp_tkeep),
        .s_axi_tuser  (ethp_tuser),
        .s_axi_tvalid (ethp_tvalid),
        .s_axi_tlast  (ethp_tlast),
        .s_axi_tready (ethp_tready),
        .s_sel        (ethp_sel),
        .s_info       (1'b0),
        .m_axi_tdata  (ethd_tdata),
        .m_axi_tkeep  (ethd_tkeep),
        .m_axi_tuser  (ethd_tuser),
        .m_axi_tvalid (ethd_tvalid),
        .m_axi_tlast  (ethd_tlast),
        .m_axi_tready (ethd_tready),
        .m_info       (ethd_info)
    );

    //-------------------------------------------
    // ARP responder on demux output 1
    //-------------------------------------------
    logic [63:0] arp_tdata;   // ARP reply stream
    logic [7:0]  arp_tkeep;   // lanes of the last beat
    logic        arp_tuser;   // constant zero
    logic        arp_tvalid;  // beat valid
    logic        arp_tlast;   // last reply beat
    logic        arp_tready;  // packet mux grant

    axi_stream_eth_arp_64b axi_stream_eth_arp_64b_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .local_mac    (local_mac),
        .local_ip     (local_ip),
        .s_axi_tdata  (ethd_tdata[127:64]),
        .s_axi_tkeep  (ethd_tkeep[15:8]),
        .s_axi_tuser  (ethd_tuser[1]),
        .s_axi_tvalid (ethd_tvalid[1]),
        .s_axi_tlast  (ethd_tlast[1]),
        .s_axi_tready (ethd_tready[1]),
        .m_axi_tdata  (arp_tdata),
        .m_axi_tkeep  (arp_tkeep),
        .m_axi_tuser  (arp_tuser),
        .m_axi_tvalid (arp_tvalid),
        .m_axi_tlast  (arp_tlast),
        .m_axi_tready (arp_tready),
        .learn_valid  (learn_valid),
        .learn_mac    (learn_mac),
        .learn_ip     (learn_ip)
    );

    //-------------------------------------------
    // IPv4 parser, demux and the ICMP echo on
    // demux output 0
    //-------------------------------------------
    logic [63:0] ipp_tdata;     // L4 payload stream
    logic [7:0]  ipp_tkeep;     // lanes of the last beat
    logic        ipp_tuser;     // receive drop flag
    logic        ipp_tvalid;    // beat valid
    logic        ipp_tlast;     // last payload beat
    logic        ipp_tready;    // demux ready
    logic        ipp_sel;       // demux select, 1 the discard code
    logic [31:0] ipp_src_ip;    // requester IP side-band
    logic [31:0] ipp_dst_ip;    // destination IP side-band
    logic [7:0]  ipp_protocol;  // decoded protocol, unused
    logic [15:0] ipp_length;    // L4 payload length side-band

    logic [63:0] ipd_tdata;     // demux output, the ICMP message
    logic [7:0]  ipd_tkeep;     // lanes of the last beat
    logic        ipd_tuser;     // drop flag
    logic        ipd_tvalid;    // beat valid
    logic        ipd_tlast;     // last message beat
    logic        ipd_tready;    // ICMP echo ready
    logic        ipd_info;      // unused side-band word

    logic [63:0] icmp_tdata;    // echo reply stream
    logic [7:0]  icmp_tkeep;    // lanes of the last beat
    logic        icmp_tuser;    // constant zero
    logic        icmp_tvalid;   // beat valid
    logic        icmp_tlast;    // last reply beat
    logic        icmp_tready;   // packet mux grant

    axi_stream_ipv4_parser_64b
    #(
        .NB_PROTOCOLS (1),
        .PROTOCOLS    (8'h01)
    )
    axi_stream_ipv4_parser_64b_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .local_ip     (local_ip),
        .s_axi_tdata  (ethd_tdata[63:0]),
        .s_axi_tkeep  (ethd_tkeep[7:0]),
        .s_axi_tuser  (ethd_tuser[0]),
        .s_axi_tvalid (ethd_tvalid[0]),
        .s_axi_tlast  (ethd_tlast[0]),
        .s_axi_tready (ethd_tready[0]),
        .m_axi_tdata  (ipp_tdata),
        .m_axi_tkeep  (ipp_tkeep),
        .m_axi_tuser  (ipp_tuser),
        .m_axi_tvalid (ipp_tvalid),
        .m_axi_tlast  (ipp_tlast),
        .m_axi_tready (ipp_tready),
        .m_sel        (ipp_sel),
        .m_src_ip     (ipp_src_ip),
        .m_dst_ip     (ipp_dst_ip),
        .m_protocol   (ipp_protocol),
        .m_length     (ipp_length)
    );

    axi_stream_packet_demux
    #(
        .NB_OUTPUTS (1),
        .DATA_WIDTH (64),
        .INFO_WIDTH (1),
        .KEEP_WIDTH (8)
    )
    axi_stream_ip_demux_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .s_axi_tdata  (ipp_tdata),
        .s_axi_tkeep  (ipp_tkeep),
        .s_axi_tuser  (ipp_tuser),
        .s_axi_tvalid (ipp_tvalid),
        .s_axi_tlast  (ipp_tlast),
        .s_axi_tready (ipp_tready),
        .s_sel        (ipp_sel),
        .s_info       (1'b0),
        .m_axi_tdata  (ipd_tdata),
        .m_axi_tkeep  (ipd_tkeep),
        .m_axi_tuser  (ipd_tuser),
        .m_axi_tvalid (ipd_tvalid),
        .m_axi_tlast  (ipd_tlast),
        .m_axi_tready (ipd_tready),
        .m_info       (ipd_info)
    );

    // The requester MAC rides from the eth parser around the IPv4
    // layer: the chain is strictly serialized while a frame is in
    // flight, so the side-band cannot change before the sample
    axi_stream_icmp_echo_64b
    #(
        .LOG2_DEPTH (LOG2_ICMP_DEPTH)
    )
    axi_stream_icmp_echo_64b_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .local_mac    (local_mac),
        .local_ip     (local_ip),
        .s_axi_tdata  (ipd_tdata),
        .s_axi_tkeep  (ipd_tkeep),
        .s_axi_tuser  (ipd_tuser),
        .s_axi_tvalid (ipd_tvalid),
        .s_axi_tlast  (ipd_tlast),
        .s_axi_tready (ipd_tready),
        .s_src_ip     (ipp_src_ip),
        .s_dst_ip     (ipp_dst_ip),
        .s_length     (ipp_length),
        .s_src_mac    (ethp_src_mac),
        .m_axi_tdata  (icmp_tdata),
        .m_axi_tkeep  (icmp_tkeep),
        .m_axi_tuser  (icmp_tuser),
        .m_axi_tvalid (icmp_tvalid),
        .m_axi_tlast  (icmp_tlast),
        .m_axi_tready (icmp_tready)
    );

    //-------------------------------------------
    // Transmit merge and FCS
    //-------------------------------------------
    logic [63:0] mux_tdata;   // merged reply stream
    logic [7:0]  mux_tkeep;   // lanes of the last beat
    logic        mux_tuser;   // abort flag, forwarded
    logic        mux_tvalid;  // beat valid
    logic        mux_tlast;   // last frame beat
    logic        mux_tready;  // FCS generator ready
    logic        mux_info;    // unused side-band word

    axi_stream_packet_mux
    #(
        .NB_INPUTS  (2),
        .DATA_WIDTH (64),
        .INFO_WIDTH (1),
        .KEEP_WIDTH (8)
    )
    axi_stream_packet_mux_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .s_axi_tdata  ({icmp_tdata, arp_tdata}),
        .s_axi_tkeep  ({icmp_tkeep, arp_tkeep}),
        .s_axi_tuser  ({icmp_tuser, arp_tuser}),
        .s_axi_tvalid ({icmp_tvalid, arp_tvalid}),
        .s_axi_tlast  ({icmp_tlast, arp_tlast}),
        .s_axi_tready ({icmp_tready, arp_tready}),
        .s_info       (2'b00),
        .m_axi_tdata  (mux_tdata),
        .m_axi_tkeep  (mux_tkeep),
        .m_axi_tuser  (mux_tuser),
        .m_axi_tvalid (mux_tvalid),
        .m_axi_tlast  (mux_tlast),
        .m_axi_tready (mux_tready),
        .m_info       (mux_info)
    );

    axi_stream_eth_fcs_gen_64b
    #(
        .MIN_FRAME_BYTES (60)
    )
    axi_stream_eth_fcs_gen_64b_inst
    (
        .clock        (clock),
        .sreset       (sreset),
        .s_axi_tdata  (mux_tdata),
        .s_axi_tkeep  (mux_tkeep),
        .s_axi_tuser  (mux_tuser),
        .s_axi_tvalid (mux_tvalid),
        .s_axi_tlast  (mux_tlast),
        .s_axi_tready (mux_tready),
        .m_axi_tdata  (m_axi_tdata),
        .m_axi_tkeep  (m_axi_tkeep),
        .m_axi_tuser  (m_axi_tuser),
        .m_axi_tvalid (m_axi_tvalid),
        .m_axi_tlast  (m_axi_tlast),
        .m_axi_tready (m_axi_tready)
    );

endmodule

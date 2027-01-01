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
// Title         : AXI Stream Head Trim
//-----------------------------------------------------------------------------
// File          : axi_stream_head_trim.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-31
// Last modified : 2026-12-31
//-----------------------------------------------------------------------------
// Description: Removes the first s_offset lanes of every frame and
// packs what follows down to lane 0: the frame that leaves is the frame
// that came in without its head, on full beats again. This is what
// takes a header of a size known only at run time off a wide stream, or
// realigns data read from an address that was not a multiple of the
// word.
//
// A lane is DATA_WIDTH / KEEP_WIDTH bits, lane 0 in the low bits, and
// the first lane of a frame is lane 0 of its first beat. tkeep is read
// on the last beat only, where the lanes held start from lane 0; every
// other beat is full. s_offset is read with the first beat of a frame
// and may take any value from 0 to KEEP_WIDTH - 1.
//
// One beat is held: an output beat joins the top lanes of the beat held
// with the low lanes of the beat at the input, so it waits for that
// beat unless the frame is over or the offset is zero. Throughput is a
// beat per cycle. The output frame is a beat shorter than the input
// when the last input beat fits in the lanes the shift freed. A frame
// of s_offset lanes or fewer leaves nothing and is dropped without a
// beat.
//
// m_axi_tuser is the OR of the tuser of the input beats an output beat
// takes lanes from. Lanes above the last one kept hold no defined
// value. tdata and tvalid at the output follow the input without a
// register, and s_axi_tready follows m_axi_tready: put an
// axi_stream_reg_slice on either side to cut those paths.

`timescale 1 ns / 100 ps

module axi_stream_head_trim #(
    parameter int DATA_WIDTH = 64,
    parameter int KEEP_WIDTH = 8,  // lanes of a beat, two at least
    parameter int USER_WIDTH = 1
)(
    input logic                          clock,
    input logic                          sreset,

    // Lanes to remove from the head of the frame, read with its first beat
    input logic [$clog2(KEEP_WIDTH)-1:0] s_offset,

    // AXI Stream input
    input logic [DATA_WIDTH-1:0]         s_axi_tdata,
    input logic [KEEP_WIDTH-1:0]         s_axi_tkeep,
    input logic [USER_WIDTH-1:0]         s_axi_tuser,
    input logic                          s_axi_tvalid,
    input logic                          s_axi_tlast,
    output logic                         s_axi_tready,

    // AXI Stream output
    output logic [DATA_WIDTH-1:0]        m_axi_tdata,
    output logic [KEEP_WIDTH-1:0]        m_axi_tkeep,
    output logic [USER_WIDTH-1:0]        m_axi_tuser,
    output logic                         m_axi_tvalid,
    output logic                         m_axi_tlast,
    input logic                          m_axi_tready
);

    localparam int LANE_W = DATA_WIDTH / KEEP_WIDTH;
    localparam int OFF_W  = $clog2(KEEP_WIDTH);
    localparam int CNT_W  = $clog2(KEEP_WIDTH + 1);

    logic                    first;     // the next input beat starts a frame
    logic                    q_valid;   // a beat is held
    logic                    q_last;    // it is the last of its frame
    logic [DATA_WIDTH-1:0]   q_data;
    logic [CNT_W-1:0]        q_lanes;   // lanes it holds, the trimmed ones included
    logic [USER_WIDTH-1:0]   q_user;
    logic [OFF_W-1:0]        offset_q;  // offset of the frame of the beat held

    logic [CNT_W-1:0]        s_lanes;   // lanes a last input beat holds
    logic                    joined;    // the output takes its top lanes from the input
    logic                    absorbed;  // the input beat ends the frame within the output beat
    logic                    runt;      // a whole frame that fits in the lanes to remove
    logic [CNT_W-1:0]        m_lanes;   // lanes of a last output beat
    logic [2*DATA_WIDTH-1:0] window;    // the beat held, the input beat above it
    logic                    s_accept;
    logic                    m_accept;

    //-------------------------------------------
    // Input beat
    //-------------------------------------------
    // Only a last beat is asked for its count
    always_comb begin
        s_lanes = '0;
        for (int l = 0; l < KEEP_WIDTH; l++) begin
            s_lanes = s_lanes + CNT_W'(s_axi_tkeep[l]);
        end
    end

    assign runt = first && s_axi_tlast && s_lanes <= CNT_W'(s_offset);

    // The input moves with the output, and into an empty register
    assign s_axi_tready = !q_valid || m_axi_tready;

    assign s_accept = s_axi_tvalid && s_axi_tready;
    assign m_accept = m_axi_tvalid && m_axi_tready;

    //-------------------------------------------
    // Output beat
    //-------------------------------------------
    assign joined   = q_valid && !q_last && offset_q != '0;
    assign absorbed = joined && s_axi_tlast && s_lanes <= CNT_W'(offset_q);

    assign m_axi_tvalid = q_valid && (!joined || s_axi_tvalid);
    assign m_axi_tlast  = q_last || absorbed;

    // Nothing above the last beat of a frame: the input may change
    // under it while the output waits
    assign window      = {q_last ? DATA_WIDTH'(0) : s_axi_tdata, q_data};
    assign m_axi_tdata = DATA_WIDTH'(window >> (offset_q * LANE_W));

    assign m_axi_tuser = q_user | (joined ? s_axi_tuser : '0);

    always_comb begin
        if (q_last) begin
            m_lanes = q_lanes - CNT_W'(offset_q);
        end
        else begin
            m_lanes = CNT_W'(KEEP_WIDTH) - CNT_W'(offset_q) + s_lanes;
        end

        m_axi_tkeep = '1;
        if (m_axi_tlast) begin
            for (int l = 0; l < KEEP_WIDTH; l++) begin
                m_axi_tkeep[l] = CNT_W'(l) < m_lanes;
            end
        end
    end

    //-------------------------------------------
    // Held beat
    //-------------------------------------------
    always_ff @(posedge clock) begin
        if (sreset) begin
            first   <= 1'b1;
            q_valid <= 1'b0;
        end
        else begin
            if (m_accept) begin
                q_valid <= 1'b0;
            end
            if (s_accept) begin
                first <= s_axi_tlast;
                if (!absorbed && !runt) begin
                    q_valid <= 1'b1;
                end
            end
        end
    end

    always_ff @(posedge clock) begin
        if (s_accept) begin
            q_data  <= s_axi_tdata;
            q_last  <= s_axi_tlast;
            q_lanes <= s_lanes;
            q_user  <= s_axi_tuser;
            if (first) begin
                offset_q <= s_offset;
            end
        end
    end

endmodule

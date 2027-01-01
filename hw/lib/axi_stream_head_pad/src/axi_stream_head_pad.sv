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
// Title         : AXI Stream Head Pad
//-----------------------------------------------------------------------------
// File          : axi_stream_head_pad.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-31
// Last modified : 2026-12-31
//-----------------------------------------------------------------------------
// Description: Inserts s_offset lanes of zeros at the head of every
// frame and moves what follows up by as many lanes: the reverse of
// axi_stream_head_trim. This is what makes room on a wide stream for a
// header of a size known only at run time, or lines data up with an
// address that is not a multiple of the word before it is written.
//
// A lane is DATA_WIDTH / KEEP_WIDTH bits, lane 0 in the low bits, and
// the first lane of a frame is lane 0 of its first beat. tkeep is read
// on the last beat only, where the lanes held start from lane 0; every
// other beat is full. s_offset is read with the first beat of a frame
// and may take any value from 0 to KEEP_WIDTH - 1.
//
// An output beat joins the top lanes of the previous input beat with
// the low lanes of the current one, so nothing waits. When the last
// input beat does not fit in what the shift leaves of the output beat,
// the frame gets one beat more and the input waits a cycle for it:
// throughput is a beat per cycle but for that one.
//
// m_axi_tuser is the OR of the tuser of the input beats an output beat
// takes lanes from. Lanes above the last one kept hold no defined
// value. The output follows the input without a register, and
// s_axi_tready follows m_axi_tready: put an axi_stream_reg_slice on
// either side to cut those paths.

`timescale 1 ns / 100 ps

module axi_stream_head_pad #(
    parameter int DATA_WIDTH = 64,
    parameter int KEEP_WIDTH = 8,  // lanes of a beat, two at least
    parameter int USER_WIDTH = 1
)(
    input logic                          clock,
    input logic                          sreset,

    // Lanes to insert at the head of the frame, read with its first beat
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

    logic                                  head;      // the next input beat starts a frame
    logic                                  flush;     // the lanes the last beat left behind are owed
    logic [KEEP_WIDTH-1:0][LANE_W-1:0]     c_lane;    // the previous input beat
    logic [KEEP_WIDTH-1:0]                 c_keep;
    logic [USER_WIDTH-1:0]                 c_user;
    logic [OFF_W-1:0]                      offset_q;  // offset of the frame under way

    logic [OFF_W-1:0]                      offset;    // offset of the frame of the output beat
    logic [KEEP_WIDTH-1:0][LANE_W-1:0]     s_lane;
    logic [KEEP_WIDTH-1:0][LANE_W-1:0]     m_lane;
    logic                                  spill;     // past the output beat: one beat more
    logic                                  s_accept;

    //-------------------------------------------
    // Input beat
    //-------------------------------------------
    assign s_lane = s_axi_tdata;
    assign offset = head ? s_offset : offset_q;

    // The lanes held start from lane 0, so the last beat goes past the
    // output beat when it holds the first lane the shift pushes out.
    always_comb begin
        spill = 1'b0;
        for (int o = 1; o < KEEP_WIDTH; o++) begin
            if (offset == OFF_W'(o)) begin
                spill = s_axi_tlast && s_axi_tkeep[KEEP_WIDTH-o];
            end
        end
    end

    assign s_axi_tready = m_axi_tready && !flush;
    assign s_accept     = s_axi_tvalid && s_axi_tready;

    //-------------------------------------------
    // Output beat
    //-------------------------------------------
    assign m_axi_tvalid = s_axi_tvalid || flush;
    assign m_axi_tlast  = flush || (s_axi_tlast && !spill);

    // Output lane l is input lane l - offset, and below the offset the
    // lane the previous beat left behind: for each offset a lane has
    // one source, so a lane is one multiplexer and no shifter. The
    // head of a frame has zeros below it, not the frame before, and
    // nothing comes above the beat owed: the input may change under
    // it while the output waits.
    always_comb begin
        for (int l = 0; l < KEEP_WIDTH; l++) begin
            m_lane[l]      = '0;
            m_axi_tkeep[l] = 1'b0;
            for (int o = 0; o < KEEP_WIDTH; o++) begin
                if (offset == OFF_W'(o)) begin
                    if (l >= o) begin
                        m_lane[l]      = flush ? '0 : s_lane[l-o];
                        m_axi_tkeep[l] = !flush && (!s_axi_tlast || s_axi_tkeep[l-o]);
                    end
                    else begin
                        m_lane[l]      = head ? '0 : c_lane[KEEP_WIDTH+l-o];
                        m_axi_tkeep[l] = !flush || c_keep[KEEP_WIDTH+l-o];
                    end
                end
            end
        end
    end

    assign m_axi_tdata = m_lane;

    always_comb begin
        if (flush) begin
            m_axi_tuser = c_user;
        end
        else if (head || offset == '0) begin
            m_axi_tuser = s_axi_tuser;
        end
        else begin
            m_axi_tuser = s_axi_tuser | c_user;
        end
    end

    //-------------------------------------------
    // Previous beat
    //-------------------------------------------
    always_ff @(posedge clock) begin
        if (sreset) begin
            head  <= 1'b1;
            flush <= 1'b0;
        end
        else begin
            if (flush && m_axi_tready) begin
                flush <= 1'b0;
                head  <= 1'b1;
            end
            if (s_accept) begin
                flush <= spill;
                head  <= s_axi_tlast && !spill;
            end
        end
    end

    always_ff @(posedge clock) begin
        if (s_accept) begin
            c_lane <= s_lane;
            c_keep <= s_axi_tkeep;
            c_user <= s_axi_tuser;
            if (head) begin
                offset_q <= s_offset;
            end
        end
    end

endmodule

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
// Title         : TCP Transmit Ring, 64-bit streams
//-----------------------------------------------------------------------------
// File          : tcp_tx_ring_64b.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: The transmit buffer of the 64-bit TCP socket: a ring of
// 2**LOG2_DEPTH bytes addressed to the byte, written and read eight
// bytes a cycle wherever they start. A TCP sequence number counts
// bytes, so what the application writes a beat at a time is cut into
// segments, and sent again, from any byte.
//
// The ring is eight memories, one a lane, of a byte a word. The byte
// at address a is in lane a % 8 at word a / 8, so eight bytes in a
// row from any address are one word of each lane, the lanes under
// a % 8 a word further, and a rotation by a % 8 lanes puts them in
// order. Nothing is ever shifted across two cycles.
//
// Write: wr_en stores the lanes of wr_data that wr_keep marks, a run
// from lane 0, at wr_addr and the bytes that follow.
//
// Read: rd_start, taken when rd_busy is low, streams the rd_len bytes
// from rd_addr on m_axi_*, eight a beat from lane 0, tkeep and tlast
// on the last. rd_len is one at least. A beat a cycle while the sink
// is ready, the first one a cycle after rd_start. Only bytes written
// in an earlier cycle may be read.
//
// Addresses wrap at the size of the ring; nothing here knows what is
// in use.

`timescale 1 ns / 100 ps

module tcp_tx_ring_64b #(
    parameter int LOG2_DEPTH = 11  // ring size in bytes, log2, 4 at least
)(
    input logic                  clock,
    input logic                  sreset,

    // Write: the lanes kept, at a byte address
    input logic                  wr_en,
    input logic [LOG2_DEPTH-1:0] wr_addr,
    input logic [63:0]           wr_data,
    input logic [7:0]            wr_keep,

    // Read request: rd_len bytes from a byte address
    input logic                  rd_start,
    input logic [LOG2_DEPTH-1:0] rd_addr,
    input logic [15:0]           rd_len,
    output logic                 rd_busy,

    // AXI Stream output: the bytes asked for
    output logic [63:0]          m_axi_tdata,
    output logic [7:0]           m_axi_tkeep,
    output logic                 m_axi_tvalid,
    output logic                 m_axi_tlast,
    input logic                  m_axi_tready
);

    localparam int WORD_W = LOG2_DEPTH - 3;

    logic              valid_q;   // a beat is on the output
    logic [2:0]        off_q;     // lane of the first byte of the read under way
    logic [WORD_W-1:0] word_q;    // word of the next beat
    logic [15:0]       rem_q;     // bytes left, those on the output included
    logic              take;      // a read is accepted
    logic              advance;   // the output beat leaves and another follows
    logic              rd_en;
    logic [2:0]        rd_off;
    logic [WORD_W-1:0] rd_word;
    logic [7:0]        lane_q [8]; // the byte read of each lane

    // A lane under the one a run starts on holds its byte a word
    // further. A function, so that lane 7, which never is, does not
    // read as a constant comparison
    function automatic logic wraps(input logic [2:0] lane, input logic [2:0] first);
        return lane < first;
    endfunction

    assign take    = rd_start && !valid_q;
    assign advance = valid_q && m_axi_tready && !m_axi_tlast;
    assign rd_en   = take || advance;
    assign rd_off  = take ? rd_addr[2:0] : off_q;
    assign rd_word = take ? rd_addr[LOG2_DEPTH-1:3] : word_q;

    for (genvar g = 0; g < 8; g++) begin : gen_lane
        logic [7:0]        mem [0:2**WORD_W-1];
        logic [2:0]        src;      // the input lane stored in this one
        logic [WORD_W-1:0] waddr;
        logic [WORD_W-1:0] raddr;

        assign src   = 3'(g) - wr_addr[2:0];
        assign waddr = wr_addr[LOG2_DEPTH-1:3] + WORD_W'(wraps(3'(g), wr_addr[2:0]));
        assign raddr = rd_word + WORD_W'(wraps(3'(g), rd_off));

        always_ff @(posedge clock) begin
            if (wr_en && wr_keep[src]) begin
                mem[waddr] <= wr_data[8*src +: 8];
            end
            if (rd_en) begin
                lane_q[g] <= mem[raddr];
            end
        end
    end

    always_ff @(posedge clock) begin
        if (sreset) begin
            valid_q <= 1'b0;
        end
        else if (take) begin
            valid_q <= 1'b1;
        end
        else if (valid_q && m_axi_tready && m_axi_tlast) begin
            valid_q <= 1'b0;
        end
    end

    always_ff @(posedge clock) begin
        if (take) begin
            off_q  <= rd_addr[2:0];
            word_q <= rd_addr[LOG2_DEPTH-1:3] + WORD_W'(1);
            rem_q  <= rd_len;
        end
        else if (advance) begin
            word_q <= word_q + WORD_W'(1);
            rem_q  <= rem_q - 16'd8;
        end
    end

    // Output lane l is the lane the read started on, l further
    always_comb begin
        for (int l = 0; l < 8; l++) begin
            m_axi_tdata[8*l +: 8] = lane_q[3'(l) + off_q];
            m_axi_tkeep[l]        = 16'(l) < rem_q;
        end
    end

    assign m_axi_tvalid = valid_q;
    assign m_axi_tlast  = rem_q <= 16'd8;
    assign rd_busy      = valid_q;

endmodule

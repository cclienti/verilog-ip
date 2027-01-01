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
// Title         : AXI Stream Ethernet FCS Checker, 64-bit stream
//-----------------------------------------------------------------------------
// Description: axi_stream_eth_fcs_check on a 64-bit stream, for 10G
// Ethernet: verifies and strips the FCS of a frame, eight bytes a beat.
// Byte n of a frame is in beat n / 8, lane n % 8, lane 0 in the low bits;
// tkeep is read on the last beat only, where the lanes held start from
// lane 0, and every other beat is full.
//
// The four FCS bytes end the frame, so they sit in the last beat alone
// when it holds more than four bytes, and reach back into the beat
// before it otherwise. One beat is therefore held back: it leaves when
// the next one shows it is not the end, or once its own lanes are cut.
//
//   last beat of 5..8 bytes: it is held in turn and leaves as the last
//                            beat, four lanes shorter
//   last beat of 1..4 bytes: consumed without an output beat; the beat
//                            held becomes the last, cut to 4 + n lanes
//
// The CRC runs over every byte received, FCS included, and a good frame
// leaves the constant residue in the register. The verdict is read from
// that register on the last output beat, at least one cycle after the
// last input beat: no path from the input data to m_axi_tuser.
//
// m_axi_tuser with m_axi_tlast flags a frame to drop: wrong FCS, or
// s_axi_tuser on any beat. A frame of four bytes or fewer has no
// payload and is dropped silently.

`timescale 1 ns / 100 ps

module axi_stream_eth_fcs_check_64b (
    input logic         clock,
    input logic         sreset,

    // AXI Stream input, the frame with its FCS
    input logic [63:0]  s_axi_tdata,
    input logic [7:0]   s_axi_tkeep,
    input logic         s_axi_tuser,
    input logic         s_axi_tvalid,
    input logic         s_axi_tlast,
    output logic        s_axi_tready,

    // AXI Stream output, the frame without its FCS
    output logic [63:0] m_axi_tdata,
    output logic [7:0]  m_axi_tkeep,
    output logic        m_axi_tuser,
    output logic        m_axi_tvalid,
    output logic        m_axi_tlast,
    input logic         m_axi_tready
);

    // CRC register after a frame and its own FCS, seed all ones
    localparam logic [31:0] RESIDUE = 32'hDEBB20E3;

    logic        q_valid;    // a beat is held
    logic        q_final;    // it is the last of its frame, lanes cut
    logic [63:0] q_data;
    logic [7:0]  q_keep;
    logic        in_frame;   // the first beat of the frame went by
    logic        err_q;      // sticky input tuser
    logic [31:0] crc;
    logic [31:0] crc_next;
    logic [7:0]  keep_in;    // lanes of the input beat
    logic        short_last; // last beat of four bytes or fewer
    logic        s_accept;
    logic        m_accept;

    assign keep_in    = s_axi_tlast ? s_axi_tkeep : 8'hFF;
    assign short_last = s_axi_tlast && !s_axi_tkeep[4];

    //-------------------------------------------
    // Handshake: one beat held back
    //-------------------------------------------
    // The beat held leaves on its own once final, with the next beat
    // otherwise -- unless that one only carries the end of the FCS
    assign s_axi_tready = !q_valid || m_axi_tready;
    assign m_axi_tvalid = q_valid && (q_final || (s_axi_tvalid && !short_last));

    assign s_accept = s_axi_tvalid && s_axi_tready;
    assign m_accept = m_axi_tvalid && m_axi_tready;

    always_ff @(posedge clock) begin
        if (sreset) begin
            q_valid  <= 1'b0;
            q_final  <= 1'b0;
            in_frame <= 1'b0;
        end
        else begin
            if (m_accept) begin
                q_valid <= 1'b0;
                q_final <= 1'b0;
            end
            if (s_accept) begin
                in_frame <= !s_axi_tlast;
                if (!short_last) begin
                    // Held in turn; a last beat loses the FCS lanes
                    q_valid <= 1'b1;
                    q_final <= s_axi_tlast;
                    q_data  <= s_axi_tdata;
                    q_keep  <= s_axi_tlast ? {4'h0, s_axi_tkeep[7:4]} : 8'hFF;
                end
                else if (in_frame) begin
                    // The FCS started in the beat held: cut it there
                    q_final <= 1'b1;
                    q_keep  <= {s_axi_tkeep[3:0], 4'hF};
                end
                // else a frame of four bytes or fewer: nothing to emit
            end
        end
    end

    //-------------------------------------------
    // CRC over every byte, and the error flag
    //-------------------------------------------
    crc32_lanes
    #(
        .LANES (8)
    )
    crc32_lanes_inst
    (
        .crc_in  (in_frame ? crc : 32'hFFFFFFFF),
        .data    (s_axi_tdata),
        .keep    (keep_in),
        .crc_out (crc_next)
    );

    // A new frame can only start as the last beat of the previous one
    // leaves, so both registers hold its verdict for as long as needed
    always_ff @(posedge clock) begin
        if (s_accept) begin
            crc   <= crc_next;
            err_q <= (in_frame && err_q) || s_axi_tuser;
        end
    end

    assign m_axi_tdata = q_data;
    assign m_axi_tkeep = q_keep;
    assign m_axi_tlast = q_final;
    assign m_axi_tuser = q_final && (crc != RESIDUE || err_q);

endmodule

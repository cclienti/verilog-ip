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
// Title         : AXI Stream Ethernet FCS Generator, 64-bit stream
//-----------------------------------------------------------------------------
// Description: axi_stream_eth_fcs_gen on a 64-bit stream, for 10G
// Ethernet: pads a frame to MIN_FRAME_BYTES and appends its FCS, eight
// bytes a beat. Byte n of a frame is in beat n / 8, lane n % 8, lane 0
// in the low bits; tkeep is read on the last beat only, where the lanes
// held start from lane 0, and every other beat is full.
//
// Every beat goes through one register, and the CRC register always
// covers the frame up to the beat held there. The FCS is then written
// behind the last byte on the way out:
//
//   last beat of 1..4 bytes: the FCS fits, the beat leaves 4 lanes
//                            longer and ends the frame
//   last beat of 5..8 bytes: the FCS starts in it and a beat of 1..4
//                            lanes follows with the rest
//
// A frame shorter than MIN_FRAME_BYTES is padded with zeros: its last
// beat is completed, whole beats of zeros follow while the input waits,
// and the beat holding byte MIN_FRAME_BYTES - 1 takes the FCS. With the
// default of 60 that beat holds four bytes, so every padded frame is
// exactly eight full beats.
//
// A beat with s_axi_tuser set aborts the frame: from that beat on the
// input passes through, tuser and tlast included, and neither padding
// nor FCS is appended.

`timescale 1 ns / 100 ps

module axi_stream_eth_fcs_gen_64b #(
    parameter int MIN_FRAME_BYTES = 60  // frame length before FCS, 0 disables padding
)(
    input logic         clock,
    input logic         sreset,

    // AXI Stream input, the frame from the destination MAC on
    input logic [63:0]  s_axi_tdata,
    input logic [7:0]   s_axi_tkeep,
    input logic         s_axi_tuser,
    input logic         s_axi_tvalid,
    input logic         s_axi_tlast,
    output logic        s_axi_tready,

    // AXI Stream output, the frame with padding and FCS appended
    output logic [63:0] m_axi_tdata,
    output logic [7:0]  m_axi_tkeep,
    output logic        m_axi_tuser,
    output logic        m_axi_tvalid,
    output logic        m_axi_tlast,
    input logic         m_axi_tready
);

    // The beat holding the last byte of a padded frame, and the lanes it
    // holds before the FCS, 1 to 8
    localparam bit         PAD_EN    = MIN_FRAME_BYTES > 0;
    localparam int         PAD_BEAT  = PAD_EN ? (MIN_FRAME_BYTES - 1) / 8 : 0;
    localparam int         PAD_LANES = PAD_EN ? MIN_FRAME_BYTES - 8*PAD_BEAT : 8;
    localparam logic [7:0] PAD_KEEP  = 8'((1 << PAD_LANES) - 1);
    // Wide enough to hold PAD_BEAT + 1, the saturation value
    localparam int         IDX_W     = $clog2(PAD_BEAT + 2);

    typedef enum logic [1:0] {
        PLAIN, // a full beat, not the last
        FCS,   // the last data beat: the FCS goes behind its lanes
        TAIL   // a last beat sent as held: end of the FCS, or of an aborted frame
    } kind_t;

    logic             q_valid;
    kind_t            q_kind;
    logic [63:0]      q_data;     // lanes not held are zero
    logic [7:0]       q_keep;     // lanes held, the FCS not counted
    logic             q_user;

    logic [IDX_W-1:0] beat_idx;   // index of the next beat, saturates past PAD_BEAT
    logic             sof;        // the next beat starts a frame
    logic             aborted;    // tuser went by, the frame passes through
    logic             pad_pending;// beats of zeros are owed
    logic [31:0]      crc;
    logic [31:0]      crc_next;

    logic [7:0]       keep_in;    // lanes of the input beat
    logic [63:0]      data_in;    // input beat, lanes not held zeroed
    logic             dead;       // input beat of an aborted frame
    logic             at_pad_beat;
    logic             short_last; // last beat of a frame to pad
    logic [7:0]       load_keep;  // lanes the beat loaded counts in the frame
    logic             q_move;     // the register can load
    logic             fcs_over;   // the beat held has more than four lanes, its FCS runs over
    logic             straddle;   // the end of that FCS takes the register next
    logic             s_accept;
    logic             frame_end;  // the input beat is the last one loaded for its frame

    assign keep_in = s_axi_tlast ? s_axi_tkeep : 8'hFF;

    always_comb begin
        for (int l = 0; l < 8; l++) begin
            data_in[8*l +: 8] = keep_in[l] ? s_axi_tdata[8*l +: 8] : 8'h00;
        end
    end

    assign dead        = s_axi_tuser || aborted;
    assign at_pad_beat = beat_idx == IDX_W'(PAD_BEAT);
    assign short_last  = PAD_EN && s_axi_tlast && !dead
                         && (beat_idx < IDX_W'(PAD_BEAT)
                             || (at_pad_beat && !keep_in[PAD_LANES-1]));

    //-------------------------------------------
    // Handshake: the input waits while the end
    // of an FCS or padding takes the register
    //-------------------------------------------
    assign q_move       = !q_valid || m_axi_tready;
    assign straddle     = q_valid && q_kind == FCS && fcs_over;
    assign s_axi_tready = q_move && !straddle && !pad_pending;
    assign s_accept     = s_axi_tvalid && s_axi_tready;

    // A last beat ends the frame unless beats of zeros are owed after it
    assign frame_end    = s_axi_tlast && !(short_last && !at_pad_beat);

    //-------------------------------------------
    // CRC over the beat being loaded, padding
    // included
    //-------------------------------------------
    // A beat of a frame to pad counts whole, or up to the last padded
    // lane; so does a beat of zeros
    always_comb begin
        if (pad_pending || short_last) begin
            load_keep = at_pad_beat ? PAD_KEEP : 8'hFF;
        end
        else begin
            load_keep = keep_in;
        end
    end

    crc32_lanes
    #(
        .LANES (8)
    )
    crc32_lanes_inst
    (
        .crc_in  (sof ? 32'hFFFFFFFF : crc),
        .data    (pad_pending ? 64'h0 : data_in),
        .keep    (load_keep),
        .crc_out (crc_next)
    );

    //-------------------------------------------
    // The FCS behind the lanes held
    //-------------------------------------------
    logic [31:0] fcs_val;
    logic [3:0]  q_lanes;   // count of lanes held, 1 to 8
    logic [95:0] fcs_wide;  // the beat and its FCS, 12 lanes

    // The FCS is the complemented CRC, sent low byte first
    assign fcs_val = ~crc;

    always_comb begin
        q_lanes = 4'd0;
        for (int l = 0; l < 8; l++) begin
            if (q_keep[l]) q_lanes = 4'(l + 1);
        end
    end

    assign fcs_wide = {32'h0, q_data} | ({64'h0, fcs_val} << {q_lanes, 3'b000});

    // With more than four lanes held the FCS runs over: the beat leaves
    // full and is not the last
    logic [63:0] fcs_data;
    logic [31:0] fcs_rest;
    logic [7:0]  fcs_keep;

    assign fcs_over = q_keep[4];
    assign fcs_data = fcs_wide[63:0];
    assign fcs_rest = fcs_wide[95:64];
    assign fcs_keep = fcs_over ? 8'hFF : {q_keep[3:0], 4'hF};

    //-------------------------------------------
    // The register
    //-------------------------------------------
    always_ff @(posedge clock) begin
        if (sreset) begin
            q_valid     <= 1'b0;
            q_kind      <= PLAIN;
            q_keep      <= '0;
            q_user      <= 1'b0;
            beat_idx    <= '0;
            sof         <= 1'b1;
            aborted     <= 1'b0;
            pad_pending <= 1'b0;
        end
        else if (q_move) begin
            if (straddle) begin
                // The end of the FCS, a beat of its own
                q_kind <= TAIL;
                q_data <= {32'h0, fcs_rest};
                q_keep <= {4'h0, q_keep[7:4]};
            end
            else if (pad_pending) begin
                q_valid <= 1'b1;
                q_data  <= 64'h0;
                q_user  <= 1'b0;
                q_keep  <= load_keep;
                crc     <= crc_next;
                if (at_pad_beat) begin
                    q_kind      <= FCS;
                    pad_pending <= 1'b0;
                    beat_idx    <= '0;
                    sof         <= 1'b1;
                end
                else begin
                    q_kind   <= PLAIN;
                    beat_idx <= beat_idx + IDX_W'(1);
                end
            end
            else if (s_accept) begin
                q_valid <= 1'b1;
                q_data  <= data_in;
                q_user  <= s_axi_tuser;
                q_keep  <= load_keep;
                q_kind  <= PLAIN;
                if (dead) begin
                    aborted <= !s_axi_tlast;
                    if (s_axi_tlast) begin
                        q_kind <= TAIL;
                    end
                end
                else begin
                    crc <= crc_next;
                    if (frame_end) begin
                        q_kind <= FCS;
                    end
                    else if (s_axi_tlast) begin
                        pad_pending <= 1'b1;
                    end
                end
                if (frame_end) begin
                    beat_idx <= '0;
                    sof      <= 1'b1;
                end
                else begin
                    sof <= 1'b0;
                    if (beat_idx <= IDX_W'(PAD_BEAT)) begin
                        beat_idx <= beat_idx + IDX_W'(1);
                    end
                end
            end
            else begin
                q_valid <= 1'b0;
            end
        end
    end

    //-------------------------------------------
    // Outputs
    //-------------------------------------------
    assign m_axi_tvalid = q_valid;
    assign m_axi_tuser  = q_user;

    always_comb begin
        case (q_kind)
            FCS: begin
                m_axi_tdata = fcs_data;
                m_axi_tkeep = fcs_keep;
                m_axi_tlast = !fcs_over;
            end

            TAIL: begin
                m_axi_tdata = q_data;
                m_axi_tkeep = q_keep;
                m_axi_tlast = 1'b1;
            end

            default: begin // PLAIN
                m_axi_tdata = q_data;
                m_axi_tkeep = 8'hFF;
                m_axi_tlast = 1'b0;
            end
        endcase
    end

endmodule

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
// Title         : CRC-32 Step over Byte Lanes
//-----------------------------------------------------------------------------
// Description: Combinational CRC-32 step for a stream beat of LANES
// bytes with a tkeep: crc_out is crc_in advanced by the bytes of the
// lanes keep marks, lane 0 first -- the byte in data[7:0]. keep is a
// contiguous run from lane 0, as on the last beat of a frame; with no
// lane kept crc_out is crc_in.
//
// One crc32 step per byte count, 1 to LANES, all fed by the same crc_in
// and the low bytes of data, and a one-hot select on the last lane
// kept. The steps are XOR trees side by side, so the depth is the
// widest tree plus the select, whatever the count.

`timescale 1 ns / 100 ps

module crc32_lanes #(
    parameter logic [31:0] POLY  = 32'hEDB88320, // reflected polynomial
    parameter int          LANES = 8             // byte lanes of a beat
)(
    input logic [31:0]        crc_in,
    input logic [8*LANES-1:0] data,
    input logic [LANES-1:0]   keep,
    output logic [31:0]       crc_out
);

    logic [31:0]      step [0:LANES-1]; // crc_in advanced by l + 1 bytes
    logic [LANES-1:0] is_last;          // lane l is the last one kept
    logic             none;             // no lane kept

    assign none = !keep[0];

    for (genvar l = 0; l < LANES; l++) begin : gen_step
        crc32
        #(
            .POLY       (POLY),
            .DATA_WIDTH (8*(l+1))
        )
        crc32_inst
        (
            .crc_in  (crc_in),
            .data    (data[8*(l+1)-1:0]),
            .crc_out (step[l])
        );

        if (l == LANES-1) begin : gen_top
            assign is_last[l] = keep[l];
        end
        else begin : gen_below
            assign is_last[l] = keep[l] && !keep[l+1];
        end
    end

    always_comb begin
        crc_out = none ? crc_in : 32'h0;
        for (int l = 0; l < LANES; l++) begin
            if (is_last[l]) crc_out = crc_out | step[l];
        end
    end

endmodule

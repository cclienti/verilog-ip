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
// Title         : Pipelined Unsigned Divider
//-----------------------------------------------------------------------------
// File          : seqdiv_pipe.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-28
//-----------------------------------------------------------------------------
// Description: The division of seqdiv, unrolled in space: one stage per
// RADIX_BITS quotient bits, WIDTH / RADIX_BITS stages, and a division
// taken at every cycle. Operands given with in_valid come out as a
// quotient and a remainder with out_valid, WIDTH / RADIX_BITS + 1 cycles
// later: the cycle seqdiv pulses done for the same start. RADIX_BITS
// divides WIDTH.
//
// Stage 0 registers the operands. Each stage after it runs the RADIX_BITS
// steps of seqdiv on the registers of the one before, chained in one
// combinational block, and carries the divisor along. A zero divisor
// gives a quotient of all ones and the dividend as remainder, as in
// seqdiv.
//
// The reset clears the valid bits only, which drops the divisions under
// way. The data registers have no reset and no enable: quotient and
// remainder change at every cycle and mean something with out_valid
// only.

`timescale 1 ns / 100 ps

module seqdiv_pipe #(
    parameter int WIDTH      = 16,
    parameter int RADIX_BITS = 1     // quotient bits per stage
) (
    input logic              clock,
    input logic              sreset,

    input logic              in_valid,  // divide the operands
    input logic [WIDTH-1:0]  dividend,
    input logic [WIDTH-1:0]  divisor,

    output logic             out_valid, // the results are those of a division
    output logic [WIDTH-1:0] quotient,
    output logic [WIDTH-1:0] remainder
);

    localparam int STAGES = WIDTH / RADIX_BITS;

    // The steps of a stage, as in seqdiv: {quo, rem} after RADIX_BITS
    // quotient bits
    function automatic logic [2*WIDTH-1:0] steps(input logic [WIDTH-1:0] quo_i,
                                                 input logic [WIDTH-1:0] rem_i,
                                                 input logic [WIDTH-1:0] dsr_i);
        logic [WIDTH-1:0] quo_n;
        logic [WIDTH-1:0] rem_n;
        logic [WIDTH:0]   trial; // the remainder with the next bit, less the divisor
        quo_n = quo_i;
        rem_n = rem_i;
        for (int b = 0; b < RADIX_BITS; b++) begin
            trial = {rem_n, quo_n[WIDTH-1]} - {1'b0, dsr_i};
            if (!trial[WIDTH]) begin
                rem_n = trial[WIDTH-1:0];
                quo_n = {quo_n[WIDTH-2:0], 1'b1};
            end
            else begin
                rem_n = {rem_n[WIDTH-2:0], quo_n[WIDTH-1]};
                quo_n = {quo_n[WIDTH-2:0], 1'b0};
            end
        end
        return {quo_n, rem_n};
    endfunction

    // Entry s is a division after s stages
    logic [WIDTH-1:0] quo [0:STAGES];   // dividend bits still to use, then quotient bits
    logic [WIDTH-1:0] rem [0:STAGES];   // partial remainder
    logic [WIDTH-1:0] dsr [0:STAGES-1]; // divisor
    logic [STAGES:0]  valid;

    always_ff @(posedge clock) begin
        quo[0] <= dividend;
        rem[0] <= '0;
        dsr[0] <= divisor;
        for (int s = 0; s < STAGES; s++) begin
            {quo[s+1], rem[s+1]} <= steps(quo[s], rem[s], dsr[s]);
            if (s + 1 < STAGES) begin
                dsr[s+1] <= dsr[s];
            end
        end

        if (sreset) begin
            valid <= '0;
        end
        else begin
            valid <= {valid[STAGES-1:0], in_valid};
        end
    end

    assign out_valid = valid[STAGES];
    assign quotient  = quo[STAGES];
    assign remainder = rem[STAGES];

endmodule

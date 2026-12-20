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
// Title         : Sequential Unsigned Divider, behavioural form, loop rolled
//-----------------------------------------------------------------------------
// File          : seqdiv_lw_roll.beh.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-19
//-----------------------------------------------------------------------------
// Description: The same divider as the hand-written seqdiv, written as one
// imperative process that verilower lowers: wait for start, latch the
// operands, compute RADIX_BITS quotient bits per cycle, pulse done. The
// cycle loop stays a loop: verilower keeps its index as a register, the
// counter of the hand-written form.
//
// The steps of a cycle are datapath, outside the process, written as in
// seqdiv; busy is a decoded output. verilower lowers the module at one
// parameterization, set by -p at each lowering.

`timescale 1 ns / 100 ps

module seqdiv_lw_roll #(
    parameter int WIDTH      = 16,
    parameter int RADIX_BITS = 1     // quotient bits per cycle
) (
    input logic              clock,
    input logic              sreset,

    input logic              start,     // one-cycle pulse: divide the operands
    input logic [WIDTH-1:0]  dividend,
    input logic [WIDTH-1:0]  divisor,

    output logic [WIDTH-1:0] quotient,
    output logic [WIDTH-1:0] remainder,
    output logic             busy,      // high while the bits are computed
    output logic             done       // one cycle, the results are in place
);

    localparam int STEPS = WIDTH / RADIX_BITS;               // cycles per division
    localparam int CW    = $clog2(STEPS + 1);

    logic [WIDTH-1:0] quo;   // dividend bits still to use, then quotient bits
    logic [WIDTH-1:0] rem;   // partial remainder
    logic [WIDTH-1:0] dsr;   // divisor, latched
    logic [WIDTH-1:0] quo_n; // quo and rem after the steps of a cycle
    logic [WIDTH-1:0] rem_n;
    logic [WIDTH:0]   trial; // the remainder with the next bit, less the divisor
    logic [CW-1:0]    i;     // cycle index, declared here: a for header
                             // takes only a keyword type

    always_comb begin
        quo_n = quo;
        rem_n = rem;
        for (int b = 0; b < RADIX_BITS; b++) begin
            trial = {rem_n, quo_n[WIDTH-1]} - {1'b0, dsr};
            if (!trial[WIDTH]) begin
                rem_n = trial[WIDTH-1:0];
                quo_n = {quo_n[WIDTH-2:0], 1'b1};
            end
            else begin
                rem_n = {rem_n[WIDTH-2:0], quo_n[WIDTH-1]};
                quo_n = {quo_n[WIDTH-2:0], 1'b0};
            end
        end
    end

    assign quotient  = quo;
    assign remainder = rem;

    (* veriparse_fsm, veriparse_reset = "sreset" *)
    initial begin
        done <= 1'b0;
        forever begin
            // Idle until a division is asked for, then latch the operands
            do begin
                busy = 1'b0;
                @(posedge clock);
                done <= 1'b0;
            end while (!start);
            quo <= dividend;
            rem <= '0;
            dsr <= divisor;

            // RADIX_BITS quotient bits per cycle, from the most significant
            (* veriparse_no_unroll *)
            for (i = 0; i < STEPS; i++) begin
                busy = 1'b1;
                @(posedge clock);
                quo <= quo_n;
                rem <= rem_n;
            end
            done <= 1'b1;
        end
    end

endmodule

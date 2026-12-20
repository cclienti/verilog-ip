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
// Title         : Sequential Unsigned Divider
//-----------------------------------------------------------------------------
// File          : seqdiv.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-19
//-----------------------------------------------------------------------------
// Description: Unsigned restoring division in radix 2^RADIX_BITS:
// RADIX_BITS quotient bits per cycle. A start pulse in IDLE latches the
// operands; WIDTH / RADIX_BITS cycles later the quotient and the remainder
// are in place, done pulses for one cycle and the results hold until the
// next start. A start while busy is ignored. RADIX_BITS divides WIDTH.
//
// The dividend shifts out of the top of quo while the quotient bits
// shift in at the bottom; rem takes one dividend bit per step and keeps
// the trial subtraction when it does not borrow. The RADIX_BITS steps of
// a cycle are chained in one combinational block. A zero divisor gives a
// quotient of all ones and the dividend as remainder, which the
// algorithm yields unchanged.
//
// Written as the conventional reference: an enumerated state, a bit
// counter, one registered process.

`timescale 1 ns / 100 ps

module seqdiv #(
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
    localparam int CW    = (STEPS > 1) ? $clog2(STEPS) : 1;

    enum logic { IDLE, RUN } state;

    logic [WIDTH-1:0] quo;   // dividend bits still to use, then quotient bits
    logic [WIDTH-1:0] rem;   // partial remainder
    logic [WIDTH-1:0] dsr;   // divisor, latched
    logic [CW-1:0]    cnt;   // cycles left, less one
    logic [WIDTH-1:0] quo_n; // quo and rem after the steps of a cycle
    logic [WIDTH-1:0] rem_n;
    logic [WIDTH:0]   trial; // the remainder with the next bit, less the divisor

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
    assign busy      = (state == RUN);

    always_ff @(posedge clock) begin
        if (sreset) begin
            state <= IDLE;
            done  <= 1'b0;
        end
        else begin
            case (state)
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        quo   <= dividend;
                        rem   <= '0;
                        dsr   <= divisor;
                        cnt   <= CW'(STEPS - 1);
                        state <= RUN;
                    end
                end
                RUN: begin
                    quo <= quo_n;
                    rem <= rem_n;
                    if (cnt == '0) begin
                        done  <= 1'b1;
                        state <= IDLE;
                    end
                    else begin
                        cnt <= cnt - 1'b1;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end

endmodule

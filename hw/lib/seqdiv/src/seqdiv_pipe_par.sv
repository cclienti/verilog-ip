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
// Title         : Pipelined Unsigned Divider, parallel multiples
//-----------------------------------------------------------------------------
// File          : seqdiv_pipe_par.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-28
//-----------------------------------------------------------------------------
// Description: The divider of seqdiv_pipe with the same ports and the same
// results, for a short latency: restoring division in radix 2^RADIX_BITS
// where a step subtracts every multiple of the divisor side by side and
// keeps the largest that fits. A step of RADIX_BITS quotient bits is then
// one subtraction deep, where seqdiv_pipe chains RADIX_BITS of them. A
// division is taken at every cycle; operands given with in_valid come out
// with out_valid STAGES + 1 cycles later.
//
// The dividend takes (WIDTH + RADIX_BITS - 1) / RADIX_BITS steps, zeros
// added above it when RADIX_BITS does not divide WIDTH, spread over
// STAGES stages, a register after each. Step i, from 0 for the upper
// digit, has a remainder of at most RADIX_BITS * (i + 1) bits and
// subtracts on that many only: the first steps are short. So the stages
// that have one step more than the others are the first ones, and the
// first also holds the additions that make the multiples, which the
// later stages find in registers.
//
// Measured at WIDTH = 32 on a Kintex UltraScale+ (-2), out of context:
// RADIX_BITS = 2 is both the fastest and the smallest, and its 16 steps
// in 5 stages, 4 3 3 3 3, run at about 250 MHz. A radix of 8 or 16 has
// fewer steps but a wider choice in each, and is slower and larger.
//
// A zero divisor gives a quotient of all ones and the dividend as
// remainder, as in seqdiv, which the algorithm yields unchanged.
//
// The reset clears the valid bits only, which drops the divisions under
// way. The data registers have no reset and no enable: quotient and
// remainder change at every cycle and mean something with out_valid
// only.

`timescale 1 ns / 100 ps

module seqdiv_pipe_par #(
    parameter int WIDTH      = 16,
    parameter int RADIX_BITS = 2,    // quotient bits per step, 1 to 4
    parameter int STAGES     = 5     // 1 to the number of steps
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

    localparam int K     = RADIX_BITS;
    localparam int R     = 1 << K;                 // radix
    localparam int STEPS = (WIDTH + K - 1) / K;
    localparam int PW    = STEPS * K;              // of the dividend, zeros added above
    localparam int MW    = WIDTH + K;              // of a multiple of the divisor

    // Whether a register stands after step i: the stages have STEPS /
    // STAGES steps, and the first STEPS % STAGES of them one more
    function automatic bit ends_stage(input int i);
        int last;
        last = -1;
        for (int s = 0; s < STAGES; s++) begin
            last = last + STEPS / STAGES + ((s < STEPS % STAGES) ? 1 : 0);
            if (last == i) begin
                return 1'b1;
            end
        end
        return 1'b0;
    endfunction

    logic [WIDTH-1:0] dvd_0, dsr_0;   // the operands
    logic             valid_0;

    // What step i reads; entry STEPS is the result
    logic [WIDTH-1:0] rem [0:STEPS];          // partial remainder
    logic [PW-1:0]    quo [0:STEPS];          // dividend bits still to use, then quotient bits
    logic [R-1:0][MW-1:0] mul [0:STEPS];      // multiples of the divisor, 0 included
    logic             valid [0:STEPS];

    always_ff @(posedge clock) begin
        dvd_0   <= dividend;
        dsr_0   <= divisor;
        valid_0 <= in_valid && !sreset;
    end

    assign rem[0]   = '0;
    assign quo[0]   = PW'(dvd_0);
    assign valid[0] = valid_0;

    for (genvar j = 0; j < R; j++) begin : multiple
        assign mul[0][j] = MW'(dsr_0) * MW'(j);
    end

    for (genvar i = 0; i < STEPS; i++) begin : step
        localparam int TB = (K * (i + 1) < MW) ? K * (i + 1) : MW;  // bits of the remainder here

        logic [TB-1:0]    trial;            // the remainder with the next dividend bits
        logic [TB:0]      diff [0:R-1];     // the same less each multiple
        logic [R-1:0]     fits;             // the multiple is not larger
        logic [K-1:0]     digit;            // the largest multiple that fits
        logic [WIDTH-1:0] rem_n;            // rem and quo after the step
        logic [PW-1:0]    quo_n;

        assign trial = TB'({rem[i], quo[i][PW-1 -: K]});

        // multiple 0 always fits and leaves the remainder as it is
        assign diff[0] = {1'b0, trial};
        assign fits[0] = 1'b1;

        for (genvar j = 1; j < R; j++) begin : sub
            assign diff[j] = {1'b0, trial} - {1'b0, mul[i][j][TB-1:0]};
            if (TB < MW) begin : narrow
                // above the bits of the remainder, the multiple must be zero
                assign fits[j] = !diff[j][TB] && (mul[i][j][MW-1:TB] == '0);
            end
            else begin : whole
                assign fits[j] = !diff[j][TB];
            end
        end

        always_comb begin
            digit = '0;
            for (int j = 1; j < R; j++) begin
                if (fits[j]) begin
                    digit = K'(j);
                end
            end
        end

        assign rem_n = WIDTH'(diff[digit][TB-1:0]);
        assign quo_n = {quo[i][PW-K-1:0], digit};

        if (ends_stage(i)) begin : registered
            logic [WIDTH-1:0] rem_r;
            logic [PW-1:0]    quo_r;
            logic [R-1:0][MW-1:0] mul_r;
            logic             valid_r;

            always_ff @(posedge clock) begin
                rem_r   <= rem_n;
                quo_r   <= quo_n;
                valid_r <= valid[i] && !sreset;
                mul_r   <= mul[i];
            end

            assign rem[i+1]   = rem_r;
            assign quo[i+1]   = quo_r;
            assign valid[i+1] = valid_r;
            assign mul[i+1]   = mul_r;
        end
        else begin : chained
            assign rem[i+1]   = rem_n;
            assign quo[i+1]   = quo_n;
            assign valid[i+1] = valid[i];
            assign mul[i+1]   = mul[i];
        end
    end

    assign out_valid = valid[STEPS];
    assign quotient  = quo[STEPS][WIDTH-1:0];
    assign remainder = rem[STEPS];

endmodule

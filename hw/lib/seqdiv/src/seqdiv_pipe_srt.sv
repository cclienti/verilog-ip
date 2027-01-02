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
// Title         : Pipelined Unsigned Divider, SRT with a carry-save remainder
//-----------------------------------------------------------------------------
// File          : seqdiv_pipe_srt.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-28
//-----------------------------------------------------------------------------
// Description: The divider of seqdiv_pipe with the same ports and the same
// results, by radix-2 SRT division: the partial remainder is kept as a sum
// and a carry, so that a step holds no carry propagation and its delay
// does not depend on WIDTH. A division is taken at every cycle; operands
// given with in_valid come out with out_valid WIDTH / RADIX_BITS + 5
// cycles later, 4 more than seqdiv_pipe. RADIX_BITS divides WIDTH, and
// WIDTH is 4 or more.
//
// The stages, a register after each:
//   - the operands;
//   - the count of the leading zeros of the divisor;
//   - the divisor shifted left by that count, which brings it to
//     [2^(WIDTH-1), 2^WIDTH), and the dividend shifted likewise, on twice
//     the width: its upper half is the first remainder, its lower half
//     the bits the steps take one by one;
//   - WIDTH / RADIX_BITS stages of RADIX_BITS steps each;
//   - the remainder as one number, the same plus the divisor, and the
//     quotient with and without one unit less;
//   - the choice between them on the sign of the remainder, and the
//     remainder shifted back.
//
// A step reads the four upper bits of the remainder and of its carry,
// doubled, and takes a quotient digit of 1, 0 or -1: it subtracts the
// divisor, nothing, or adds it, in one row of carry-save adders. The sum
// of those four bits is within one unit of the doubled remainder, in
// units of 2^WIDTH with one fractional bit: 0 or more gives 1, -1/2 gives
// 0, -1 or less gives -1, which keeps the remainder in [-divisor,
// divisor). The digits of 1 and of -1 go to two registers, whose
// difference is the quotient; the last remainder may be negative, which
// takes one unit off it.
//
// A zero divisor gives a quotient of all ones and the dividend as
// remainder, as in seqdiv, by a case of its own in the last stage.
//
// The reset clears the valid bits only, which drops the divisions under
// way. The data registers have no reset and no enable: quotient and
// remainder change at every cycle and mean something with out_valid
// only.

`timescale 1 ns / 100 ps

module seqdiv_pipe_srt #(
    parameter int WIDTH      = 16,
    parameter int RADIX_BITS = 1     // steps per stage, a quotient digit each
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

    localparam int STAGES = WIDTH / RADIX_BITS;  // of steps
    localparam int LAST   = STAGES + 1;          // the stage after them
    localparam int KW     = $clog2(WIDTH);
    localparam int RW     = WIDTH + 2;           // of the remainder: its sign and one bit more

    // The number of zeros above the highest one
    function automatic logic [KW-1:0] leading_zeros(input logic [WIDTH-1:0] v);
        logic [KW-1:0] n;
        n = '0;
        for (int i = 0; i < WIDTH; i++) begin
            if (v[i]) begin
                n = KW'(WIDTH - 1 - i);
            end
        end
        return n;
    endfunction

    // The steps of a stage: {sum, carry, low, minus} after RADIX_BITS
    // quotient digits
    function automatic logic [2*RW+2*WIDTH-1:0] steps(input logic [RW-1:0]    sum_i,
                                                      input logic [RW-1:0]    carry_i,
                                                      input logic [WIDTH-1:0] low_i,
                                                      input logic [WIDTH-1:0] minus_i,
                                                      input logic [WIDTH-1:0] dsr_i);
        logic [RW-1:0]    sum_n, carry_n;
        logic [WIDTH-1:0] low_n, minus_n;
        logic [RW:0]      sum_2, carry_2; // the remainder doubled, with the next dividend bit
        logic [RW:0]      term;           // what the digit adds: the divisor, its complement, 0
        logic [RW:0]      sum_x, carry_x; // the row of adders
        logic [3:0]       top;            // the doubled remainder, within one unit
        logic             plus, minus;    // the digit is 1, the digit is -1
        sum_n   = sum_i;
        carry_n = carry_i;
        low_n   = low_i;
        minus_n = minus_i;
        for (int b = 0; b < RADIX_BITS; b++) begin
            sum_2   = {sum_n, low_n[WIDTH-1]};
            carry_2 = {carry_n, 1'b0};
            top     = sum_2[RW:RW-3] + carry_2[RW:RW-3];
            plus    = !top[3];
            minus   = top[3] && (top != 4'b1111);
            term    = plus ? ~{3'b000, dsr_i} : minus ? {3'b000, dsr_i} : '0;
            sum_x   = sum_2 ^ carry_2 ^ term;
            carry_x = (sum_2 & carry_2) | (sum_2 & term) | (carry_2 & term);
            sum_n   = sum_x[RW-1:0];
            // plus is the one that ends the two's complement of the divisor
            carry_n = {carry_x[RW-2:0], plus};
            low_n   = {low_n[WIDTH-2:0], plus};
            minus_n = {minus_n[WIDTH-2:0], minus};
        end
        return {sum_n, carry_n, low_n, minus_n};
    endfunction

    // The operands, then with the count
    logic [WIDTH-1:0] dvd_0, dsr_0;
    logic [WIDTH-1:0] dvd_1, dsr_1;
    logic [KW-1:0]    count_1;
    logic             zero_1;                 // the divisor is zero

    // Entry s is a division after s stages of steps
    logic [RW-1:0]    sum [0:STAGES];         // remainder, as a sum and a carry
    logic [RW-1:0]    carry [0:STAGES];
    logic [WIDTH-1:0] low [0:STAGES];         // dividend bits still to use, then digits of 1
    logic [WIDTH-1:0] minus [0:STAGES];       // digits of -1
    logic [WIDTH-1:0] dsr [0:STAGES];         // divisor, shifted
    // and what the last stages need, carried along; entry LAST is beside
    // the sums
    logic [KW-1:0]    count [0:LAST];
    logic [WIDTH-1:0] dvd [0:LAST];
    logic             zero [0:LAST];

    logic [RW-1:0]    rem_s;                  // remainder, in [-divisor, divisor)
    logic [RW-1:0]    rem_p;                  // the same plus the divisor
    logic [WIDTH-1:0] quo_s;                  // quotient for a remainder of 0 or more
    logic [WIDTH-1:0] quo_m;                  // and for a negative one
    logic [WIDTH-1:0] rem_c;                  // remainder, in [0, divisor)

    logic [STAGES+4:0] valid;

    assign rem_c = rem_s[RW-1] ? rem_p[WIDTH-1:0] : rem_s[WIDTH-1:0];

    always_ff @(posedge clock) begin
        dvd_0 <= dividend;
        dsr_0 <= divisor;

        dvd_1   <= dvd_0;
        dsr_1   <= dsr_0;
        count_1 <= leading_zeros(dsr_0);
        zero_1  <= (dsr_0 == '0);

        {sum[0], low[0]} <= {{(RW-WIDTH){1'b0}}, {{WIDTH{1'b0}}, dvd_1} << count_1};
        carry[0] <= '0;
        minus[0] <= '0;
        dsr[0]   <= dsr_1 << count_1;
        count[0] <= count_1;
        dvd[0]   <= dvd_1;
        zero[0]  <= zero_1;

        for (int s = 0; s < STAGES; s++) begin
            {sum[s+1], carry[s+1], low[s+1], minus[s+1]}
                <= steps(sum[s], carry[s], low[s], minus[s], dsr[s]);
            dsr[s+1] <= dsr[s];
        end
        for (int s = 0; s < LAST; s++) begin
            count[s+1] <= count[s];
            dvd[s+1]   <= dvd[s];
            zero[s+1]  <= zero[s];
        end

        rem_s <= sum[STAGES] + carry[STAGES];
        rem_p <= sum[STAGES] + carry[STAGES] + RW'(dsr[STAGES]);
        quo_s <= low[STAGES] - minus[STAGES];
        quo_m <= low[STAGES] - minus[STAGES] - 1'b1;

        if (zero[LAST]) begin
            quotient  <= '1;
            remainder <= dvd[LAST];
        end
        else begin
            quotient  <= rem_s[RW-1] ? quo_m : quo_s;
            remainder <= rem_c >> count[LAST];
        end

        if (sreset) begin
            valid <= '0;
        end
        else begin
            valid <= {valid[STAGES+3:0], in_valid};
        end
    end

    assign out_valid = valid[STAGES+4];

endmodule

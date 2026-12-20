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
// Title         : Sequential Unsigned Divider, bench
//-----------------------------------------------------------------------------
// File          : seqdiv_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-19
//-----------------------------------------------------------------------------
// Description :
// One lane per RADIX_BITS of 1, 2, 4 and 8. In each, the hand-written seqdiv
// is checked against the / and % operators on every result: a zero divisor
// gives a quotient of all ones and the dividend as remainder. The two
// modules lowered by verilower at that RADIX_BITS -- seqdiv_lw_roll_k<n>,
// its cycle loop kept as a loop, and seqdiv_lw_unr_k<n>, its cycle loop
// unrolled -- receive the same inputs, and every output bit of each is
// compared with the reference on every cycle out of reset, the registers
// none of them resets included. The lowered modules have no parameters:
// they were lowered at the default WIDTH, the width of the bench.
//
// The stimulus is random and shared by the lanes: operands of any size and
// small ones, a zero divisor now and then, start pulses at any time, busy
// or not, and reset pulses mid-division.

`timescale 1 ns / 100 ps

module seqdiv_tb;

    localparam int WIDTH  = 16;
    localparam int CYCLES = 1_000_000;
    localparam int LANES  = 4;           // RADIX_BITS = 1 << lane

    logic             clock = 1'b0;      // 100 MHz
    logic             sreset = 1'b1;     // synchronous reset, random pulses
    logic             start = 1'b0;      // request pulse, shared input
    logic [WIDTH-1:0] dividend = '0;     // operands, shared inputs
    logic [WIDTH-1:0] divisor = '0;

    always #5 clock = !clock;

    //-------------------------------------------
    // Stimulus
    //-------------------------------------------
    int cycle = 0;

    // An operand: any value, a small one, or an extreme
    function automatic logic [WIDTH-1:0] operand();
        int k;
        k = $urandom_range(0, 9);
        if (k < 5) return WIDTH'($urandom);
        if (k < 8) return WIDTH'($urandom_range(0, 15));
        if (k < 9) return '1;
        return WIDTH'(1) << $urandom_range(0, WIDTH - 1);
    endfunction

    always @(posedge clock) begin
        cycle  <= cycle + 1;
        sreset <= (cycle < 4) || ($urandom_range(0, 4999) == 0);
        start  <= ($urandom_range(0, 3) == 0);
        if ($urandom_range(0, 3) == 0) begin
            dividend <= operand();
            divisor  <= ($urandom_range(0, 19) == 0) ? '0 : operand();
        end
    end

    //-------------------------------------------
    // Lanes
    //-------------------------------------------
    for (genvar g = 0; g < LANES; g++) begin : lane
        seqdiv_tb_lane #(.WIDTH(WIDTH), .RADIX_BITS(1 << g)) check (
            .clock(clock), .sreset(sreset), .start(start), .dividend(dividend),
            .divisor(divisor));
    end

    int errors = 0;

    initial begin
        wait (cycle == CYCLES);
        $display("seqdiv_tb: %0d cycles", CYCLES);
        errors += lane[0].check.report();
        errors += lane[1].check.report();
        errors += lane[2].check.report();
        errors += lane[3].check.report();
        if (errors == 0)
            $display("seqdiv_tb: ALL TESTS PASSED");
        else
            $display("seqdiv_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

// The checks of one RADIX_BITS: the reference against / and %, the two
// lowered modules against the reference
module seqdiv_tb_lane #(
    parameter int WIDTH      = 16,
    parameter int RADIX_BITS = 1
) (
    input logic             clock,
    input logic             sreset,
    input logic             start,
    input logic [WIDTH-1:0] dividend,
    input logic [WIDTH-1:0] divisor
);

    // Every output of one side
    typedef struct packed {
        logic [WIDTH-1:0] quotient, remainder;
        logic             busy, done;
    } outs_t;

    outs_t r;                    // reference, hand-written
    outs_t o;                    // lowered, loop rolled
    outs_t u;                    // lowered, loop unrolled

    seqdiv #(.WIDTH(WIDTH), .RADIX_BITS(RADIX_BITS)) ref_inst (
        .clock(clock), .sreset(sreset), .start(start), .dividend(dividend), .divisor(divisor),
        .quotient(r.quotient), .remainder(r.remainder), .busy(r.busy), .done(r.done));

`define SEQDIV_LOWERED(K) \
    if (RADIX_BITS == K) begin : lowered_k``K \
        seqdiv_lw_roll_k``K roll_inst ( \
            .clock(clock), .sreset(sreset), .start(start), .dividend(dividend), \
            .divisor(divisor), .quotient(o.quotient), .remainder(o.remainder), \
            .busy(o.busy), .done(o.done)); \
        seqdiv_lw_unr_k``K unr_inst ( \
            .clock(clock), .sreset(sreset), .start(start), .dividend(dividend), \
            .divisor(divisor), .quotient(u.quotient), .remainder(u.remainder), \
            .busy(u.busy), .done(u.done)); \
    end

    `SEQDIV_LOWERED(1)
    `SEQDIV_LOWERED(2)
    `SEQDIV_LOWERED(4)
    `SEQDIV_LOWERED(8)

`undef SEQDIV_LOWERED

    int roll_errors = 0;         // cycles where the rolled variant differs
    int unr_errors = 0;          // cycles where the unrolled variant differs
    int wrong = 0;               // results of the reference that / and % contradict
    int results = 0;             // results checked
    int by_zero = 0;             // of which by a zero divisor
    logic [WIDTH-1:0] a_q, b_q;  // operands of the division under way
    bit               pending = 1'b0;

    always @(posedge clock) begin
        if (sreset) begin
            pending = 1'b0;
        end
        else begin
            if (o !== r) begin
                if (roll_errors < 10)
                    $display("k%0d at %0t: lw_roll differs, ref %h, lw_roll %h", RADIX_BITS, $time, r, o);
                roll_errors = roll_errors + 1;
            end
            if (u !== r) begin
                if (unr_errors < 10)
                    $display("k%0d at %0t: lw_unr differs, ref %h, lw_unr %h", RADIX_BITS, $time, r, u);
                unr_errors = unr_errors + 1;
            end
            if (r.done && pending) begin
                logic [WIDTH-1:0] q, m;
                q = (b_q == '0) ? '1 : a_q / b_q;
                m = (b_q == '0) ? a_q : a_q % b_q;
                results += 1;
                by_zero += (b_q == '0);
                if (r.quotient !== q || r.remainder !== m) begin
                    if (wrong < 10)
                        $display("k%0d: %0d / %0d gives %0d rem %0d, expected %0d rem %0d",
                                 RADIX_BITS, a_q, b_q, r.quotient, r.remainder, q, m);
                    wrong += 1;
                end
                pending = 1'b0;
            end
            if (start && !r.busy) begin
                a_q     = dividend;
                b_q     = divisor;
                pending = 1'b1;
            end
        end
    end

    // Prints the lane's counts, returns its errors
    function automatic int report();
        $display("  RADIX_BITS %0d: %0d results checked, %0d by zero, %0d wrong", RADIX_BITS,
                 results, by_zero, wrong);
        $display("    mismatching cycles: lw_roll %0d, lw_unr %0d", roll_errors, unr_errors);
        return wrong + roll_errors + unr_errors + (results == 0) + (by_zero == 0);
    endfunction

endmodule

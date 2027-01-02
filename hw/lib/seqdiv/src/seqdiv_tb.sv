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
// Title         : Sequential and Pipelined Unsigned Dividers, bench
//-----------------------------------------------------------------------------
// File          : seqdiv_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-19
//-----------------------------------------------------------------------------
// Description :
// One lane per RADIX_BITS of 1, 2, 4 and 8. In each, the hand-written seqdiv
// is checked against the / and % operators on every result: a zero divisor
// gives a quotient of all ones and the dividend as remainder.
//
// Each lane also holds the pipelined dividers: seqdiv_pipe and
// seqdiv_pipe_srt at that RADIX_BITS, and seqdiv_pipe_par at a radix and a
// number of stages of the lane's own -- 16 steps of one bit in 5 stages,
// 8 of two bits with a register after each, 6 of three bits in 4 stages,
// which adds zeros above the dividend, 4 of four bits in one stage. They
// take the start pulses as their in_valid: all of them, those the
// reference ignores while busy included, so that several divisions are
// under way at once. For each, a model of the divisions in flight gives
// its out_valid at every cycle, and each of its results is checked
// against / and %.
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

// The checks of one RADIX_BITS: the reference and the pipelined dividers
// against / and %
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

    outs_t r;                    // reference

    seqdiv #(.WIDTH(WIDTH), .RADIX_BITS(RADIX_BITS)) ref_inst (
        .clock(clock), .sreset(sreset), .start(start), .dividend(dividend), .divisor(divisor),
        .quotient(r.quotient), .remainder(r.remainder), .busy(r.busy), .done(r.done));

    // The pipelined dividers: a start is an in_valid, taken at every cycle
    localparam int STAGES = WIDTH / RADIX_BITS;

    // seqdiv_pipe_par has a radix and a number of stages of its own
    localparam int PAR_BITS   = $clog2(RADIX_BITS) + 1;                // 1, 2, 3, 4
    localparam int PAR_STAGES = (PAR_BITS == 1) ? 5 : (PAR_BITS == 2) ? 8 : (PAR_BITS == 3) ? 4 : 1;

    logic             p_valid, s_valid, m_valid;
    logic [WIDTH-1:0] p_quotient, p_remainder, s_quotient, s_remainder, m_quotient, m_remainder;

    seqdiv_pipe #(.WIDTH(WIDTH), .RADIX_BITS(RADIX_BITS)) pipe_inst (
        .clock(clock), .sreset(sreset), .in_valid(start), .dividend(dividend),
        .divisor(divisor), .out_valid(p_valid), .quotient(p_quotient),
        .remainder(p_remainder));

    seqdiv_pipe_srt #(.WIDTH(WIDTH), .RADIX_BITS(RADIX_BITS)) srt_inst (
        .clock(clock), .sreset(sreset), .in_valid(start), .dividend(dividend),
        .divisor(divisor), .out_valid(s_valid), .quotient(s_quotient),
        .remainder(s_remainder));

    seqdiv_pipe_par #(.WIDTH(WIDTH), .RADIX_BITS(PAR_BITS), .STAGES(PAR_STAGES)) par_inst (
        .clock(clock), .sreset(sreset), .in_valid(start), .dividend(dividend),
        .divisor(divisor), .out_valid(m_valid), .quotient(m_quotient),
        .remainder(m_remainder));

    seqdiv_tb_pipe #(.WIDTH(WIDTH), .RADIX_BITS(RADIX_BITS), .DELAY(PAR_STAGES), .NAME("par")) par_check (
        .clock(clock), .sreset(sreset), .in_valid(start), .dividend(dividend),
        .divisor(divisor), .out_valid(m_valid), .quotient(m_quotient),
        .remainder(m_remainder));

    seqdiv_tb_pipe #(.WIDTH(WIDTH), .RADIX_BITS(RADIX_BITS), .DELAY(STAGES), .NAME("pipe")) pipe_check (
        .clock(clock), .sreset(sreset), .in_valid(start), .dividend(dividend),
        .divisor(divisor), .out_valid(p_valid), .quotient(p_quotient),
        .remainder(p_remainder));

    seqdiv_tb_pipe #(.WIDTH(WIDTH), .RADIX_BITS(RADIX_BITS), .DELAY(STAGES + 4), .NAME("srt")) srt_check (
        .clock(clock), .sreset(sreset), .in_valid(start), .dividend(dividend),
        .divisor(divisor), .out_valid(s_valid), .quotient(s_quotient),
        .remainder(s_remainder));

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
        return wrong + (results == 0) + (by_zero == 0)
               + pipe_check.report() + srt_check.report() + par_check.report();
    endfunction

endmodule

// The checks of one pipelined divider: out_valid at every cycle, DELAY + 1
// cycles after in_valid, and each result against / and %
module seqdiv_tb_pipe #(
    parameter int    WIDTH      = 16,
    parameter int    RADIX_BITS = 1,
    parameter int    DELAY      = 16,
    parameter string NAME       = "pipe"
) (
    input logic             clock,
    input logic             sreset,
    input logic             in_valid,
    input logic [WIDTH-1:0] dividend,
    input logic [WIDTH-1:0] divisor,
    input logic             out_valid,
    input logic [WIDTH-1:0] quotient,
    input logic [WIDTH-1:0] remainder
);

    // The divisions in the pipeline: entry s entered s + 1 cycles ago
    bit [DELAY:0]     v_sr = '0;
    logic [WIDTH-1:0] a_sr [0:DELAY];
    logic [WIDTH-1:0] b_sr [0:DELAY];
    bit               valid_q = 1'b0;  // a result came out at the previous cycle
    int valid_errors = 0;        // cycles where out_valid is not the model's
    int wrong = 0;               // results that / and % contradict
    int results = 0;             // results checked
    int by_zero = 0;             // of which by a zero divisor
    int adjacent = 0;            // of which right behind another

    always @(posedge clock) begin
        if (!sreset) begin
            if (out_valid !== v_sr[DELAY]) begin
                if (valid_errors < 10)
                    $display("k%0d at %0t: %s out_valid is %b, expected %b", RADIX_BITS, $time, NAME,
                             out_valid, v_sr[DELAY]);
                valid_errors += 1;
            end
            else if (out_valid) begin
                logic [WIDTH-1:0] a, b, q, m;
                a = a_sr[DELAY];
                b = b_sr[DELAY];
                q = (b == '0) ? '1 : a / b;
                m = (b == '0) ? a : a % b;
                results  += 1;
                by_zero  += (b == '0);
                adjacent += valid_q;
                if (quotient !== q || remainder !== m) begin
                    if (wrong < 10)
                        $display("k%0d: %s %0d / %0d gives %0d rem %0d, expected %0d rem %0d",
                                 RADIX_BITS, NAME, a, b, quotient, remainder, q, m);
                    wrong += 1;
                end
            end
        end
        valid_q = !sreset && v_sr[DELAY];
        for (int s = DELAY; s > 0; s--) begin
            a_sr[s] = a_sr[s-1];
            b_sr[s] = b_sr[s-1];
        end
        a_sr[0] = dividend;
        b_sr[0] = divisor;
        v_sr    = sreset ? '0 : {v_sr[DELAY-1:0], in_valid};
    end

    // Prints the counts, returns the errors
    function automatic int report();
        $display("    %s: %0d results checked, %0d by zero, %0d right behind another, %0d wrong, %0d cycles with a wrong out_valid",
                 NAME, results, by_zero, adjacent, wrong, valid_errors);
        return wrong + valid_errors + (results == 0) + (by_zero == 0) + (adjacent == 0);
    endfunction

endmodule

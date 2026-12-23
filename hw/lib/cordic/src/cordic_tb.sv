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
// Title         : Sequential CORDIC, bench
//-----------------------------------------------------------------------------
// File          : cordic_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-22
//-----------------------------------------------------------------------------
// Description :
// One lane per STEPS of 1, 2 and 4. In each, the hand-written cordic is
// checked against the same rotation or the same magnitude and angle
// computed in real numbers, within a few units of the last place. The two
// modules lowered by verilower at that STEPS -- cordic_lw_roll_k<n>, its
// cycle loop kept as a loop, and cordic_lw_unr_k<n>, its cycle loop
// unrolled -- receive the same inputs, and every output bit of each is
// compared with the reference on every cycle out of reset, the registers
// none of them resets included. The lowered modules have no parameters:
// they were lowered at the default WIDTH, the width of the bench.
//
// The stimulus is random and shared by the lanes: vectors of any size,
// small ones and extremes, angles over the whole turn and on its
// quarters, start pulses at any time, busy or not, and reset pulses
// mid-operation.

`timescale 1 ns / 100 ps

module cordic_tb;

    localparam int WIDTH  = 16;
    localparam int CYCLES = 500_000;
    localparam int LANES  = 3;               // STEPS = 1 << lane

    logic                    clock = 1'b0;   // 100 MHz
    logic                    sreset = 1'b1;  // synchronous reset, random pulses
    logic                    start = 1'b0;   // request pulse, shared input
    logic                    vectoring = 1'b0;
    logic signed [WIDTH-1:0] x_in = '0;      // operands, shared inputs
    logic signed [WIDTH-1:0] y_in = '0;
    logic [WIDTH-1:0]        z_in = '0;

    always #5 clock = !clock;

    //-------------------------------------------
    // Stimulus
    //-------------------------------------------
    int cycle = 0;

    // A coordinate: any value, a small one, or an extreme
    function automatic logic [WIDTH-1:0] coordinate();
        int k;
        k = $urandom_range(0, 9);
        if (k < 7) return WIDTH'($urandom);
        if (k < 8) return WIDTH'($urandom_range(0, 30)) - WIDTH'(15);
        if (k < 9) return {1'b1, {(WIDTH-1){1'b0}}};
        return {1'b0, {(WIDTH-1){1'b1}}};
    endfunction

    // An angle: any value, or within one unit of a quarter turn
    function automatic logic [WIDTH-1:0] angle();
        if ($urandom_range(0, 4) != 0) return WIDTH'($urandom);
        return {2'($urandom), {(WIDTH-2){1'b0}}} + WIDTH'($urandom_range(0, 2)) - WIDTH'(1);
    endfunction

    always @(posedge clock) begin
        cycle  <= cycle + 1;
        sreset <= (cycle < 4) || ($urandom_range(0, 4999) == 0);
        start  <= ($urandom_range(0, 3) == 0);
        if ($urandom_range(0, 3) == 0) begin
            vectoring <= 1'($urandom);
            x_in      <= coordinate();
            y_in      <= coordinate();
            z_in      <= angle();
        end
    end

    //-------------------------------------------
    // Lanes
    //-------------------------------------------
    for (genvar g = 0; g < LANES; g++) begin : lane
        cordic_tb_lane #(.WIDTH(WIDTH), .STEPS(1 << g)) check (
            .clock(clock), .sreset(sreset), .start(start), .vectoring(vectoring),
            .x_in(x_in), .y_in(y_in), .z_in(z_in));
    end

    int errors = 0;

    initial begin
        wait (cycle == CYCLES);
        $display("cordic_tb: %0d cycles", CYCLES);
        errors += lane[0].check.report();
        errors += lane[1].check.report();
        errors += lane[2].check.report();
        if (errors == 0)
            $display("cordic_tb: ALL TESTS PASSED");
        else
            $display("cordic_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

// The checks of one STEPS: the reference against real numbers, the two
// lowered modules against the reference
module cordic_tb_lane #(
    parameter int WIDTH = 16,
    parameter int STEPS = 1
) (
    input logic                    clock,
    input logic                    sreset,
    input logic                    start,
    input logic                    vectoring,
    input logic signed [WIDTH-1:0] x_in,
    input logic signed [WIDTH-1:0] y_in,
    input logic [WIDTH-1:0]        z_in
);

    localparam real TURN    = 6.283185307179586;
    localparam real GAIN    = 1.6467602581210656;
    localparam real XY_MAX  = 5.0;   // largest error accepted on x_out and y_out
    localparam real Z_MAX   = 2.0;   // and on z_out, for a vector of FAR or longer
    localparam real FAR     = 4096.0;

    // Every output of one side
    typedef struct packed {
        logic signed [WIDTH+1:0] x, y;
        logic [WIDTH-1:0]        z;
        logic                    busy, done;
    } outs_t;

    outs_t r;                    // reference, hand-written
    outs_t o;                    // lowered, loop rolled
    outs_t u;                    // lowered, loop unrolled

    cordic #(.WIDTH(WIDTH), .STEPS(STEPS)) ref_inst (
        .clock(clock), .sreset(sreset), .start(start), .vectoring(vectoring),
        .x_in(x_in), .y_in(y_in), .z_in(z_in),
        .x_out(r.x), .y_out(r.y), .z_out(r.z), .busy(r.busy), .done(r.done));

`define CORDIC_LOWERED(K) \
    if (STEPS == K) begin : lowered_k``K \
        cordic_lw_roll_k``K roll_inst ( \
            .clock(clock), .sreset(sreset), .start(start), .vectoring(vectoring), \
            .x_in(x_in), .y_in(y_in), .z_in(z_in), \
            .x_out(o.x), .y_out(o.y), .z_out(o.z), .busy(o.busy), .done(o.done)); \
        cordic_lw_unr_k``K unr_inst ( \
            .clock(clock), .sreset(sreset), .start(start), .vectoring(vectoring), \
            .x_in(x_in), .y_in(y_in), .z_in(z_in), \
            .x_out(u.x), .y_out(u.y), .z_out(u.z), .busy(u.busy), .done(u.done)); \
    end

    `CORDIC_LOWERED(1)
    `CORDIC_LOWERED(2)
    `CORDIC_LOWERED(4)

`undef CORDIC_LOWERED

    int  roll_errors = 0;        // cycles where the rolled variant differs
    int  unr_errors = 0;         // cycles where the unrolled variant differs
    int  wrong = 0;              // results of the reference too far from the real ones
    int  rotations = 0;          // results checked, per mode
    int  vectors = 0;
    real xy_worst = 0.0;         // largest errors met, in units of the last place
    real z_worst = 0.0;
    real x_q, y_q, z_q;          // operands of the operation under way
    bit  vec_q;
    bit  pending = 1'b0;

    function automatic real abs(input real v);
        return (v < 0.0) ? -v : v;
    endfunction

    // The distance between two angles, in units of z, around the turn
    function automatic real angle_error(input real a, input real b);
        real d;
        d = abs(a - b);
        while (d >= 2.0 ** WIDTH) d = d - 2.0 ** WIDTH;
        return (d > 2.0 ** (WIDTH - 1)) ? 2.0 ** WIDTH - d : d;
    endfunction

    always @(posedge clock) begin
        if (sreset) begin
            pending = 1'b0;
        end
        else begin
            if (o !== r) begin
                if (roll_errors < 10)
                    $display("k%0d at %0t: lw_roll differs, ref %h, lw_roll %h", STEPS, $time, r, o);
                roll_errors = roll_errors + 1;
            end
            if (u !== r) begin
                if (unr_errors < 10)
                    $display("k%0d at %0t: lw_unr differs, ref %h, lw_unr %h", STEPS, $time, r, u);
                unr_errors = unr_errors + 1;
            end
            if (r.done && pending) begin
                real x_e, y_e, z_e, xy_err, z_err, a, m;
                m = $sqrt(x_q * x_q + y_q * y_q);
                a = z_q * TURN / (2.0 ** WIDTH);
                if (vec_q) begin
                    x_e = GAIN * m;
                    y_e = 0.0;
                    z_e = z_q + $atan2(y_q, x_q) * (2.0 ** WIDTH) / TURN;
                    vectors += 1;
                end
                else begin
                    x_e = GAIN * (x_q * $cos(a) - y_q * $sin(a));
                    y_e = GAIN * (x_q * $sin(a) + y_q * $cos(a));
                    z_e = 0.0;
                    rotations += 1;
                end
                xy_err = abs($itor(r.x) - x_e);
                if (abs($itor(r.y) - y_e) > xy_err) xy_err = abs($itor(r.y) - y_e);
                // the angle of a short vector is as coarse as its coordinates
                z_err = (vec_q && m < FAR) ? 0.0 : angle_error($itor(r.z), z_e);
                if (xy_err > xy_worst) xy_worst = xy_err;
                if (z_err > z_worst) z_worst = z_err;
                if (xy_err > XY_MAX || z_err > Z_MAX) begin
                    if (wrong < 10)
                        $display("k%0d: vectoring %0d, (%0.0f, %0.0f) angle %0.0f gives (%0d, %0d) %0d, expected (%0.1f, %0.1f) %0.1f",
                                 STEPS, vec_q, x_q, y_q, z_q, r.x, r.y, r.z, x_e, y_e, z_e);
                    wrong += 1;
                end
                pending = 1'b0;
            end
            if (start && !r.busy) begin
                x_q     = $itor(x_in);
                y_q     = $itor(y_in);
                z_q     = $itor(z_in);
                vec_q   = vectoring;
                pending = 1'b1;
            end
        end
    end

    // Prints the lane's counts, returns its errors
    function automatic int report();
        $display("  STEPS %0d: %0d rotations and %0d vectorings checked, %0d wrong, within %0.2f on x and y, %0.2f on z",
                 STEPS, rotations, vectors, wrong, xy_worst, z_worst);
        $display("    mismatching cycles: lw_roll %0d, lw_unr %0d", roll_errors, unr_errors);
        return wrong + roll_errors + unr_errors + 32'(rotations == 0) + 32'(vectors == 0);
    endfunction

endmodule

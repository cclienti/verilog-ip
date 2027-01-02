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
// Title         : Sequential and Pipelined CORDIC, bench
//-----------------------------------------------------------------------------
// File          : cordic_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-22
//-----------------------------------------------------------------------------
// Description :
// One lane per STEPS of 1, 2 and 4. In each, the hand-written cordic is
// checked against the same rotation or the same magnitude and angle
// computed in real numbers, within a few units of the last place.
//
// Each lane also holds the pipelined cordic_pipe, with a number of stages
// of the lane's own: one iteration per stage, 6 stages that do not divide
// the iterations evenly (3 3 3 3 2 2), and a single stage. It takes the start pulses as
// its in_valid: all of them, those the reference ignores while busy
// included, so that several operations are under way at once. A model of
// the operations in flight gives its out_valid at every cycle, each of
// its results is checked against real numbers as those of the reference
// are, and a result of the reference is compared bit for bit with the one
// the pipeline gave for the same start, which the bench delays up to the
// cycle of the reference.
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

    // Stages of the pipelined CORDIC of a lane, no more than WIDTH / STEPS
    function automatic int stages_of(input int lane);
        return (lane == 0) ? WIDTH : (lane == 1) ? 6 : 1;
    endfunction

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
        cordic_tb_lane #(.WIDTH(WIDTH), .STEPS(1 << g), .STAGES(stages_of(g))) check (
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

// The checks of one STEPS: the reference against real numbers, the
// pipelined one against real numbers and against the reference
module cordic_tb_lane #(
    parameter int WIDTH = 16,
    parameter int STEPS = 1,
    parameter int STAGES = 16    // of the pipelined CORDIC, no more than WIDTH / STEPS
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

    outs_t r;                    // reference

    cordic #(.WIDTH(WIDTH), .STEPS(STEPS)) ref_inst (
        .clock(clock), .sreset(sreset), .start(start), .vectoring(vectoring),
        .x_in(x_in), .y_in(y_in), .z_in(z_in),
        .x_out(r.x), .y_out(r.y), .z_out(r.z), .busy(r.busy), .done(r.done));

    // The pipelined CORDIC: a start is an in_valid, taken at every cycle.
    // Its result comes out DELAY cycles before the reference pulses done.
    localparam int DELAY = WIDTH / STEPS - STAGES;

    logic                    p_valid;
    logic signed [WIDTH+1:0] p_x, p_y;
    logic [WIDTH-1:0]        p_z;

    cordic_pipe #(.WIDTH(WIDTH), .STAGES(STAGES)) pipe_inst (
        .clock(clock), .sreset(sreset), .in_valid(start), .vectoring(vectoring),
        .x_in(x_in), .y_in(y_in), .z_in(z_in),
        .out_valid(p_valid), .x_out(p_x), .y_out(p_y), .z_out(p_z));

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

    // The errors of a result against the same operation in real numbers,
    // in units of the last place: the larger of those on x and y, and the
    // one on z
    task automatic errors_of(input bit vec, input real x, input real y, input real z,
                             input real x_r, input real y_r, input real z_r,
                             output real xy_err, output real z_err);
        real x_e, y_e, z_e, a, m;
        m = $sqrt(x * x + y * y);
        a = z * TURN / (2.0 ** WIDTH);
        if (vec) begin
            x_e = GAIN * m;
            y_e = 0.0;
            z_e = z + $atan2(y, x) * (2.0 ** WIDTH) / TURN;
        end
        else begin
            x_e = GAIN * (x * $cos(a) - y * $sin(a));
            y_e = GAIN * (x * $sin(a) + y * $cos(a));
            z_e = 0.0;
        end
        xy_err = abs(x_r - x_e);
        if (abs(y_r - y_e) > xy_err) xy_err = abs(y_r - y_e);
        // the angle of a short vector is as coarse as its coordinates
        z_err = (vec && m < FAR) ? 0.0 : angle_error(z_r, z_e);
    endtask

    // The operations in the pipeline: entry s entered s + 1 cycles ago
    bit [STAGES:0]           v_sr = '0;
    bit [STAGES:0]           vec_sr = '0;
    logic signed [WIDTH-1:0] x_sr [0:STAGES];
    logic signed [WIDTH-1:0] y_sr [0:STAGES];
    logic [WIDTH-1:0]        z_sr [0:STAGES];
    bit  p_valid_q = 1'b0;       // a result came out at the previous cycle
    int  pipe_valid_errors = 0;  // cycles where out_valid is not the model's
    int  pipe_wrong = 0;         // results of the pipeline too far from the real ones
    int  pipe_rotations = 0;     // results checked, per mode
    int  pipe_vectors = 0;
    int  pipe_adjacent = 0;      // of which right behind another
    int  pipe_same = 0;          // results of the reference compared with the pipeline's
    int  pipe_differs = 0;       // of which differ
    real pipe_xy_worst = 0.0;    // largest errors met, in units of the last place
    real pipe_z_worst = 0.0;

    // The outputs of the pipeline, entry d as they were d + 1 cycles ago
    typedef struct packed {
        logic                    valid;
        logic signed [WIDTH+1:0] x, y;
        logic [WIDTH-1:0]        z;
    } pipe_t;

    pipe_t p_now;                // at this cycle
    pipe_t p_dl [0:DELAY];
    pipe_t p_ref;                // at the cycle of the reference

    assign p_now = {p_valid, p_x, p_y, p_z};

    always @(posedge clock) begin
        if (!sreset) begin
            if (p_valid !== v_sr[STAGES]) begin
                if (pipe_valid_errors < 10)
                    $display("k%0d at %0t: pipe out_valid is %b, expected %b", STEPS, $time,
                             p_valid, v_sr[STAGES]);
                pipe_valid_errors += 1;
            end
            else if (p_valid) begin
                real xy_err, z_err;
                errors_of(vec_sr[STAGES], $itor(x_sr[STAGES]), $itor(y_sr[STAGES]),
                          $itor(z_sr[STAGES]), $itor(p_x), $itor(p_y), $itor(p_z), xy_err, z_err);
                if (vec_sr[STAGES]) pipe_vectors += 1;
                else                pipe_rotations += 1;
                pipe_adjacent += 32'(p_valid_q);
                if (xy_err > pipe_xy_worst) pipe_xy_worst = xy_err;
                if (z_err > pipe_z_worst) pipe_z_worst = z_err;
                if (xy_err > XY_MAX || z_err > Z_MAX) begin
                    if (pipe_wrong < 10)
                        $display("k%0d: pipe vectoring %0d, (%0d, %0d) angle %0d gives (%0d, %0d) %0d, off by %0.1f on x and y, %0.1f on z",
                                 STEPS, vec_sr[STAGES], x_sr[STAGES], y_sr[STAGES], z_sr[STAGES],
                                 p_x, p_y, p_z, xy_err, z_err);
                    pipe_wrong += 1;
                end
            end
        end
        p_valid_q = !sreset && v_sr[STAGES];
        for (int s = STAGES; s > 0; s--) begin
            x_sr[s] = x_sr[s-1];
            y_sr[s] = y_sr[s-1];
            z_sr[s] = z_sr[s-1];
        end
        x_sr[0] = x_in;
        y_sr[0] = y_in;
        z_sr[0] = z_in;
        vec_sr  = {vec_sr[STAGES-1:0], vectoring};
        v_sr    = sreset ? '0 : {v_sr[STAGES-1:0], start};
    end

    always @(posedge clock) begin
        if (sreset) begin
            pending = 1'b0;
        end
        else begin
            if (r.done && pending) begin
                real xy_err, z_err;
                errors_of(vec_q, x_q, y_q, z_q, $itor(r.x), $itor(r.y), $itor(r.z), xy_err, z_err);
                if (vec_q) vectors += 1;
                else       rotations += 1;
                if (xy_err > xy_worst) xy_worst = xy_err;
                if (z_err > z_worst) z_worst = z_err;
                if (xy_err > XY_MAX || z_err > Z_MAX) begin
                    if (wrong < 10)
                        $display("k%0d: vectoring %0d, (%0.0f, %0.0f) angle %0.0f gives (%0d, %0d) %0d, off by %0.1f on x and y, %0.1f on z",
                                 STEPS, vec_q, x_q, y_q, z_q, r.x, r.y, r.z, xy_err, z_err);
                    wrong += 1;
                end
                // the pipeline took the same start: the same bits, DELAY cycles ago
                p_ref = (DELAY == 0) ? p_now : p_dl[(DELAY == 0) ? 0 : DELAY-1];
                pipe_same += 1;
                if (p_ref.valid !== 1'b1 || p_ref.x !== r.x || p_ref.y !== r.y || p_ref.z !== r.z) begin
                    if (pipe_differs < 10)
                        $display("k%0d at %0t: pipe differs, ref (%0d, %0d) %0d, pipe valid %b (%0d, %0d) %0d",
                                 STEPS, $time, r.x, r.y, r.z, p_ref.valid, p_ref.x, p_ref.y, p_ref.z);
                    pipe_differs += 1;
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
        for (int d = DELAY; d > 0; d--) begin
            p_dl[d] = p_dl[d-1];
        end
        p_dl[0] = p_now;
    end

    // Prints the lane's counts, returns its errors
    function automatic int report();
        $display("  STEPS %0d: %0d rotations and %0d vectorings checked, %0d wrong, within %0.2f on x and y, %0.2f on z",
                 STEPS, rotations, vectors, wrong, xy_worst, z_worst);
        $display("    pipe, %0d stages: %0d rotations and %0d vectorings checked, %0d right behind another, %0d wrong, within %0.2f on x and y, %0.2f on z",
                 STAGES, pipe_rotations, pipe_vectors, pipe_adjacent, pipe_wrong, pipe_xy_worst, pipe_z_worst);
        $display("    pipe: %0d results of the reference compared, %0d differ, %0d cycles with a wrong out_valid",
                 pipe_same, pipe_differs, pipe_valid_errors);
        return wrong + 32'(rotations == 0) + 32'(vectors == 0)
               + pipe_wrong + pipe_differs + pipe_valid_errors + 32'(pipe_rotations == 0)
               + 32'(pipe_vectors == 0) + 32'(pipe_adjacent == 0) + 32'(pipe_same == 0);
    endfunction

endmodule

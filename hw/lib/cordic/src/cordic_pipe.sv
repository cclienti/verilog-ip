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
// Title         : Pipelined CORDIC, rotation and vectoring
//-----------------------------------------------------------------------------
// File          : cordic_pipe.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-28
//-----------------------------------------------------------------------------
// Description: The CORDIC of cordic, unrolled in space: its WIDTH
// iterations spread over STAGES stages, and an operation taken at every
// cycle. Operands given with in_valid come out as results with out_valid,
// STAGES + 1 cycles later, with the bits cordic gives. STAGES is free, 1
// to WIDTH: each stage has WIDTH / STAGES iterations, and the first
// WIDTH % STAGES of them one more. With WIDTH / STEPS stages a result
// comes out the cycle cordic pulses done for the same start.
//
// Rotation and vectoring, the gain and the angles are those of cordic.
// The operands are registered first, turned by a half turn when they lie
// beyond a quarter turn. Each stage runs its iterations on the registers
// of the one before, chained in one combinational block, and carries the
// mode along. The iteration numbers of a stage are constants:
// its shifts are wires and its angles are constants, where cordic has
// shifters and a table.
//
// The reset clears the valid bits only, which drops the operations under
// way. The data registers have no reset and no enable: the results change
// at every cycle and mean something with out_valid only.

`timescale 1 ns / 100 ps

module cordic_pipe #(
    parameter int WIDTH = 16,        // of the coordinates and angles, 8 to 24
    parameter int STAGES = 5         // stages the iterations are spread over, 1 to WIDTH
) (
    input logic                     clock,
    input logic                     sreset,

    input logic                     in_valid,  // take the operands
    input logic                     vectoring, // 1: bring y to 0, 0: bring the angle to 0
    input logic signed [WIDTH-1:0]  x_in,
    input logic signed [WIDTH-1:0]  y_in,
    input logic [WIDTH-1:0]         z_in,      // angle, 2^WIDTH is a turn

    output logic                    out_valid, // the results are those of an operation
    output logic signed [WIDTH+1:0] x_out,     // scaled by the CORDIC gain
    output logic signed [WIDTH+1:0] y_out,
    output logic [WIDTH-1:0]        z_out
);

    localparam int GUARD  = $clog2(WIDTH);      // fraction bits kept while iterating
    localparam int XW     = WIDTH + 2 + GUARD;  // the gain takes two bits
    localparam int ZW     = WIDTH + GUARD;

    // The iterations done before stage s: a stage has WIDTH / STAGES of
    // them, and the first WIDTH % STAGES one more
    function automatic int first_of(input int s);
        return s * (WIDTH / STAGES) + ((s < WIDTH % STAGES) ? s : WIDTH % STAGES);
    endfunction

    // atan(2^-n), 2^32 is a turn
    function automatic logic [31:0] atan(input logic [4:0] n);
        case (n)
            5'd0:  return 32'h20000000;
            5'd1:  return 32'h12e4051e;
            5'd2:  return 32'h09fb385b;
            5'd3:  return 32'h051111d4;
            5'd4:  return 32'h028b0d43;
            5'd5:  return 32'h0145d7e1;
            5'd6:  return 32'h00a2f61e;
            5'd7:  return 32'h00517c55;
            5'd8:  return 32'h0028be53;
            5'd9:  return 32'h00145f2f;
            5'd10: return 32'h000a2f98;
            5'd11: return 32'h000517cc;
            5'd12: return 32'h00028be6;
            5'd13: return 32'h000145f3;
            5'd14: return 32'h0000a2fa;
            5'd15: return 32'h0000517d;
            5'd16: return 32'h000028be;
            5'd17: return 32'h0000145f;
            5'd18: return 32'h00000a30;
            5'd19: return 32'h00000518;
            5'd20: return 32'h0000028c;
            5'd21: return 32'h00000146;
            5'd22: return 32'h000000a3;
            default: return 32'h00000029;
        endcase
    endfunction


    // The iterations of a stage, as in cordic: {x, y, z} after the count
    // iterations that start at number first
    function automatic logic [2*XW+ZW-1:0] iterations(input logic signed [XW-1:0] x_i,
                                                      input logic signed [XW-1:0] y_i,
                                                      input logic [ZW-1:0]        z_i,
                                                      input logic                 vec_i,
                                                      input int                   first,
                                                      input int                   count);
        logic signed [XW-1:0] x_n, y_n;   // x, y and z after the iterations so far
        logic [ZW-1:0]        z_n;
        logic signed [XW-1:0] x_s, y_s;   // x and y shifted by the iteration number
        logic [ZW-1:0]        a_s;        // the angle of the iteration
        logic [4:0]           n;          // iteration number
        x_n = x_i;
        y_n = y_i;
        z_n = z_i;
        for (int b = 0; b < count; b++) begin
            n   = 5'(first + b);
            x_s = x_n >>> n;
            y_s = y_n >>> n;
            a_s = ZW'((atan(n) + (32'd1 << (31 - ZW))) >> (32 - ZW));
            if (vec_i ? !y_n[XW-1] : z_n[ZW-1]) begin
                x_n = x_n + y_s;
                y_n = y_n - x_s;
                z_n = z_n + a_s;
            end
            else begin
                x_n = x_n - y_s;
                y_n = y_n + x_s;
                z_n = z_n - a_s;
            end
        end
        return {x_n, y_n, z_n};
    endfunction

    logic                 flip;       // the operands need a half turn first
    logic signed [XW-1:0] x_0, y_0;   // the operands, within a quarter turn of the x axis
    logic [ZW-1:0]        z_0;

    always_comb begin
        flip = vectoring ? x_in[WIDTH-1] : z_in[WIDTH-1] ^ z_in[WIDTH-2];
        x_0  = XW'(x_in) <<< GUARD;
        y_0  = XW'(y_in) <<< GUARD;
        if (flip) begin
            x_0 = -x_0;
            y_0 = -y_0;
        end
        z_0 = {z_in[WIDTH-1] ^ flip, z_in[WIDTH-2:0], {GUARD{1'b0}}};
    end

    // Entry s is an operation after s stages
    logic signed [XW-1:0] x [0:STAGES];    // the vector
    logic signed [XW-1:0] y [0:STAGES];
    logic [ZW-1:0]        z [0:STAGES];    // the angle
    logic                 vec [0:STAGES-1]; // vectoring
    logic [STAGES:0]      valid;

    always_ff @(posedge clock) begin
        x[0]   <= x_0;
        y[0]   <= y_0;
        z[0]   <= z_0;
        vec[0] <= vectoring;
        for (int s = 0; s < STAGES; s++) begin
            {x[s+1], y[s+1], z[s+1]} <= iterations(x[s], y[s], z[s], vec[s], first_of(s),
                                                    first_of(s + 1) - first_of(s));
            if (s + 1 < STAGES) begin
                vec[s+1] <= vec[s];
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
    assign x_out     = x[STAGES][XW-1:GUARD];
    assign y_out     = y[STAGES][XW-1:GUARD];
    assign z_out     = z[STAGES][ZW-1:GUARD];

endmodule

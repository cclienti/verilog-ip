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
// Title         : Sequential CORDIC, rotation and vectoring
//-----------------------------------------------------------------------------
// File          : cordic.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-22
//-----------------------------------------------------------------------------
// Description: Rotates a vector by an angle, or finds the magnitude and the
// angle of a vector, with shifts and additions: STEPS iterations per
// cycle, WIDTH iterations in all. A start pulse in IDLE takes the
// operands; WIDTH / STEPS cycles later the results are in place, done
// pulses for one cycle and they hold until the next start. A start while
// busy is ignored. STEPS divides WIDTH.
//
// Rotation (vectoring = 0): (x_out, y_out) is (x_in, y_in) turned by z_in,
// z_out is what is left of the angle. Vectoring (vectoring = 1): x_out is
// the magnitude of (x_in, y_in), z_out is z_in plus its angle, y_out what
// is left of y. x_out and y_out carry the gain of the algorithm, 1.6468.
//
// Iteration n turns the vector by atan(2^-n), one way or the other, which
// covers a quarter turn on each side; an operand beyond is first turned
// by a half turn. The STEPS iterations of a cycle are chained in one
// combinational block.
//
// Written as the conventional reference: an enumerated state, a cycle
// counter, one registered process.

`timescale 1 ns / 100 ps

module cordic #(
    parameter int WIDTH = 16,        // of the coordinates and angles, 8 to 24
    parameter int STEPS = 1          // iterations per cycle
) (
    input logic                     clock,
    input logic                     sreset,

    input logic                     start,     // one-cycle pulse: take the operands
    input logic                     vectoring, // 1: bring y to 0, 0: bring the angle to 0
    input logic signed [WIDTH-1:0]  x_in,
    input logic signed [WIDTH-1:0]  y_in,
    input logic [WIDTH-1:0]         z_in,      // angle, 2^WIDTH is a turn

    output logic signed [WIDTH+1:0] x_out,     // scaled by the CORDIC gain
    output logic signed [WIDTH+1:0] y_out,
    output logic [WIDTH-1:0]        z_out,
    output logic                    busy,      // high while the iterations run
    output logic                    done       // one cycle, the results are in place
);

    localparam int GUARD  = $clog2(WIDTH);      // fraction bits kept while iterating
    localparam int XW     = WIDTH + 2 + GUARD;  // the gain takes two bits
    localparam int ZW     = WIDTH + GUARD;
    localparam int CYCLES = WIDTH / STEPS;      // cycles per operation
    localparam int CW     = (CYCLES > 1) ? $clog2(CYCLES) : 1;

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

    enum logic { IDLE, RUN } state;

    logic signed [XW-1:0] x, y;       // the vector
    logic [ZW-1:0]        z;          // the angle
    logic                 vec;        // vectoring, latched
    logic                 flip;       // the operands need a half turn first
    logic signed [XW-1:0] x_0, y_0;   // the operands, within a quarter turn of the x axis
    logic [ZW-1:0]        z_0;
    logic signed [XW-1:0] x_n, y_n;   // x, y and z after the iterations of a cycle
    logic [ZW-1:0]        z_n;
    logic signed [XW-1:0] x_s, y_s;   // x and y shifted by the iteration number
    logic [ZW-1:0]        a_s;        // the angle of the iteration
    logic [4:0]           n;          // iteration number
    logic [CW-1:0]        cnt;        // cycles done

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

    always_comb begin
        x_n = x;
        y_n = y;
        z_n = z;
        for (int b = 0; b < STEPS; b++) begin
            n   = 5'(cnt * STEPS + b);
            x_s = x_n >>> n;
            y_s = y_n >>> n;
            a_s = ZW'((atan(n) + (32'd1 << (31 - ZW))) >> (32 - ZW));
            if (vec ? !y_n[XW-1] : z_n[ZW-1]) begin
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
    end

    assign x_out = x[XW-1:GUARD];
    assign y_out = y[XW-1:GUARD];
    assign z_out = z[ZW-1:GUARD];
    assign busy  = (state == RUN);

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
                        x     <= x_0;
                        y     <= y_0;
                        z     <= z_0;
                        vec   <= vectoring;
                        cnt   <= '0;
                        state <= RUN;
                    end
                end
                RUN: begin
                    x <= x_n;
                    y <= y_n;
                    z <= z_n;
                    if (cnt == CW'(CYCLES - 1)) begin
                        done  <= 1'b1;
                        state <= IDLE;
                    end
                    else begin
                        cnt <= cnt + 1'b1;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end

endmodule

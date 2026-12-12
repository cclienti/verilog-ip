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
// Title         : RMII MAC Transmitter (Fast Ethernet), lockstep bench of the
//                 lowered variants
//-----------------------------------------------------------------------------
// File          : rmii_mac_tx_lw_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-10-25
//-----------------------------------------------------------------------------
// Description :
// The hand-written rmii_mac_tx is the reference. The two variants lowered by
// verilower from their behavioural sources -- rmii_mac_tx_lw_dec, axi_tready
// decoded, and rmii_mac_tx_lw_reg, axi_tready registered -- receive the same
// unconstrained random inputs, reset pulses included, and every output of
// each is compared with the reference on every cycle. The reference's
// per-state cycle counts and transitions prove that the stimulus reached
// every state and every exit; an exit never taken is an error.

`timescale 1 ns / 100 ps

module rmii_mac_tx_lw_tb;

    localparam int CYCLES = 1_000_000;

    logic       clock = 1'b0;            // 50 MHz
    logic       srst  = 1'b1;            // synchronous reset, random pulses
    logic       axi_tvalid = 1'b0;       // random input, shared by all three
    logic       axi_tlast  = 1'b0;       // random input, shared by all three
    logic [1:0] axi_tdata  = 2'b00;      // random input, shared by all three
    logic       axi_tuser  = 1'b0;       // random input, shared by all three

    logic       ref_tready, dec_tready, reg_tready;  // axi_tready of each side
    logic [1:0] ref_txd, dec_txd, reg_txd;           // txd of each side
    logic       ref_txen, dec_txen, reg_txen;        // txen of each side

    integer     dec_errors = 0;          // cycles where the decoded variant differs
    integer     reg_errors = 0;          // cycles where the registered variant differs
    integer     errors = 0;              // total, coverage holes included
    integer     cycle  = 0;              // cycles since time 0
    integer     visits [0:4];            // cycles spent in each reference state
    integer     edges [0:4][0:4];        // reference transitions, from x to
    integer     frames = 0;              // reference txen rising edges
    logic       ref_txen_q = 1'b0;       // reference txen, one cycle late

    always #10 clock = !clock;

    rmii_mac_tx ref_inst (
        .clock(clock), .srst(srst),
        .axi_tvalid(axi_tvalid), .axi_tlast(axi_tlast), .axi_tdata(axi_tdata),
        .axi_tuser(axi_tuser), .axi_tready(ref_tready),
        .txd(ref_txd), .txen(ref_txen));

    rmii_mac_tx_lw_dec dec_inst (
        .clock(clock), .srst(srst),
        .axi_tvalid(axi_tvalid), .axi_tlast(axi_tlast), .axi_tdata(axi_tdata),
        .axi_tuser(axi_tuser), .axi_tready(dec_tready),
        .txd(dec_txd), .txen(dec_txen));

    rmii_mac_tx_lw_reg reg_inst (
        .clock(clock), .srst(srst),
        .axi_tvalid(axi_tvalid), .axi_tlast(axi_tlast), .axi_tdata(axi_tdata),
        .axi_tuser(axi_tuser), .axi_tready(reg_tready),
        .txd(reg_txd), .txen(reg_txen));

    // Inputs change right after the edge, through nonblocking drives, so
    // all three sample the same values on the next edge. Long valid runs
    // keep frames alive past the preamble; tuser and tlast are rare enough
    // that DATA lasts, frequent enough that every exit is taken.
    always @(posedge clock) begin
        cycle <= cycle + 1;
        srst  <= (cycle < 4) || ($urandom_range(0, 19_999) == 0);
        axi_tvalid <= ($urandom_range(0, 99) < 97);
        axi_tlast  <= ($urandom_range(0, 63) == 0);
        axi_tuser  <= ($urandom_range(0, 255) == 0);
        axi_tdata  <= 2'($urandom);
    end

    // Compared on the rising edge, which reads the values of the cycle that
    // ends there: every output settles before it, and every update after it
    // is nonblocking
    always @(posedge clock) begin
        if (!srst) begin
            if ({ref_tready, ref_txd, ref_txen} !== {dec_tready, dec_txd, dec_txen}) begin
                if (dec_errors < 10)
                    $display("cycle %0d: ref tready=%b txd=%b txen=%b, lw_dec tready=%b txd=%b txen=%b",
                             cycle, ref_tready, ref_txd, ref_txen, dec_tready, dec_txd, dec_txen);
                dec_errors = dec_errors + 1;
            end
            if ({ref_tready, ref_txd, ref_txen} !== {reg_tready, reg_txd, reg_txen}) begin
                if (reg_errors < 10)
                    $display("cycle %0d: ref tready=%b txd=%b txen=%b, lw_reg tready=%b txd=%b txen=%b",
                             cycle, ref_tready, ref_txd, ref_txen, reg_tready, reg_txd, reg_txen);
                reg_errors = reg_errors + 1;
            end
            visits[ref_inst.state] = visits[ref_inst.state] + 1;
            edges[ref_inst.state][ref_inst.next_state] =
                edges[ref_inst.state][ref_inst.next_state] + 1;
        end
        if (ref_txen && !ref_txen_q) frames = frames + 1;
        ref_txen_q = ref_txen;
    end

    initial begin
        for (int i = 0; i < 5; i++) begin
            visits[i] = 0;
            for (int j = 0; j < 5; j++) edges[i][j] = 0;
        end
        wait (cycle == CYCLES);
        $display("rmii_mac_tx_lw_tb: %0d cycles, %0d frames on the wire", CYCLES, frames);
        $display("  mismatching cycles: lw_dec %0d, lw_reg %0d", dec_errors, reg_errors);
        $display("  cycles per state: IDLE %0d PREAMBLE %0d DATA %0d DRAIN %0d IFG %0d",
                 visits[0], visits[1], visits[2], visits[3], visits[4]);
        // Every exit of the reference: IDLE to PREAMBLE and to DRAIN (dead
        // on arrival), PREAMBLE to DATA, DATA to IFG and to DRAIN, DRAIN to
        // IFG, IFG to IDLE. State 0..4 is IDLE, PREAMBLE, DATA, DRAIN, IFG.
        $display("  exits: IDLE>PRE %0d IDLE>DRAIN %0d PRE>DATA %0d DATA>IFG %0d DATA>DRAIN %0d DRAIN>IFG %0d IFG>IDLE %0d",
                 edges[0][1], edges[0][3], edges[1][2], edges[2][4], edges[2][3], edges[3][4], edges[4][0]);
        errors = dec_errors + reg_errors;
        if (edges[0][1] == 0 || edges[0][3] == 0 || edges[1][2] == 0 || edges[2][4] == 0 ||
            edges[2][3] == 0 || edges[3][4] == 0 || edges[4][0] == 0) begin
            $display("  an exit of the reference was never taken");
            errors = errors + 1;
        end
        if (errors == 0)
            $display("rmii_mac_tx_lw_tb: ALL TESTS PASSED");
        else
            $display("rmii_mac_tx_lw_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

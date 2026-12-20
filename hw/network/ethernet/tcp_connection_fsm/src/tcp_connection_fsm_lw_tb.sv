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
// Title         : TCP connection state machine, lockstep bench
//-----------------------------------------------------------------------------
// File          : tcp_connection_fsm_lw_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-19
//-----------------------------------------------------------------------------
// Description :
// The hand-written tcp_connection_fsm and tcp_connection_fsm_lw, lowered
// by verilower from its behavioural source, receive the same inputs, and
// every output bit is compared on every cycle out of reset.
//
// The levels change at random and the events pulse at random, each with
// its own rate, several in one cycle included, so that every state is
// left by every event that leaves it. Reset pulses fall anywhere. Every
// transition of the hand-written machine must be seen.

`timescale 1 ns / 100 ps

module tcp_connection_fsm_lw_tb;

    localparam int CYCLES = 1_000_000;

    logic clock = 1'b0;          // 100 MHz
    logic sreset = 1'b1;         // synchronous reset, random pulses
    logic listen = 1'b0;         // levels
    logic clear_done = 1'b0;
    logic close_ready = 1'b0;
    logic syn_rx = 1'b0;         // events
    logic ctl_acked = 1'b0;
    logic fin_rx = 1'b0;
    logic rst_rx = 1'b0;
    logic give_up = 1'b0;

    // Every output of one side
    typedef struct packed {
        logic clear, listening, syn_ack_pending, connected, rx_open, tx_open, fin_pending;
    } outs_t;

    outs_t r;                    // reference, hand-written
    outs_t l;                    // lowered

    always #5 clock = !clock;

`define FSM_INST(MOD, INST, X) \
    MOD INST ( \
        .clock(clock), .sreset(sreset), .listen(listen), .clear_done(clear_done), \
        .close_ready(close_ready), .syn_rx(syn_rx), .ctl_acked(ctl_acked), .fin_rx(fin_rx), \
        .rst_rx(rst_rx), .give_up(give_up), .clear(X.clear), .listening(X.listening), \
        .syn_ack_pending(X.syn_ack_pending), .connected(X.connected), .rx_open(X.rx_open), \
        .tx_open(X.tx_open), .fin_pending(X.fin_pending));

    `FSM_INST(tcp_connection_fsm, ref_inst, r)
    `FSM_INST(tcp_connection_fsm_lw, lw_inst, l)

`undef FSM_INST

    //-------------------------------------------
    // Stimulus
    //-------------------------------------------
    int cycle = 0;

    always @(posedge clock) begin
        cycle  <= cycle + 1;
        sreset <= (cycle < 4) || ($urandom_range(0, 4999) == 0);
        if ($urandom_range(0, 7) == 0) listen <= !listen;
        if ($urandom_range(0, 3) == 0) clear_done <= !clear_done;
        if ($urandom_range(0, 9) == 0) close_ready <= !close_ready;
        syn_rx    <= ($urandom_range(0, 5) == 0);
        ctl_acked <= ($urandom_range(0, 7) == 0);
        fin_rx    <= ($urandom_range(0, 9) == 0);
        rst_rx    <= ($urandom_range(0, 39) == 0);
        give_up   <= ($urandom_range(0, 39) == 0);
    end

    //-------------------------------------------
    // Comparison
    //-------------------------------------------
    int errors = 0;
    int lw_errors = 0;           // cycles where the lowered machine differs
    int edges[8][8];             // transitions of the hand-written machine
    logic [2:0] prev_state = '0;

    always @(posedge clock) begin
        if (!sreset) begin
            if (l !== r) begin
                if (lw_errors < 10)
                    $display("cycle %0d: lw differs, ref %b, lw %b", cycle, r, l);
                lw_errors += 1;
            end
            if (prev_state != ref_inst.state)
                edges[prev_state][ref_inst.state] += 1;
        end
        prev_state = ref_inst.state;
    end

    // The transitions the hand-written machine can take, by encoding:
    // CLOSED 0, LISTEN 1, SYN_RCVD 2, ESTABLISHED 3, CLOSE_WAIT 4, LAST_ACK 5
    function automatic bit legal(int a, int b);
        case (a)
            0: return b == 1;
            1: return b == 2;
            2: return b == 0 || b == 3;
            3: return b == 0 || b == 4;
            4: return b == 0 || b == 5;
            5: return b == 0;
            default: return 0;
        endcase
    endfunction

    initial begin
        int missing;
        wait (cycle == CYCLES);
        missing = 0;
        $display("tcp_connection_fsm_lw_tb: %0d cycles", CYCLES);
        $display("  mismatching cycles: lw %0d", lw_errors);
        for (int a = 0; a < 6; a++)
            for (int b = 0; b < 6; b++)
                if (legal(a, b)) begin
                    $display("  transition %0d>%0d: %0d", a, b, edges[a][b]);
                    missing += (edges[a][b] == 0);
                end
        errors = lw_errors + missing;
        if (errors == 0)
            $display("tcp_connection_fsm_lw_tb: ALL TESTS PASSED");
        else
            $display("tcp_connection_fsm_lw_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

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
// Title         : UART Register Interface, lockstep bench
//-----------------------------------------------------------------------------
// File          : uart_reg_if_lw_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-19
//-----------------------------------------------------------------------------
// Description :
// The hand-written uart_reg_if and the two variants lowered by verilower
// from their behavioural sources receive the same inputs, each with its
// registers looped back to value_in. uart_reg_if_lw keeps the datapath
// of the hand-written design: every output bit is compared on every cycle
// out of reset. uart_reg_if_lw_unr has no byte counter, so uart_tx_value
// is compared only where it is written; uart_tx_value_write and value_out
// are compared on every cycle. After a reset in a state that raises a
// flag, the hand-written design acts on the flag and the lowered ones do
// not: the comparison then allows the difference (see spur and resync).
//
// The host sends random commands: reads and writes of any register, an
// index with stray high bits, stray bytes between commands, gaps of one to
// four cycles between bytes, an unknown action. No random byte is an "S".
// The UART answers
// a byte sent after zero to five cycles, sometimes with a stray done.
// Reset pulses fall mid-command. Every transition of the hand-written
// machine must be seen.

`timescale 1 ns / 100 ps

module uart_reg_if_lw_tb;

    localparam int NB     = 4;           // bytes per register, the default
    localparam int NR     = 8;           // registers, the default
    localparam int CYCLES = 1_000_000;

    logic       clock = 1'b0;            // 100 MHz
    logic       srst = 1'b1;             // synchronous reset, random pulses
    logic [7:0] rx_value = '0;           // UART received byte, shared input
    logic       rx_ready = 1'b0;
    logic       tx_done = 1'b0;          // UART sent the byte, shared input

    // Every output of one side
    typedef struct packed {
        logic [NR-1:0][NB-1:0][7:0] value_out;
        logic [7:0]                 tx_value;
        logic                       tx_write;
    } outs_t;

    outs_t r;                    // reference, hand-written
    outs_t l;                    // lowered, control only
    outs_t u;                    // lowered, bytes unrolled

    always #5 clock = !clock;

    uart_reg_if ref_inst (
        .clock(clock), .srst(srst), .uart_rx_value(rx_value), .uart_rx_value_ready(rx_ready),
        .uart_tx_value(r.tx_value), .uart_tx_value_write(r.tx_write),
        .uart_tx_value_done(tx_done), .value_in(r.value_out), .value_out(r.value_out));

    uart_reg_if_lw lw_inst (
        .clock(clock), .srst(srst), .uart_rx_value(rx_value), .uart_rx_value_ready(rx_ready),
        .uart_tx_value(l.tx_value), .uart_tx_value_write(l.tx_write),
        .uart_tx_value_done(tx_done), .value_in(l.value_out), .value_out(l.value_out));

    uart_reg_if_lw_unr unr_inst (
        .clock(clock), .srst(srst), .uart_rx_value(rx_value), .uart_rx_value_ready(rx_ready),
        .uart_tx_value(u.tx_value), .uart_tx_value_write(u.tx_write),
        .uart_tx_value_done(tx_done), .value_in(u.value_out), .value_out(u.value_out));

    //-------------------------------------------
    // Host: commands, byte by byte
    //-------------------------------------------
    int cycle = 0;

    always @(posedge clock) begin
        cycle <= cycle + 1;
        srst  <= (cycle < 4) || ($urandom_range(0, 19999) == 0);
    end

    // One byte, after a gap of one to four cycles
    task automatic send(input logic [7:0] value);
        repeat ($urandom_range(1, 4)) @(posedge clock);
        rx_value <= value;
        rx_ready <= 1'b1;
        @(posedge clock);
        rx_ready <= 1'b0;
    endtask

    int reads = 0;               // commands sent, by kind
    int writes = 0;
    int unknowns = 0;

    // A random byte, never "S": it would start a command out of step
    function automatic logic [7:0] any_byte();
        logic [7:0] b;
        b = 8'($urandom);
        return (b == "S") ? 8'h00 : b;
    endfunction

    // A byte that is neither an action nor an "S"
    function automatic logic [7:0] unknown_action();
        logic [7:0] b;
        b = any_byte();
        return (b == "R" || b == "W") ? 8'h00 : b;
    endfunction

    initial begin
        logic [7:0] index;
        int         k;
        forever begin
            k     = $urandom_range(0, 8) == 0 ? 2 : $urandom_range(0, 1);
            index = ($urandom_range(0, 9) == 0) ? any_byte() : 8'($urandom_range(0, NR - 1));
            if ($urandom_range(0, 9) == 0)
                send(any_byte());                         // a stray byte
            send("S");
            send(index);
            if (k == 0) begin
                send("R");
                reads += 1;
                // Wait for the response to end; a byte with no gap can
                // be missed, then the next command takes the machine back
                @(posedge clock);
                for (int t = 0; t < 64 && ref_inst.state_reg != 0; t++) @(posedge clock);
            end
            else if (k == 1) begin
                send("W");
                writes += 1;
                repeat (NB) send(any_byte());
            end
            else begin
                send(unknown_action());
                unknowns += 1;
            end
        end
    end

    //-------------------------------------------
    // UART: done after each byte written
    //-------------------------------------------
    int tx_wait = 0;             // cycles before the done of the byte sent, plus one

    always @(posedge clock) begin
        tx_done <= ($urandom_range(0, 999) == 0);
        if (r.tx_write)
            tx_wait <= $urandom_range(1, 6);
        else if (tx_wait == 1) begin
            tx_done <= 1'b1;
            tx_wait <= 0;
        end
        else if (tx_wait > 1)
            tx_wait <= tx_wait - 1;
    end

    //-------------------------------------------
    // Comparison
    //-------------------------------------------
    int lw_errors = 0;           // cycles where the control-only variant differs
    int unr_errors = 0;          // cycles where the unrolled variant differs
    int errors = 0;
    int edges[8][8];             // transitions of the hand-written machine
    logic [2:0] prev_state = '0;

    // A reset in a state that raises a flag: reset-gated decoders hold the
    // flags at their reset values, the hand-written one acts on them, and so
    // does a lowered variant whose flags are bits of its state register.
    // The registered write strobe, which no reset clears, then rises in the
    // cycle after the reset (spur), or stays low behind a gated decoder. Its byte counter and response word,
    // which no reset clears either, differ until the word of the next
    // index reaches uart_tx_value, three cycles after the index is latched
    // (resync): uart_tx_value is then compared only where it is written.
    bit spur = 1'b0;
    bit resync = 1'b0;
    int settle = 0;
    int resyncs = 0;             // such resets

    // The outputs of a lowered variant differ from the reference's
    function automatic bit differs(outs_t x, bit loose);
        if (spur ? x.tx_write !== 1'b0 && x.tx_write !== r.tx_write : x.tx_write !== r.tx_write)
            return 1;
        if (x.value_out !== r.value_out)
            return 1;
        if (loose || spur)
            return r.tx_write && !spur && x.tx_value !== r.tx_value;
        return x.tx_value !== r.tx_value;
    endfunction

    always @(posedge clock) begin
        if (!srst) begin
            if (differs(l, resync)) begin
                if (lw_errors < 10)
                    $display("cycle %0d: lw differs, ref %h, lw %h", cycle, r, l);
                lw_errors = lw_errors + 1;
            end
            if (differs(u, 1'b1)) begin
                if (unr_errors < 10)
                    $display("cycle %0d: lw_unr differs, ref %h, lw_unr %h", cycle, r, u);
                unr_errors = unr_errors + 1;
            end
            if (prev_state != ref_inst.state_reg)
                edges[prev_state][ref_inst.state_reg] += 1;
        end
        prev_state = ref_inst.state_reg;

        // The windows of the next cycle
        spur = 1'b0;
        if (srst && (ref_inst.byte_counter_incr || ref_inst.byte_counter_reset)) begin
            spur   = ref_inst.uart_tx_value_write_comb;
            resync = 1'b1;
            settle = 0;
            resyncs += 1;
        end
        else if (resync && !srst) begin
            if (settle > 0) begin
                settle -= 1;
                resync = (settle != 0);
            end
            else if (ref_inst.state_reg == 2)
                settle = 3;
        end
    end

    // The transitions the hand-written machine can take
    function automatic bit legal(int a, int b);
        case (a)
            0: return b == 1;
            1: return b == 2;
            2: return b == 3;
            3: return b == 0 || b == 4 || b == 6;
            4: return b == 0 || b == 5;
            5: return b == 4;
            6: return b == 7;
            7: return b == 0 || b == 6;
            default: return 0;
        endcase
    endfunction

    initial begin
        int missing;
        wait (cycle == CYCLES);
        missing = 0;
        $display("uart_reg_if_lw_tb: %0d cycles, %0d reads, %0d writes, %0d unknown actions",
                 CYCLES, reads, writes, unknowns);
        $display("  mismatching cycles: lw %0d, lw_unr %0d", lw_errors, unr_errors);
        $display("  resets in a state that raises a flag: %0d", resyncs);
        for (int a = 0; a < 8; a++)
            for (int b = 0; b < 8; b++)
                if (legal(a, b) && edges[a][b] == 0) begin
                    $display("  transition %0d>%0d never taken", a, b);
                    missing += 1;
                end
        errors = lw_errors + unr_errors + missing;
        if (errors == 0)
            $display("uart_reg_if_lw_tb: ALL TESTS PASSED");
        else
            $display("uart_reg_if_lw_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

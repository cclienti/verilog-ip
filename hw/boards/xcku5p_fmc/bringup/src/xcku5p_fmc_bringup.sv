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
// Title         : XCKU5P-FMC Board Bring-up
//-----------------------------------------------------------------------------
// File          : xcku5p_fmc_bringup.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-31
// Last modified : 2026-12-31
//-----------------------------------------------------------------------------
// Description: First design for the OpenSourceSDRLab XCKU5P-FMC board.
// It exists to prove the board's basic resources and this repository's
// flow on the part, nothing more: the 200 MHz differential oscillator,
// the four LEDs, the four keys, and the UART behind the FT2232HQ of the
// USB debug port.
//
// What each resource shows once the bitstream is loaded:
//
//   - LED1 blinks at about 1.5 Hz: the oscillator runs and is 200 MHz.
//   - Characters typed on the serial port, 115200 baud 8N1, come back:
//     both UART pins are the right way round, and the baud rate being
//     derived from SYSTEM_FREQ, the clock frequency is right as well.
//     LED2 flashes on every byte received, LED3 on every byte sent.
//   - LED4 is lit while KEY2, KEY3 or KEY4 is held.
//   - KEY1 is the reset: held, the heartbeat stops and nothing is
//     echoed.
//
// The keys read low when pressed and the LEDs light on a high level.
// Both polarities are taken from the vendor's example designs, not
// from the schematic; the first run on the board is what confirms
// them.
//
// The echo holds one byte: a byte that arrives while the previous one
// is still being sent waits in a register.
//
// Typed characters are what this is for. An unbroken stream from a
// host even slightly faster than this clock's 115200 is not received
// reliably: simple_uart_rx returns to idle at the end of its own stop
// bit, so each back-to-back frame is taken a little later than the one
// before until a bit slips -- three frames at 2 % in simulation. That
// is the receiver's limit, not this wrapper's.

`timescale 1 ns / 100 ps

module xcku5p_fmc_bringup
#(
    parameter int SYSTEM_FREQ = 200_000_000,  // sys_clk frequency in Hz
    parameter int BAUD_RATE   = 115_200,      // UART baud rate, 8N1
    parameter int BEAT_W      = 27,           // heartbeat divider, ~1.5 Hz blink
    parameter int STRETCH_W   = 24            // activity stretch, ~84 ms
)
(
    input logic        sys_clk_p,  // 200 MHz oscillator, T24
    input logic        sys_clk_n,  // 200 MHz oscillator, U24

    input logic [3:0]  key_n,      // KEY1..KEY4, low when pressed; KEY1 is the reset

    input logic        uart_rx,    // FPGA_UART_RX, from the FT2232HQ
    output logic       uart_tx,    // FPGA_UART_TX, to the FT2232HQ

    // LED1..LED4: heartbeat, byte received, byte sent, KEY2..KEY4 held
    output logic [3:0] led
);

    //-------------------------------------------
    // Clock: the differential oscillator onto a
    // global buffer, the design's only clock
    //-------------------------------------------
    logic clock;  // 200 MHz, the design's only clock

`ifdef SYNTHESIS
    logic sys_clk;  // oscillator after the differential input buffer

    IBUFDS sys_clk_ibufds
    (
        .I  (sys_clk_p),
        .IB (sys_clk_n),
        .O  (sys_clk)
    );

    BUFG sys_clk_bufg
    (
        .I (sys_clk),
        .O (clock)
    );
`else
    assign clock = sys_clk_p;

    // Read here so that the port is not left unused out of synthesis
    logic unused_sys_clk_n;
    assign unused_sys_clk_n = sys_clk_n;
`endif

    //-------------------------------------------
    // Reset: the init values cover power-on, and
    // KEY1 goes through a shift register that
    // synchronizes it and holds the reset eight
    // cycles past its release
    //-------------------------------------------
    logic [7:0] rst_shift = '1;    // KEY1 synchronizer and stretcher
    logic       sreset    = 1'b1;  // synchronous reset, active high

    always_ff @(posedge clock) begin
        rst_shift <= {rst_shift[6:0], !key_n[0]};
        sreset    <= |rst_shift;
    end

    //-------------------------------------------
    // Asynchronous inputs: KEY2..KEY4 and the
    // UART receive line, two flops each. The
    // receive line idles high
    //-------------------------------------------
    (* ASYNC_REG = "TRUE" *) logic [2:0] key_meta = '0;    // KEY2..KEY4 pressed, first flop
    (* ASYNC_REG = "TRUE" *) logic [2:0] key_sync = '0;    // KEY2..KEY4 pressed, synchronized
    (* ASYNC_REG = "TRUE" *) logic       rx_meta  = 1'b1;  // receive line, first flop
    (* ASYNC_REG = "TRUE" *) logic       rx_sync  = 1'b1;  // receive line, synchronized

    always_ff @(posedge clock) begin
        key_meta <= ~key_n[3:1];
        key_sync <= key_meta;
        rx_meta  <= uart_rx;
        rx_sync  <= rx_meta;
    end

    //-------------------------------------------
    // The UART
    //-------------------------------------------
    logic [7:0] rx_value;  // received byte
    logic       rx_ready;  // received byte strobe
    logic [7:0] tx_value;  // byte to send
    logic       tx_write;  // send strobe
    logic       tx_done;   // byte sent strobe

    simple_uart
    #(
        .SYSTEM_FREQ (SYSTEM_FREQ),
        .BAUD_RATE   (BAUD_RATE)
    )
    simple_uart_inst
    (
        .clock          (clock),
        .srst           (sreset),
        .rx_bit         (rx_sync),
        .tx_bit         (uart_tx),
        .rx_value       (rx_value),
        .rx_value_ready (rx_ready),
        .tx_value       (tx_value),
        .tx_value_write (tx_write),
        .tx_value_done  (tx_done)
    );

    //-------------------------------------------
    // Echo: a received byte waits in hold until
    // the transmitter is free. The transmitter
    // takes a byte only when idle, so tx_busy
    // covers it from the write to its done strobe
    //-------------------------------------------
    logic [7:0] hold;        // byte waiting for the transmitter
    logic       hold_valid;  // hold carries a byte not yet sent
    logic       tx_busy;     // a byte is being sent

    always_ff @(posedge clock) begin
        if (sreset) begin
            hold_valid <= 1'b0;
            tx_busy    <= 1'b0;
            tx_write   <= 1'b0;
        end
        else begin
            tx_write <= 1'b0;

            if (tx_done) begin
                tx_busy <= 1'b0;
            end

            if (hold_valid && !tx_busy) begin
                tx_value   <= hold;
                tx_write   <= 1'b1;
                tx_busy    <= 1'b1;
                hold_valid <= 1'b0;
            end

            // After the send above: a byte received in the cycle that
            // empties hold refills it
            if (rx_ready) begin
                hold       <= rx_value;
                hold_valid <= 1'b1;
            end
        end
    end

    //-------------------------------------------
    // LEDs: one heartbeat divider, one stretch
    // counter per activity strobe
    //-------------------------------------------
    logic [BEAT_W-1:0]    beat_cnt;    // free-running heartbeat divider
    logic [STRETCH_W-1:0] rx_stretch;  // byte received hold
    logic [STRETCH_W-1:0] tx_stretch;  // byte sent hold

    always_ff @(posedge clock) begin
        if (sreset) begin
            beat_cnt   <= '0;
            rx_stretch <= '0;
            tx_stretch <= '0;
        end
        else begin
            beat_cnt <= beat_cnt + 1'b1;

            if (rx_ready) begin
                rx_stretch <= '1;
            end
            else if (rx_stretch != '0) begin
                rx_stretch <= rx_stretch - 1'b1;
            end

            if (tx_write) begin
                tx_stretch <= '1;
            end
            else if (tx_stretch != '0) begin
                tx_stretch <= tx_stretch - 1'b1;
            end
        end
    end

    assign led[0] = beat_cnt[BEAT_W-1];
    assign led[1] = rx_stretch != '0;
    assign led[2] = tx_stretch != '0;
    assign led[3] = |key_sync;

endmodule

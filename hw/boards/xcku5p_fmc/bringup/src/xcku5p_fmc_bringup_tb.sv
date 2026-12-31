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
// Title         : XCKU5P-FMC Board Bring-up Testbench
//-----------------------------------------------------------------------------
// File          : xcku5p_fmc_bringup_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-31
// Last modified : 2026-12-31
//-----------------------------------------------------------------------------
// Description :
// The bench plays the board around the wrapper: the 200 MHz oscillator,
// the four keys, and a host on the serial port. The clock and the baud
// rate are the real ones -- the wrapper's SYSTEM_FREQ and BAUD_RATE are
// left at their defaults, so a wrong divider shows here as it would on
// the board. Only the two LED dividers are shortened, which keeps a
// heartbeat period and an activity flash within a byte time.
//
// The host is swept over three bit times, nominal and 2 % either side:
// a UART that only works against a transmitter derived from its own
// clock has proved nothing. At each one it sends single bytes, then
// bursts with no gap between frames: eight frames at the nominal and
// the slow rate, two at the fast one.
//
// Two only, and that is a limit of simple_uart_rx, not of the wrapper:
// it returns to idle at the end of its own stop bit, so against a
// faster host each frame of an unbroken stream is taken a little later
// than the one before, until a bit slips -- the third frame at 2 %,
// where the first version of this bench found it. The fast pair is
// nevertheless the one case where the wrapper's hold register is
// used: the second byte arrives before the first echo has left, where
// at the other two rates the transmitter is always free in time.
//
// Checked: every byte comes back, in order, and nothing else does; the
// transmit line idles high; its bit time is the nominal one, measured
// on the nine low bit times of an echoed 0x00; the heartbeat period is
// the divider's; the receive and transmit LEDs light on a byte, the
// receive one first, once per byte each, and go out after the
// stretch; LED4 follows each of KEY2..KEY4 and no other
// key; KEY1 stops the heartbeat, drops a byte sent meanwhile, and the
// echo works again once it is released.

`timescale 1 ns / 100 ps

module xcku5p_fmc_bringup_tb;

    localparam int      BEAT_W    = 12;  // heartbeat period, 4096 cycles
    // Activity flash, 8191 cycles or 41 us. Long enough to still be lit
    // one bit time after the slowest host's stop bit, the receiver
    // having strobed at the center of its own
    localparam int      STRETCH_W = 13;

    localparam realtime CLK_NS    = 5.0;                   // 200 MHz
    localparam realtime BIT_NS    = 1000000000.0 / 115200; // nominal bit time
    localparam realtime FAST_NS   = BIT_NS * 0.98;         // a host 2 % fast
    localparam realtime SLOW_NS   = BIT_NS * 1.02;         // a host 2 % slow
    localparam realtime BEAT_NS   = CLK_NS * (1 << BEAT_W);
    localparam realtime FLASH_NS  = CLK_NS * (1 << STRETCH_W);

    localparam int      MAX_BYTES = 256;

    integer errors = 0;

    //----------------------------------------------------------------
    // The board's oscillator, running from time 0. No reset is
    // driven: power-on comes from the wrapper's init values
    //----------------------------------------------------------------
    logic sys_clk_p;
    logic sys_clk_n;

    initial sys_clk_p = 0;

    always
        #(CLK_NS / 2) sys_clk_p = !sys_clk_p;

    assign sys_clk_n = !sys_clk_p;

    //----------------------------------------------------------------
    // Device under test
    //----------------------------------------------------------------
    logic [3:0] key_n;
    logic       host_tx;  // the host's transmit line, the board's uart_rx
    logic       host_rx;  // the host's receive line, the board's uart_tx
    logic [3:0] led;

    xcku5p_fmc_bringup
    #(
        .BEAT_W    (BEAT_W),
        .STRETCH_W (STRETCH_W)
    )
    xcku5p_fmc_bringup_inst
    (
        .sys_clk_p (sys_clk_p),
        .sys_clk_n (sys_clk_n),
        .key_n     (key_n),
        .uart_rx   (host_tx),
        .uart_tx   (host_rx),
        .led       (led)
    );

    //----------------------------------------------------------------
    // Host transmitter: one 8N1 frame at the bit time under test
    //----------------------------------------------------------------
    localparam int HOST_NOMINAL = 0;
    localparam int HOST_FAST    = 1;
    localparam int HOST_SLOW    = 2;

    integer     host_rate;              // which of the three bit times
    logic [7:0] sent [0:MAX_BYTES-1];   // bytes the echo owes, in order
    integer     sent_n = 0;

    // One bit time of the host. Three constant delays behind a case
    // rather than one variable delay, which Verilator cannot bound
    task automatic host_bit;
        begin
            case (host_rate)
                HOST_FAST: #(FAST_NS);
                HOST_SLOW: #(SLOW_NS);
                default:   #(BIT_NS);
            endcase
        end
    endtask

    task automatic host_send(input logic [7:0] value, input logic expected);
        integer i;
        begin
            if (expected) begin
                sent[sent_n] = value;
                sent_n       = sent_n + 1;
            end
            host_tx = 1'b0;
            host_bit;
            for (i = 0; i < 8; i = i + 1) begin
                host_tx = value[i];
                host_bit;
            end
            host_tx = 1'b1;
            host_bit;
        end
    endtask

    //----------------------------------------------------------------
    // Host receiver: samples every frame of the board's transmit line
    // at the nominal bit centers and compares it with the byte the
    // echo owes at that rank
    //----------------------------------------------------------------
    integer     mon_n = 0;
    logic [7:0] mon_value;
    integer     mon_i;

    initial begin
        forever begin
            @(negedge host_rx);
            #(BIT_NS / 2);
            if (host_rx !== 1'b0) begin
                errors = errors + 1;
                $error("echo %0d: start bit not low at its center", mon_n);
            end
            for (mon_i = 0; mon_i < 8; mon_i = mon_i + 1) begin
                #(BIT_NS);
                mon_value[mon_i] = host_rx;
            end
            #(BIT_NS);
            if (host_rx !== 1'b1) begin
                errors = errors + 1;
                $error("echo %0d: stop bit not high at its center", mon_n);
            end
            if (mon_n >= sent_n) begin
                errors = errors + 1;
                $error("echo %0d: 0x%02x came back and nothing was owed", mon_n, mon_value);
            end
            else if (mon_value !== sent[mon_n]) begin
                errors = errors + 1;
                $error("echo %0d: 0x%02x came back, 0x%02x expected",
                       mon_n, mon_value, sent[mon_n]);
            end
            mon_n = mon_n + 1;
        end
    end

    // The last low pulse of the transmit line, for the bit time check
    realtime fall_time;
    realtime low_ns;

    always @(negedge host_rx) fall_time = $realtime;
    always @(posedge host_rx) low_ns = $realtime - fall_time;

    // The heartbeat period, between its last two rising edges
    realtime beat_time = 0.0;
    realtime beat_ns   = 0.0;

    always @(posedge led[0]) begin
        beat_ns   = $realtime - beat_time;
        beat_time = $realtime;
    end

    // The two activity LEDs, told apart by their order: a byte is
    // received, then echoed, so the receive flash starts with the
    // transmit one still dark. Their rising edges are counted as well,
    // one per byte each
    integer rx_flashes = 0;
    integer tx_flashes = 0;

    always @(posedge led[1]) begin
        rx_flashes = rx_flashes + 1;
        #(CLK_NS);
        if (led[2] !== 1'b0) begin
            errors = errors + 1;
            $error("receive flash %0d: the transmit LED was already lit", rx_flashes);
        end
    end

    always @(posedge led[2]) tx_flashes = tx_flashes + 1;

    //----------------------------------------------------------------
    // Checks
    //----------------------------------------------------------------
    task automatic expect_echoes(input string what);
        begin
            if (mon_n !== sent_n) begin
                errors = errors + 1;
                $error("%s: %0d bytes came back, %0d sent", what, mon_n, sent_n);
            end
        end
    endtask

    task automatic expect_led(input integer index, input logic value, input string what);
        begin
            if (led[index] !== value) begin
                errors = errors + 1;
                $error("%s: led[%0d] is %b, %b expected", what, index, led[index], value);
            end
        end
    endtask

    // One byte, alone: echoed, and both activity LEDs flash for it
    task automatic single_byte(input logic [7:0] value);
        begin
            host_send(value, 1'b1);
            // The byte is strobed at the center of the stop bit as the
            // receiver times it, and the echo starts a few cycles
            // later: both LEDs are lit one bit time after the frame
            #(BIT_NS);
            expect_led(1, 1'b1, "byte received");
            expect_led(2, 1'b1, "byte sent");
            #(11 * BIT_NS);
            expect_echoes("single byte");
            #(FLASH_NS);
            expect_led(1, 1'b0, "receive flash over");
            expect_led(2, 1'b0, "transmit flash over");
        end
    endtask

    // Frames with no gap between them: a byte arrives while the
    // previous echo is still on the line
    task automatic burst(input integer count, input logic [7:0] seed);
        integer i;
        begin
            for (i = 0; i < count; i = i + 1) begin
                host_send(seed + 8'(i * 37), 1'b1);
            end
            #(13 * BIT_NS);
            expect_echoes("burst");
        end
    endtask

    task automatic uart_tests(input integer rate, input integer burst_len);
        begin
            host_rate = rate;
            $display("xcku5p_fmc_bringup_tb: host rate %0d, bursts of %0d", rate, burst_len);

            // The nine low bit times of an echoed 0x00, within 1 %
            single_byte(8'h00);
            if (low_ns < 9 * BIT_NS * 0.99 || low_ns > 9 * BIT_NS * 1.01) begin
                errors = errors + 1;
                $error("transmit bit time: 0x00 held the line low %0.1f ns, %0.1f expected",
                       low_ns, 9 * BIT_NS);
            end

            single_byte(8'hFF);
            single_byte(8'h55);
            single_byte(8'hA3);
            burst(burst_len, 8'h10);
            burst(burst_len, 8'hC1);
        end
    endtask

    integer k;

    initial begin
        key_n     = 4'b1111;
        host_tx   = 1'b1;
        host_rate = HOST_NOMINAL;

        // Out of power-on: the line idles high, the key LED is off,
        // and the heartbeat runs at the divider's period
        #(3 * BEAT_NS);
        if (host_rx !== 1'b1) begin
            errors = errors + 1;
            $error("transmit line not idle high after power-on");
        end
        expect_led(3, 1'b0, "no key held");
        if (beat_ns != BEAT_NS) begin
            errors = errors + 1;
            $error("heartbeat period %0.1f ns, %0.1f expected", beat_ns, BEAT_NS);
        end

        // The host, at the nominal rate and 2 % either side
        uart_tests(HOST_NOMINAL, 8);
        uart_tests(HOST_FAST,    2);
        uart_tests(HOST_SLOW,    8);

        // LED4 follows KEY2, KEY3 and KEY4, one at a time
        for (k = 1; k < 4; k = k + 1) begin
            key_n[k] = 1'b0;
            #(10 * CLK_NS);
            expect_led(3, 1'b1, "key held");
            key_n[k] = 1'b1;
            #(10 * CLK_NS);
            expect_led(3, 1'b0, "key released");
        end

        // KEY1 is the reset and nothing else: no key LED, heartbeat
        // held low, and a byte sent meanwhile is not echoed
        host_rate = HOST_NOMINAL;
        key_n[0]  = 1'b0;
        #(20 * CLK_NS);
        expect_led(3, 1'b0, "reset key held");
        beat_time = $realtime;
        beat_ns   = 0.0;
        host_send(8'h5A, 1'b0);
        #(12 * BIT_NS);
        expect_echoes("byte sent during reset");
        expect_led(0, 1'b0, "heartbeat during reset");
        if (beat_ns != 0.0) begin
            errors = errors + 1;
            $error("heartbeat ran during reset");
        end
        if (host_rx !== 1'b1) begin
            errors = errors + 1;
            $error("transmit line not idle high during reset");
        end

        // Released: the heartbeat and the echo come back
        key_n[0] = 1'b1;
        #(3 * BEAT_NS);
        if (beat_ns != BEAT_NS) begin
            errors = errors + 1;
            $error("heartbeat period %0.1f ns after reset, %0.1f expected", beat_ns, BEAT_NS);
        end
        single_byte(8'h3C);

        if (sent_n == 0 || mon_n !== sent_n) begin
            errors = errors + 1;
            $error("%0d bytes came back, %0d sent", mon_n, sent_n);
        end
        if (rx_flashes !== sent_n || tx_flashes !== sent_n) begin
            errors = errors + 1;
            $error("%0d receive and %0d transmit flashes for %0d bytes",
                   rx_flashes, tx_flashes, sent_n);
        end

        if (errors == 0)
          $display("xcku5p_fmc_bringup_tb: ALL TESTS PASSED");
        else
          $display("xcku5p_fmc_bringup_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // Watchdog: the whole sequence is about sixty byte times, well
    // under ten milliseconds
    initial begin
        #20000000;
        errors = errors + 1;
        $error("watchdog: %0d bytes came back, %0d sent", mon_n, sent_n);
        $display("xcku5p_fmc_bringup_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

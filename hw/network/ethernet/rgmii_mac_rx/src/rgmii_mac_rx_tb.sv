// SPDX-License-Identifier: CERN-OHL-P-2.0
// Copyright (c) 2025-2027 Christophe Clienti
//
// This source describes Open Hardware and is licensed under the CERN-OHL-P v2.
// You may redistribute and modify this file under the terms of the CERN-OHL-P v2
// (https://ohwr.org/cern_ohl_p_v2.txt).
//
// This source is distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY, INCLUDING
// OF MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A PARTICULAR PURPOSE.
// Please see the CERN-OHL-P v2 for applicable conditions.

//-----------------------------------------------------------------------------
// Title         : RGMII MAC Receiver Testbench
//-----------------------------------------------------------------------------
// File          : rgmii_mac_rx_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description :
// Testbench of rgmii_mac_rx. A driver plays the receive bus behind the
// DDR registers, one byte per clock, and records what each frame must
// give on the AXI stream; a monitor compares every beat taken, data,
// tlast and tuser, and counts the frames.
//
// Frames of every length from 1 to 80 bytes and a few long ones, behind
// every preamble length from none to fifteen bytes, with an idle gap
// from one clock upward during which rxd and rx_er carry noise, as an
// RGMII PHY's in-band status and false carrier do. Among them:
//  - rx_er on one byte: the frame comes whole, tuser on its last beat;
//  - a wrong byte before the SFD, or the 0xDD a 100 Mb/s PHY shows in
//    place of the SFD, or rx_er in the preamble: nothing comes out,
//    even though the payload that follows holds 0xD5 bytes;
//  - an SFD with nothing behind it: nothing comes out;
//  - tready dropped for one clock on a chosen beat: the beats before it
//    come out, then one last beat with tuser, and nothing more.

`timescale 1 ns / 100 ps

module rgmii_mac_rx_tb;

    localparam int NB_FRAMES = 900;
    localparam int MAX_BYTES = 1600;

    localparam int KIND_GOOD      = 0;
    localparam int KIND_RX_ER     = 1;
    localparam int KIND_BAD_PRE   = 2;
    localparam int KIND_FAST_ETH  = 3;
    localparam int KIND_PRE_ER    = 4;
    localparam int KIND_EMPTY     = 5;
    localparam int KIND_REFUSED   = 6;

    integer errors = 0;

    //----------------------------------------------------------------
    // Clock and reset generation
    //----------------------------------------------------------------
    logic clock;
    logic srst;

    initial begin
        clock    = 0;
        srst     = 1;
        #40 srst = 0;
    end

    always
        #4 clock = !clock;

    //----------------------------------------------------------------
    // DUT
    //----------------------------------------------------------------
    logic [7:0] rxd;
    logic       rx_dv;
    logic       rx_er;
    logic       axi_tvalid;
    logic       axi_tlast;
    logic [7:0] axi_tdata;
    logic       axi_tuser;
    logic       axi_tready;

    rgmii_mac_rx rgmii_mac_rx_inst (
        .clock      (clock),
        .srst       (srst),
        .rxd        (rxd),
        .rx_dv      (rx_dv),
        .rx_er      (rx_er),
        .axi_tvalid (axi_tvalid),
        .axi_tlast  (axi_tlast),
        .axi_tdata  (axi_tdata),
        .axi_tuser  (axi_tuser),
        .axi_tready (axi_tready)
    );

    //----------------------------------------------------------------
    // Model: what each frame must give on the stream
    //----------------------------------------------------------------
    logic [7:0] exp_data [0:NB_FRAMES*MAX_BYTES-1];
    integer     exp_len  [0:NB_FRAMES-1];
    logic       exp_user [0:NB_FRAMES-1];
    integer     exp_stop [0:NB_FRAMES-1]; // beat refused, -1 for none
    integer     nb_expected = 0;
    integer     nb_checked  = 0;
    integer     nb_silent   = 0;

    //----------------------------------------------------------------
    // Driver
    //----------------------------------------------------------------
    task automatic drive(input logic [7:0] data, input logic dv, input logic er);
        @(negedge clock);
        rxd   = data;
        rx_dv = dv;
        rx_er = er;
    endtask

    // One frame of len bytes behind nb_pre preamble bytes, then an idle
    // gap of gap clocks
    task automatic send_frame(input integer kind, input integer nb_pre,
                              input integer len, input integer gap);
        integer     spot;
        logic [7:0] frame [0:MAX_BYTES-1];
        logic       expected;

        expected = kind == KIND_GOOD || kind == KIND_RX_ER || kind == KIND_REFUSED;
        spot     = $urandom_range(0, len - 1);

        // The bytes are drawn first: the first beats leave the receiver
        // while the driver is still sending the frame
        for (int i = 0; i < len; i++) begin
            // Dropped frames carry SFD bytes in their payload: none
            // may restart the receiver
            frame[i] = (!expected && i % 3 == 0) ? 8'hD5 : 8'($urandom);
        end

        if (expected) begin
            for (int i = 0; i < len; i++) begin
                exp_data[nb_expected*MAX_BYTES + i] = frame[i];
            end
            exp_len[nb_expected]  = len;
            exp_user[nb_expected] = kind == KIND_RX_ER;
            exp_stop[nb_expected] = kind == KIND_REFUSED ? spot : -1;
            nb_expected = nb_expected + 1;
        end
        else begin
            nb_silent = nb_silent + 1;
        end

        // Preamble. The spoiled ones need at least one byte to spoil.
        for (int i = 0; i < nb_pre; i++) begin
            if (kind == KIND_BAD_PRE && i == nb_pre - 1) begin
                drive(8'h54, 1'b1, 1'b0);
            end
            else if (kind == KIND_PRE_ER && i == nb_pre - 1) begin
                drive(8'h55, 1'b1, 1'b1);
            end
            else begin
                drive(8'h55, 1'b1, 1'b0);
            end
        end
        drive(kind == KIND_FAST_ETH ? 8'hDD : 8'hD5, 1'b1, 1'b0);

        if (kind != KIND_EMPTY) begin
            for (int i = 0; i < len; i++) begin
                drive(frame[i], 1'b1, kind == KIND_RX_ER && i == spot);
            end
        end

        // Idle: in-band status on rxd, false carrier on rx_er
        for (int i = 0; i < gap; i++) begin
            drive(8'($urandom), 1'b0, 1'($urandom));
        end
    endtask

    //----------------------------------------------------------------
    // Monitor
    //----------------------------------------------------------------
    integer beat    = 0;     // beat index in the frame being checked
    logic   refused = 1'b0;  // tready was dropped once in this frame

    // tready falls for one clock on the beat chosen for the frame
    always @(negedge clock) begin
        if (nb_checked < nb_expected && axi_tvalid &&
            exp_stop[nb_checked] == beat && !refused) begin
            axi_tready = 1'b0;
            refused    = 1'b1;
        end
        else begin
            axi_tready = 1'b1;
        end
    end

    always @(posedge clock) begin
        if (!srst && axi_tuser && !axi_tlast) begin
            $display("ERROR: tuser without tlast at %0t", $time);
            errors = errors + 1;
        end

        if (!srst && axi_tvalid && axi_tready) begin
            if (nb_checked >= nb_expected) begin
                $display("ERROR: beat of no expected frame at %0t", $time);
                errors = errors + 1;
            end
            else if (refused) begin
                // The refused beat comes back as a last beat in error
                if (!axi_tlast || !axi_tuser) begin
                    $display("ERROR: frame %0d, refused beat %0d not ended in error at %0t",
                             nb_checked, beat, $time);
                    errors = errors + 1;
                end
                nb_checked = nb_checked + 1;
                beat       = 0;
                refused    = 1'b0;
            end
            else begin
                if (axi_tdata !== exp_data[nb_checked*MAX_BYTES + beat]) begin
                    $display("ERROR: frame %0d byte %0d, got %02x expected %02x at %0t",
                             nb_checked, beat, axi_tdata,
                             exp_data[nb_checked*MAX_BYTES + beat], $time);
                    errors = errors + 1;
                end
                if (axi_tlast !== (beat == exp_len[nb_checked] - 1)) begin
                    $display("ERROR: frame %0d byte %0d of %0d, tlast %b at %0t",
                             nb_checked, beat, exp_len[nb_checked], axi_tlast, $time);
                    errors = errors + 1;
                end
                if (axi_tlast && axi_tuser !== exp_user[nb_checked]) begin
                    $display("ERROR: frame %0d, tuser %b expected %b at %0t",
                             nb_checked, axi_tuser, exp_user[nb_checked], $time);
                    errors = errors + 1;
                end
                if (axi_tlast) begin
                    nb_checked = nb_checked + 1;
                    beat       = 0;
                end
                else begin
                    beat = beat + 1;
                end
            end
        end
    end

    //----------------------------------------------------------------
    // Stimulus
    //----------------------------------------------------------------
    integer sent = 0;

    initial begin
        rxd        = 8'h00;
        rx_dv      = 1'b0;
        rx_er      = 1'b0;
        axi_tready = 1'b1;
        @(negedge srst);
        repeat (4) @(negedge clock);

        // Every length behind every preamble length, closest gap first
        for (int len = 1; len <= 80; len++) begin
            send_frame(KIND_GOOD, len % 8, len, 1 + len % 4);
            sent = sent + 1;
        end
        send_frame(KIND_GOOD, 15, 64, 12);
        send_frame(KIND_GOOD, 7, 1518, 12);
        send_frame(KIND_RX_ER, 7, 1518, 1);
        sent = sent + 3;

        // Every kind, at random
        while (sent < NB_FRAMES) begin
            send_frame($urandom_range(0, 6), $urandom_range(1, 7),
                       $urandom_range(1, 100), $urandom_range(1, 14));
            sent = sent + 1;
        end

        repeat (20) @(negedge clock);

        if (nb_checked != nb_expected) begin
            $display("ERROR: %0d frames out of the %0d expected", nb_checked, nb_expected);
            errors = errors + 1;
        end
        if (nb_silent < NB_FRAMES / 4) begin
            $display("ERROR: only %0d silent frames, the random draw is off", nb_silent);
            errors = errors + 1;
        end

        if (errors == 0)
          $display("rgmii_mac_rx_tb: ALL TESTS PASSED");
        else
          $display("rgmii_mac_rx_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // Watchdog
    initial begin
        #20_000_000;
        $display("ERROR: timeout");
        $display("rgmii_mac_rx_tb: 1 ERROR(S)");
        $finish;
    end

endmodule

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
// Title         : RGMII MAC Transmitter Testbench
//-----------------------------------------------------------------------------
// File          : rgmii_mac_tx_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description :
// Testbench of rgmii_mac_tx. Every byte expected on the wire is recorded
// before a frame is driven, and a monitor compares txd, tx_en and tx_er
// clock by clock against that record, so the preamble, the SFD, the
// payload order, the frame lengths and the place of every error byte
// are all checked. The same monitor checks the inter-frame gap on every
// tx_en rise, never under 12 clocks and exactly 12 when the next frame
// was presented at once, and that tx_er never shows without tx_en. An rgmii_mac_rx
// instance loops the wire back to an AXI stream as an interoperability
// check: it must recover exactly the payload, tlast included, and flag
// the frames that were cut short.
//
// Frames of every length from 1 to 80 bytes and a long one, the next
// one presented at once, then at random:
//  - a whole frame;
//  - tvalid dropped mid-frame for a few clocks, then the rest;
//  - tuser on a beat in the middle, or on the last one;
//  - tuser on the first beat: nothing may reach the wire.

`timescale 1 ns / 100 ps

module rgmii_mac_tx_tb;

    localparam int NB_FRAMES  = 700;
    localparam int MAX_BYTES  = 1600;
    localparam int IFG_CLOCKS = 12;   // 96 bit times, 8 bits per clock
    localparam int GAP_SAT    = 20;   // where the gap counter stops

    localparam int KIND_GOOD       = 0;
    localparam int KIND_UNDERFLOW  = 1;
    localparam int KIND_ABORT      = 2;
    localparam int KIND_ABORT_LAST = 3;
    localparam int KIND_DEAD       = 4;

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
    logic       axi_tvalid;
    logic       axi_tlast;
    logic [7:0] axi_tdata;
    logic       axi_tuser;
    logic       axi_tready;

    logic [7:0] txd;
    logic       tx_en;
    logic       tx_er;

    rgmii_mac_tx rgmii_mac_tx_inst (
        .clock      (clock),
        .srst       (srst),
        .axi_tvalid (axi_tvalid),
        .axi_tlast  (axi_tlast),
        .axi_tdata  (axi_tdata),
        .axi_tuser  (axi_tuser),
        .axi_tready (axi_tready),
        .txd        (txd),
        .tx_en      (tx_en),
        .tx_er      (tx_er)
    );

    //----------------------------------------------------------------
    // Loopback receiver, always ready
    //----------------------------------------------------------------
    logic       rx_axi_tvalid;
    logic       rx_axi_tlast;
    logic [7:0] rx_axi_tdata;
    logic       rx_axi_tuser;

    rgmii_mac_rx rgmii_mac_rx_inst (
        .clock      (clock),
        .srst       (srst),
        .rxd        (txd),
        .rx_dv      (tx_en),
        .rx_er      (tx_er),
        .axi_tvalid (rx_axi_tvalid),
        .axi_tlast  (rx_axi_tlast),
        .axi_tdata  (rx_axi_tdata),
        .axi_tuser  (rx_axi_tuser),
        .axi_tready (1'b1)
    );

    //----------------------------------------------------------------
    // Model: the bytes expected on the wire, frame after frame, and
    // what the loopback receiver must make of each frame
    //----------------------------------------------------------------
    localparam int MAX_WIRE = NB_FRAMES * 128 + 8 * MAX_BYTES;

    logic [7:0] wire_data [0:MAX_WIRE-1];
    logic       wire_er   [0:MAX_WIRE-1];  // byte sent under tx_er, data free
    logic       wire_last [0:MAX_WIRE-1];  // last byte of its frame
    integer     wire_expected = 0;
    integer     wire_checked  = 0;

    logic [7:0] loop_data [0:NB_FRAMES*MAX_BYTES-1];
    integer     loop_good [0:NB_FRAMES-1]; // bytes that must match
    logic       loop_user [0:NB_FRAMES-1]; // cut short: one more byte, tuser
    integer     loop_expected = 0;
    integer     loop_checked  = 0;

    task automatic expect_wire(input logic [7:0] data, input logic er, input logic last);
        wire_data[wire_expected] = data;
        wire_er[wire_expected]   = er;
        wire_last[wire_expected] = last;
        wire_expected = wire_expected + 1;
    endtask

    //----------------------------------------------------------------
    // Driver
    //----------------------------------------------------------------
    // One beat, held until it is taken
    task automatic send_beat(input logic [7:0] data, input logic last, input logic user);
        @(negedge clock);
        axi_tvalid = 1'b1;
        axi_tdata  = data;
        axi_tlast  = last;
        axi_tuser  = user;
        @(posedge clock);
        while (!axi_tready) @(posedge clock);
    endtask

    // One frame of len bytes. spot is the beat where the frame is cut:
    // tvalid drops before it, or it carries tuser.
    task automatic send_frame(input integer kind, input integer len, input integer pause);
        logic [7:0] frame [0:MAX_BYTES-1];
        integer     spot;
        integer     cut;   // bytes sent whole before the error byte, -1 for none

        for (int i = 0; i < len; i++) frame[i] = 8'($urandom);

        case (kind)
            KIND_UNDERFLOW:  spot = len > 1 ? $urandom_range(1, len - 1) : -1;
            KIND_ABORT:      spot = len > 2 ? $urandom_range(1, len - 2) : -1;
            KIND_ABORT_LAST: spot = len - 1;
            KIND_DEAD:       spot = 0;
            default:         spot = -1;
        endcase
        cut = spot;

        // The wire, recorded before the first beat is driven. A frame
        // cut on its first beat is dead whatever its length: a one-byte
        // frame aborted on its last beat never shows either.
        if (spot != 0) begin
            for (int i = 0; i < 7; i++) expect_wire(8'h55, 1'b0, 1'b0);
            expect_wire(8'hD5, 1'b0, 1'b0);
            if (cut < 0) begin
                for (int i = 0; i < len; i++) expect_wire(frame[i], 1'b0, i == len - 1);
            end
            else begin
                for (int i = 0; i < cut; i++) expect_wire(frame[i], 1'b0, 1'b0);
                expect_wire(8'h00, 1'b1, 1'b1);
            end

            for (int i = 0; i < len; i++) loop_data[loop_expected*MAX_BYTES + i] = frame[i];
            loop_good[loop_expected] = cut < 0 ? len : cut;
            loop_user[loop_expected] = cut >= 0;
            loop_expected = loop_expected + 1;
        end

        for (int i = 0; i < len; i++) begin
            if (kind == KIND_UNDERFLOW && i == spot) begin
                @(negedge clock);
                axi_tvalid = 1'b0;
                repeat ($urandom_range(0, 3)) @(negedge clock);
            end
            send_beat(frame[i], i == len - 1, kind != KIND_UNDERFLOW && i == spot);
        end

        @(negedge clock);
        axi_tvalid = 1'b0;
        axi_tlast  = 1'b0;
        axi_tuser  = 1'b0;
        repeat (pause) @(negedge clock);
    endtask

    //----------------------------------------------------------------
    // Wire monitor
    //----------------------------------------------------------------
    integer gap        = GAP_SAT;     // clocks of tx_en low, saturating
    logic   at_once    = 1'b0;        // frames are presented back to back
    integer exact_gaps = 0;           // gaps checked against the exact value
    logic   in_frame   = 1'b0;        // between the first and last byte of a frame

    always @(posedge clock) begin
        if (!srst && tx_er && !tx_en) begin
            $display("ERROR: tx_er without tx_en at %0t", $time);
            errors = errors + 1;
        end

        if (!srst && tx_en) begin
            if (!in_frame && gap < IFG_CLOCKS) begin
                $display("ERROR: inter-frame gap of %0d clocks at %0t", gap, $time);
                errors = errors + 1;
            end
            // A frame that was waiting follows the minimum gap exactly
            if (!in_frame && at_once && wire_checked > 0) begin
                exact_gaps = exact_gaps + 1;
                if (gap != IFG_CLOCKS) begin
                    $display("ERROR: gap of %0d clocks before a waiting frame at %0t", gap, $time);
                    errors = errors + 1;
                end
            end
            gap = 0;

            if (wire_checked >= wire_expected) begin
                $display("ERROR: byte on the wire, none expected at %0t", $time);
                errors = errors + 1;
            end
            else begin
                if (tx_er !== wire_er[wire_checked] ||
                    (!tx_er && txd !== wire_data[wire_checked])) begin
                    $display("ERROR: wire byte %0d, got %02x er %b, expected %02x er %b at %0t",
                             wire_checked, txd, tx_er, wire_data[wire_checked],
                             wire_er[wire_checked], $time);
                    errors = errors + 1;
                end
                in_frame     = !wire_last[wire_checked];
                wire_checked = wire_checked + 1;
            end
        end
        else if (!srst) begin
            if (in_frame) begin
                $display("ERROR: tx_en fell inside a frame, wire byte %0d at %0t",
                         wire_checked, $time);
                errors   = errors + 1;
                in_frame = 1'b0;
            end
            if (gap < GAP_SAT) gap = gap + 1;
        end
    end

    //----------------------------------------------------------------
    // Loopback monitor
    //----------------------------------------------------------------
    integer loop_beat = 0;

    always @(posedge clock) begin
        if (!srst && rx_axi_tvalid) begin
            if (loop_checked >= loop_expected) begin
                $display("ERROR: loopback beat of no expected frame at %0t", $time);
                errors = errors + 1;
            end
            else begin
                if (loop_beat < loop_good[loop_checked] &&
                    rx_axi_tdata !== loop_data[loop_checked*MAX_BYTES + loop_beat]) begin
                    $display("ERROR: loopback frame %0d byte %0d, got %02x expected %02x at %0t",
                             loop_checked, loop_beat, rx_axi_tdata,
                             loop_data[loop_checked*MAX_BYTES + loop_beat], $time);
                    errors = errors + 1;
                end
                // A frame cut short comes back one error byte longer
                if (rx_axi_tlast !== (loop_beat == loop_good[loop_checked] - 1 +
                                      (loop_user[loop_checked] ? 1 : 0))) begin
                    $display("ERROR: loopback frame %0d byte %0d, tlast %b at %0t",
                             loop_checked, loop_beat, rx_axi_tlast, $time);
                    errors = errors + 1;
                end
                if (rx_axi_tlast && rx_axi_tuser !== loop_user[loop_checked]) begin
                    $display("ERROR: loopback frame %0d, tuser %b expected %b at %0t",
                             loop_checked, rx_axi_tuser, loop_user[loop_checked], $time);
                    errors = errors + 1;
                end
                if (rx_axi_tlast) begin
                    loop_checked = loop_checked + 1;
                    loop_beat    = 0;
                end
                else begin
                    loop_beat = loop_beat + 1;
                end
            end
        end
    end

    //----------------------------------------------------------------
    // Stimulus
    //----------------------------------------------------------------
    integer sent = 0;

    initial begin
        axi_tvalid = 1'b0;
        axi_tlast  = 1'b0;
        axi_tdata  = 8'h00;
        axi_tuser  = 1'b0;
        @(negedge srst);
        repeat (4) @(negedge clock);

        // Every length, the next frame presented at once
        at_once = 1'b1;
        for (int len = 1; len <= 80; len++) begin
            send_frame(KIND_GOOD, len, 0);
            sent = sent + 1;
        end
        send_frame(KIND_GOOD, 1518, 0);
        sent = sent + 1;
        send_frame(KIND_GOOD, 60, 0);
        sent = sent + 1;
        // The last of them is on the wire before the random ones start
        repeat (100) @(negedge clock);
        at_once = 1'b0;
        if (exact_gaps != 81) begin
            $display("ERROR: %0d gaps checked before a waiting frame, 81 expected", exact_gaps);
            errors = errors + 1;
        end

        // Every kind, at random
        while (sent < NB_FRAMES) begin
            send_frame($urandom_range(0, 4), $urandom_range(1, 100), $urandom_range(0, 20));
            sent = sent + 1;
        end

        repeat (40) @(negedge clock);

        if (wire_checked != wire_expected) begin
            $display("ERROR: %0d bytes on the wire out of the %0d expected",
                     wire_checked, wire_expected);
            errors = errors + 1;
        end
        if (loop_checked != loop_expected) begin
            $display("ERROR: %0d loopback frames out of the %0d expected",
                     loop_checked, loop_expected);
            errors = errors + 1;
        end

        if (errors == 0)
          $display("rgmii_mac_tx_tb: ALL TESTS PASSED");
        else
          $display("rgmii_mac_tx_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // Watchdog
    initial begin
        #20_000_000;
        $display("ERROR: timeout");
        $display("rgmii_mac_tx_tb: 1 ERROR(S)");
        $finish;
    end

endmodule

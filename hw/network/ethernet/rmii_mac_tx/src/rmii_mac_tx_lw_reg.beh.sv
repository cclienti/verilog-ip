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
// Title         : RMII MAC Transmitter (Fast Ethernet), behavioural form,
//                 registered axi_tready
//-----------------------------------------------------------------------------
// File          : rmii_mac_tx_lw_reg.beh.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-10-25
//-----------------------------------------------------------------------------
// Description: The same transmitter as the hand-written rmii_mac_tx, written
// as one imperative process that verilower lowers into the state machine.
// Each wait is a clock edge; the statements after a wait are what the
// machine commits on that edge, from the inputs sampled there. axi_tready
// is a register committed with <= on the edge entering each state: a
// decoded = output would race, in an event-driven simulation of this
// source, with any process sampling it on the same edge. The preamble and
// IFG timers are rolled loops, which share one induced countdown in place
// of the hand-written count.
//
// The line cannot pause: once the payload starts, the source must provide
// one beat per clock until axi_tlast. If axi_tvalid drops mid-frame, the
// frame is truncated on the wire (the receiver will drop it on FCS) and the
// remaining beats are consumed and discarded up to axi_tlast. Asserting
// axi_tuser on a beat aborts the frame the same way: that beat is not
// transmitted, and the rest of the frame is discarded. A frame whose very
// first beat carries axi_tuser is drained without even a preamble.

`timescale 1 ns / 100 ps

module rmii_mac_tx_lw_reg (
    input logic        clock,      // Clock signal, 50 MHz
    input logic        srst,       // Synchronous reset, active high

    input logic        axi_tvalid, // Indicates that the AXI stream data is valid
    input logic        axi_tlast,  // Indicates the last data in the frame
    input logic [1:0]  axi_tdata,  // Frame dibit, sent as TXD[1:0]
    input logic        axi_tuser,  // Aborts the frame when asserted with tvalid
    output logic       axi_tready, // Indicates that a dibit is consumed this cycle

    output logic [1:0] txd,        // TXD is the data sent to the PHY, 2 bits for RMII
    output logic       txen        // TXEN is high while a frame is being sent
);

    // 7 preamble bytes plus the SFD, 4 dibits per byte
    localparam int PREAMBLE_DIBITS = 32;
    // 96 bit times at 2 bits per clock
    localparam int IFG_CLOCKS = 48;

    // Consumes and discards beats up to the one carrying axi_tlast, the
    // line silent
    task drain;
        begin
            forever begin
                @(posedge clock);
                txd  <= 2'b00;
                txen <= 1'b0;
                if (axi_tvalid && axi_tlast) begin
                    axi_tready <= 1'b0;
                    break;
                end
            end
        end
    endtask

    (* veriparse_fsm, veriparse_reset = "srst" *)
    initial begin
        txd        <= 2'b00;
        txen       <= 1'b0;
        axi_tready <= 1'b0;
        forever begin
            begin : IDLE
                forever begin
                    @(posedge clock);
                    if (axi_tvalid) begin
                        axi_tready <= axi_tuser;
                        break;
                    end
                end
            end
            if (axi_tuser) begin : DEAD
                // Dead on arrival: no preamble on the wire
                drain();
            end
            else begin
                begin : PREAMBLE
                    // Every byte is 0x55 except the SFD 0xD5, sent low
                    // dibit first: 31 times "01", then one "11"
                    (* veriparse_no_unroll *)
                    repeat (PREAMBLE_DIBITS-1) begin
                        @(posedge clock);
                        txd  <= 2'b01;
                        txen <= 1'b1;
                    end
                    @(posedge clock);
                    txd        <= 2'b11;
                    axi_tready <= 1'b1;
                end
                begin : DATA
                    forever begin
                        @(posedge clock);
                        txd  <= axi_tdata;
                        txen <= axi_tvalid && !axi_tuser;
                        if (!axi_tvalid || axi_tlast || axi_tuser) begin
                            axi_tready <= !(axi_tvalid && axi_tlast);
                            break;
                        end
                    end
                end
                // Underflow or abort before the last beat
                if (!(axi_tvalid && axi_tlast)) begin : DRAIN
                    drain();
                end
            end
            begin : IFG
                @(posedge clock);
                txd  <= 2'b00;
                txen <= 1'b0;
                (* veriparse_no_unroll *)
                repeat (IFG_CLOCKS-1) begin
                    @(posedge clock);
                end
            end
        end
    end

endmodule

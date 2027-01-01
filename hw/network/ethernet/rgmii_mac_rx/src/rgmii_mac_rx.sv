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
// Title         : RGMII MAC Receiver (Gigabit Ethernet)
//-----------------------------------------------------------------------------
// File          : rgmii_mac_rx.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: A simple MAC receiver for Gigabit Ethernet behind an
// RGMII PHY, counterpart of rmii_mac_rx. It takes the receive bus after
// the input DDR registers -- one byte per clock, the nibble of the
// rising edge in the low bits -- and outputs each frame on a byte-wide
// AXI stream, from the destination MAC to the FCS. The preamble and the
// SFD are not part of the stream.
//
// The DDR registers are device primitives and stay with the board: what
// comes in here is rxd = {falling nibble, rising nibble}, rx_dv the
// RX_CTL level of the rising edge, and rx_er that level xor the one of
// the falling edge, as RGMII encodes them.
//
// Gigabit only. At 10 and 100 Mb/s an RGMII PHY repeats one nibble on
// both edges and a byte takes two clocks: such a frame never shows the
// 0xD5 of the SFD and is ignored whole.
//
// A frame starts on a rise of rx_dv and is taken only if it shows 0x55
// bytes, any number of them, none included, and then 0xD5; anything
// else before the SFD drops the frame. From there every byte goes out
// one clock late, which is what lets the last one carry axi_tlast: the
// end of a frame is known when rx_dv falls, one clock after its last
// byte. rx_er on any byte of the frame raises axi_tuser with axi_tlast.
//
// The wire cannot wait. axi_tready low on a valid beat ends the frame
// there: that beat is replaced by a last beat with axi_tuser, held
// until it is taken, and the rest of the frame is ignored.

`timescale 1 ns / 100 ps

module rgmii_mac_rx (
    input logic        clock,      // Receive clock, 125 MHz
    input logic        srst,       // Synchronous reset, active high

    input logic [7:0]  rxd,        // Received byte, rising-edge nibble in the low bits
    input logic        rx_dv,      // Data valid, RX_CTL on the rising edge
    input logic        rx_er,      // Receive error, RX_CTL rising xor falling

    output logic       axi_tvalid, // Indicates that the AXI stream data is valid
    output logic       axi_tlast,  // Indicates the last byte of the frame
    output logic [7:0] axi_tdata,  // Frame byte
    output logic       axi_tuser,  // Indicates an error in the frame, with axi_tlast
    input logic        axi_tready  // Indicates that the AXI stream takes the byte
);

    localparam logic [7:0] PREAMBLE_BYTE = 8'h55;
    localparam logic [7:0] SFD_BYTE      = 8'hD5;

    //-------------------------------------------
    // Input registers
    //-------------------------------------------
    logic [7:0] in_rxd;   // received byte
    logic       in_dv;    // its data valid
    logic       in_er;    // its receive error
    logic       in_dv_q;  // data valid of the byte before, for the rise

    always_ff @(posedge clock) begin
        if (srst) begin
            in_rxd  <= '0;
            in_dv   <= 1'b0;
            in_er   <= 1'b0;
            in_dv_q <= 1'b0;
        end
        else begin
            in_rxd  <= rxd;
            in_dv   <= rx_dv;
            in_er   <= rx_er;
            in_dv_q <= in_dv;
        end
    end

    //-------------------------------------------
    // State machine
    //-------------------------------------------
    enum logic [1:0] {
        IDLE, PREAMBLE, DATA, ERROR
    } state, next_state;

    always_ff @(posedge clock) begin
        if (srst) begin
            state <= IDLE;
        end else begin
            state <= next_state;
        end
    end

    always_comb begin
        case (state)
            default: begin // IDLE
                // Only a rise of rx_dv starts a frame: one dropped or
                // cut short is left alone until the wire goes idle
                if (in_dv && !in_dv_q && !in_er && in_rxd == SFD_BYTE) begin
                    next_state = DATA;
                end
                else if (in_dv && !in_dv_q && !in_er && in_rxd == PREAMBLE_BYTE) begin
                    next_state = PREAMBLE;
                end
                else begin
                    next_state = IDLE;
                end
            end

            PREAMBLE: begin
                if (in_dv && !in_er && in_rxd == SFD_BYTE) begin
                    next_state = DATA;
                end
                else if (in_dv && !in_er && in_rxd == PREAMBLE_BYTE) begin
                    next_state = PREAMBLE;
                end
                else begin
                    next_state = IDLE; // Not a preamble, frame dropped
                end
            end

            DATA: begin
                if (axi_tvalid && !axi_tready) begin
                    next_state = ERROR; // Byte refused, frame cut short
                end
                else if (!in_dv) begin
                    next_state = IDLE; // End of frame
                end
                else begin
                    next_state = DATA;
                end
            end

            ERROR: begin
                if (axi_tready) begin
                    next_state = IDLE;
                end
                else begin
                    next_state = ERROR;
                end
            end
        endcase
    end

    //-------------------------------------------
    // One byte held back, so that the last one
    // is known when it leaves
    //-------------------------------------------
    logic [7:0] hold;        // byte waiting for the next one
    logic       hold_valid;  // a byte is waiting
    logic       frame_er;    // rx_er seen on a byte of this frame

    always_ff @(posedge clock) begin
        if (srst || state != DATA) begin
            hold_valid <= 1'b0;
            frame_er   <= 1'b0;
        end
        else if (in_dv) begin
            hold_valid <= 1'b1;
            frame_er   <= frame_er || in_er;
        end
    end

    always_ff @(posedge clock) begin
        if (state == DATA && in_dv) begin
            hold <= in_rxd;
        end
    end

    //-------------------------------------------
    // Outputs
    //-------------------------------------------
    assign axi_tdata = hold;

    always_comb begin
        case (state)
            DATA: begin
                // The held byte leaves when the next one arrives, or as
                // the last one when the wire goes idle
                axi_tvalid = hold_valid;
                axi_tlast  = !in_dv;
                axi_tuser  = !in_dv && frame_er;
            end

            ERROR: begin
                axi_tvalid = 1'b1;
                axi_tlast  = 1'b1;
                axi_tuser  = 1'b1;
            end

            default: begin // IDLE, PREAMBLE
                axi_tvalid = 1'b0;
                axi_tlast  = 1'b0;
                axi_tuser  = 1'b0;
            end
        endcase
    end

endmodule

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
// Title         : RGMII MAC Transmitter (Gigabit Ethernet)
//-----------------------------------------------------------------------------
// File          : rgmii_mac_tx.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: A simple MAC transmitter for Gigabit Ethernet in front
// of an RGMII PHY, counterpart of rgmii_mac_rx and of rmii_mac_tx. It
// reads an Ethernet frame from a byte-wide AXI stream and drives the
// transmit bus as the output DDR registers take it: one byte per clock,
// the nibble of the rising edge in the low bits. The preamble and the
// SFD are generated here, so the AXI stream carries only the frame
// itself (the FCS included, nothing here computes it). The inter-frame
// gap of 96 bit times is enforced by holding axi_tready low, and is
// exactly that when the next frame is already waiting: a MAC that
// echoes a saturated link on the clock it receives on must not send
// one byte time slower than it is sent to.
//
// The DDR registers are device primitives and stay with the board:
// they send txd[3:0] on the rising edge and txd[7:4] on the falling
// one, tx_en on the rising edge of TX_CTL and tx_en xor tx_er on the
// falling one, as RGMII encodes them.
//
// Gigabit only: one byte per clock is the 1000 Mb/s framing.
//
// The line cannot pause: once the payload starts, the source must
// provide one beat per clock until axi_tlast. If axi_tvalid drops
// mid-frame, or if a beat carries axi_tuser, the frame ends there with
// one byte sent under tx_er -- which makes the PHY send an error
// symbol, so that the far end drops the frame whatever its FCS -- and
// the remaining beats are consumed and discarded up to axi_tlast. A
// frame whose very first beat carries axi_tuser is drained without
// even a preamble, so a dead frame forwarded by an upstream FCS
// generator never puts a bare preamble/SFD burst on the wire.

`timescale 1 ns / 100 ps

module rgmii_mac_tx (
    input logic        clock,      // Transmit clock, 125 MHz
    input logic        srst,       // Synchronous reset, active high

    input logic        axi_tvalid, // Indicates that the AXI stream data is valid
    input logic        axi_tlast,  // Indicates the last byte of the frame
    input logic [7:0]  axi_tdata,  // Frame byte
    input logic        axi_tuser,  // Aborts the frame when asserted with tvalid
    output logic       axi_tready, // Indicates that a byte is consumed this cycle

    output logic [7:0] txd,        // Byte to send, rising-edge nibble in the low bits
    output logic       tx_en,      // Transmit enable, TX_CTL on the rising edge
    output logic       tx_er       // Transmit error, TX_CTL rising xor falling
);

    //-------------------------------------------
    // Constants
    //-------------------------------------------
    // 7 preamble bytes plus the SFD
    localparam int PREAMBLE_BYTES = 8;
    // 96 bit times at 8 bits per clock
    localparam int IFG_CLOCKS = 12;

    //-------------------------------------------
    // State machine
    //-------------------------------------------
    enum logic [2:0] {
        IDLE, PREAMBLE, DATA, DRAIN, IFG
    } state, next_state, start_state;

    logic [3:0] count;

    always_ff @(posedge clock) begin
        if (srst) begin
            state <= IDLE;
        end else begin
            state <= next_state;
        end
    end

    // The counter paces PREAMBLE and IFG; it restarts on every state change
    always_ff @(posedge clock) begin
        if (srst || (state != next_state)) begin
            count <= '0;
        end else begin
            count <= count + 4'd1;
        end
    end

    // Where a frame may start from: IDLE, and the last clock of IFG

    always_comb begin
        if (axi_tvalid) begin
            if (axi_tuser) begin
                start_state = DRAIN; // Frame dead on arrival, no preamble
            end
            else begin
                start_state = PREAMBLE;
            end
        end
        else begin
            start_state = IDLE;
        end
    end

    always_comb begin
        case (state)
            default: begin
                next_state = start_state;
            end

            PREAMBLE: begin
                if (count == 4'(PREAMBLE_BYTES-1)) begin
                    next_state = DATA; // SFD sent, start the payload
                end
                else begin
                    next_state = PREAMBLE;
                end
            end

            DATA: begin
                if (!axi_tvalid) begin
                    next_state = DRAIN; // Underflow, the frame is cut short
                end
                else if (axi_tlast) begin
                    next_state = IFG; // End of frame, aborted or not
                end
                else if (axi_tuser) begin
                    next_state = DRAIN; // Aborted by the source
                end
                else begin
                    next_state = DATA; // Continue sending data
                end
            end

            DRAIN: begin
                if (axi_tvalid && axi_tlast) begin
                    next_state = IFG; // Rest of the dead frame discarded
                end
                else begin
                    next_state = DRAIN;
                end
            end

            IFG: begin
                if (count == 4'(IFG_CLOCKS-1)) begin
                    // Gap elapsed: a frame that waits starts at once,
                    // a clock in IDLE would make the gap 13
                    next_state = start_state;
                end
                else begin
                    next_state = IFG;
                end
            end
        endcase
    end

    //-------------------------------------------
    // Outputs
    //-------------------------------------------
    logic [7:0] txd_next;
    logic       tx_en_next;
    logic       tx_er_next;

    always_comb begin
        case (state)
            PREAMBLE: begin
                // Seven times 0x55, then the SFD
                txd_next   = (count == 4'(PREAMBLE_BYTES-1)) ? 8'hD5 : 8'h55;
                tx_en_next = 1'b1;
                tx_er_next = 1'b0;
                axi_tready = 1'b0;
            end

            DATA: begin
                // A missing or aborted beat still takes its byte time on
                // the wire, under tx_er
                txd_next   = axi_tdata;
                tx_en_next = 1'b1;
                tx_er_next = !axi_tvalid || axi_tuser;
                axi_tready = 1'b1;
            end

            DRAIN: begin
                txd_next   = 8'h00;
                tx_en_next = 1'b0;
                tx_er_next = 1'b0;
                axi_tready = 1'b1;
            end

            default: begin // IDLE, IFG
                txd_next   = 8'h00;
                tx_en_next = 1'b0;
                tx_er_next = 1'b0;
                axi_tready = 1'b0;
            end
        endcase
    end

    // Registered PHY outputs
    always_ff @(posedge clock) begin
        if (srst) begin
            txd   <= 8'h00;
            tx_en <= 1'b0;
            tx_er <= 1'b0;
        end else begin
            txd   <= txd_next;
            tx_en <= tx_en_next;
            tx_er <= tx_er_next;
        end
    end

endmodule

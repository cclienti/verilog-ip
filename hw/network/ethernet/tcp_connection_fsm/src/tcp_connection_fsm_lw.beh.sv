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
// Title         : TCP connection state machine, behavioural form
//-----------------------------------------------------------------------------
// File          : tcp_connection_fsm_lw.beh.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-19
//-----------------------------------------------------------------------------
// Description: The same machine as the hand-written tcp_connection_fsm,
// written as one process that verilower lowers. A connection is a
// sequence -- clean up, listen, answer the SYN, carry data, close -- and
// a reset or a give-up from any connected phase starts it over. Each
// phase waits for the event that ends it; the outputs of a phase are
// decoded from the state.

`timescale 1 ns / 100 ps

module tcp_connection_fsm_lw (
    input logic  clock,
    input logic  sreset,

    // Levels the socket computes
    input logic  listen,       // leave CLOSED for LISTEN once the clean-up is done
    input logic  clear_done,   // the clean-up asked for by clear is finished
    input logic  close_ready,  // our FIN may go: token in, ring empty, all acknowledged

    // One-cycle events, from the receive walker or the timer side
    input logic  syn_rx,       // acceptable SYN for the listening port
    input logic  ctl_acked,    // the outstanding control segment is acknowledged
    input logic  fin_rx,       // in-order FIN from the connected peer
    input logic  rst_rx,       // acceptable RST from the connected peer
    input logic  give_up,      // the socket gives the connection up

    // Moore levels, decoded from the state
    output logic clear,            // CLOSED: send the reset owed, drop, flush, clear
    output logic listening,        // LISTEN: a SYN may be accepted
    output logic syn_ack_pending,  // SYN_RCVD: a SYN-ACK is owed
    output logic connected,        // ESTABLISHED to LAST_ACK: the record is valid
    output logic rx_open,          // ESTABLISHED: in-order data is stored
    output logic tx_open,          // ESTABLISHED, CLOSE_WAIT: application bytes are sent
    output logic fin_pending       // LAST_ACK: a FIN is owed
);

    // The outputs of a phase, decoded
    task automatic outputs(input logic clr, input logic lst, input logic syn_ack,
                           input logic conn, input logic rx, input logic tx, input logic fin);
        clear           = clr;
        listening       = lst;
        syn_ack_pending = syn_ack;
        connected       = conn;
        rx_open         = rx;
        tx_open         = tx;
        fin_pending     = fin;
    endtask

    // The connection is aborted: an acceptable RST, or the socket gives up
    logic aborted;
    assign aborted = rst_rx || give_up;

    (* veriparse_fsm, veriparse_reset = "sreset" *)
    initial forever begin
        // Closed: the clean-up runs until it is done and a listen is asked
        do begin
            outputs(1'b1, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0);
            @(posedge clock);
        end while (!(listen && clear_done));

        // Listen for a SYN
        do begin
            outputs(1'b0, 1'b1, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0);
            @(posedge clock);
        end while (!syn_rx);

        // Answer it, until the SYN-ACK is acknowledged
        do begin
            outputs(1'b0, 1'b0, 1'b1, 1'b0, 1'b0, 1'b0, 1'b0);
            @(posedge clock);
        end while (!(aborted || ctl_acked));
        if (aborted)
            continue;

        // Connected, until the peer's FIN
        do begin
            outputs(1'b0, 1'b0, 1'b0, 1'b1, 1'b1, 1'b1, 1'b0);
            @(posedge clock);
        end while (!(aborted || fin_rx));
        if (aborted)
            continue;

        // The peer has closed: send until our FIN may go
        do begin
            outputs(1'b0, 1'b0, 1'b0, 1'b1, 1'b0, 1'b1, 1'b0);
            @(posedge clock);
        end while (!(aborted || close_ready));
        if (aborted)
            continue;

        // Our FIN, until acknowledged; an abort ends the same way
        do begin
            outputs(1'b0, 1'b0, 1'b0, 1'b1, 1'b0, 1'b0, 1'b1);
            @(posedge clock);
        end while (!(aborted || ctl_acked));
    end

endmodule

// SPDX-License-Identifier: CERN-OHL-P-2.0
// Copyright (c) 2013-2026 Christophe Clienti
//
// This source describes Open Hardware and is licensed under the CERN-OHL-P v2.
// You may redistribute and modify this file under the terms of the CERN-OHL-P v2
// (https://ohwr.org/cern_ohl_p_v2.txt).
//
// This source is distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY, INCLUDING
// OF MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A PARTICULAR PURPOSE.
// Please see the CERN-OHL-P v2 for applicable conditions.

//-----------------------------------------------------------------------------
// Title         : UART Register Interface, behavioural form
//-----------------------------------------------------------------------------
// File          : uart_reg_if_lw.beh.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-19
//-----------------------------------------------------------------------------
// Description: The same interface as the hand-written uart_reg_if, its
// datapath unchanged -- index register, byte counter, register array, the
// two-stage response mux -- and its control written as one process that
// verilower lowers: wait for "S", latch the index, wait for "R" or "W",
// then send or write the bytes of the register. The five datapath flags
// are decoded from the state of the process.
//
// The last byte is the one at NUM_BYTES_PER_REG - 1, where the hand-written
// control compares with 3.

`timescale 1 ns / 100 ps

module uart_reg_if_lw
  #(parameter NUM_BYTES_PER_REG = 4,
    parameter NUM_REGISTERS     = 8)

  (input wire clock,
   input wire srst,

   // UART received interface
   input wire [7:0] uart_rx_value,
   input wire       uart_rx_value_ready,

   // UART send interface
   output reg [7:0] uart_tx_value,
   output reg       uart_tx_value_write,
   input wire       uart_tx_value_done,

   // Registers are not in/out, the component instantiating
   // uart_reg_if must connect value_in[j] to value_out[j] in order to
   // read back written values.
   input wire  [NUM_REGISTERS-1:0] [NUM_BYTES_PER_REG-1:0] [7:0] value_in,
   output wire [NUM_REGISTERS-1:0] [NUM_BYTES_PER_REG-1:0] [7:0] value_out);


   //-----------------------------------------------------------------------------
   // Constants
   //-----------------------------------------------------------------------------

   localparam LOG2_NUM_BYTES_PER_REG = $clog2(NUM_BYTES_PER_REG);
   localparam LOG2_NUM_REGISTERS     = $clog2(NUM_REGISTERS);

   localparam PROTO_SET_REG = "S";
   localparam PROTO_READ    = "R";
   localparam PROTO_WRITE   = "W";


   //-----------------------------------------------------------------------------
   // Checks
   //-----------------------------------------------------------------------------

   initial begin
      if (2**LOG2_NUM_BYTES_PER_REG != NUM_BYTES_PER_REG) begin
         $display("Error: %m: NUM_BYTES_PER_REG is not a power of two");
      end
   end


   //-----------------------------------------------------------------------------
   // Generic Variables
   //-----------------------------------------------------------------------------

   genvar reg_idx;
   genvar byte_idx;


   //-----------------------------------------------------------------------------
   // Register index
   //-----------------------------------------------------------------------------

   reg [LOG2_NUM_REGISTERS-1:0] reg_array_idx;
   reg                          reg_array_idx_enable;

   always @(posedge clock) begin
      if (srst == 1'b1) begin
         reg_array_idx <= 0;
      end
      else begin
         if (reg_array_idx_enable == 1'b1) begin
            reg_array_idx <= uart_rx_value[LOG2_NUM_REGISTERS-1:0];
         end
      end
   end


   //-----------------------------------------------------------------------------
   // Byte counter
   //-----------------------------------------------------------------------------

   reg [LOG2_NUM_BYTES_PER_REG-1:0] byte_counter;
   reg byte_counter_incr;
   reg byte_counter_reset;
   reg byte_counter_roll;

   always @(posedge clock) begin
      if (byte_counter_reset == 1'b1) begin
         byte_counter <= 0;
      end
      else if (byte_counter_incr == 1'b1) begin
         byte_counter <= byte_counter + 1'b1;
      end
   end

   always @(*) begin
      byte_counter_roll = byte_counter_incr && (byte_counter == NUM_BYTES_PER_REG - 1);
   end


   //-----------------------------------------------------------------------------
   // Byte selection Demuxer
   //-----------------------------------------------------------------------------

   reg [NUM_REGISTERS-1:0] [NUM_BYTES_PER_REG-1:0] reg_array_sel;
   reg [NUM_BYTES_PER_REG-1:0]                     reg_array_byte_sel;

   // Decode byte_counter to generate byte select
   always @(*) begin
      reg_array_byte_sel = (1 << byte_counter);
   end

   // Generate all register write enables.
   generate
      for (reg_idx = 0; reg_idx < NUM_REGISTERS; reg_idx = reg_idx + 1) begin: GEN_REG_SEL

         always @(*) begin
            if (reg_array_idx == reg_idx) begin
               reg_array_sel[reg_idx] = reg_array_byte_sel;
            end
            else begin
               reg_array_sel[reg_idx] = 0;
            end
         end

      end
   endgenerate


   //-----------------------------------------------------------------------------
   // Registers (connected to value_out)
   //-----------------------------------------------------------------------------

   reg [NUM_REGISTERS-1:0] [NUM_BYTES_PER_REG-1:0] [7:0] reg_array;
   reg                                                   reg_array_write;

   // Generate register array. reg_array_write controls globally if
   // the registers are written and reg_array_sel gathers each
   // register write enable (for each byte of each register).
   generate
      for (reg_idx = 0; reg_idx < NUM_REGISTERS; reg_idx = reg_idx + 1) begin: GEN_REGS
         for (byte_idx = 0; byte_idx < NUM_BYTES_PER_REG; byte_idx = byte_idx + 1) begin: GEN_BYTES

            always @(posedge clock) begin
               if (srst == 1'b1) begin
                  reg_array[reg_idx][byte_idx] <= 0;
               end
               else if (reg_array_write == 1'b1 && reg_array_sel[reg_idx][byte_idx] == 1'b1) begin
                  reg_array[reg_idx][byte_idx] <= uart_rx_value;
               end
            end

         end
      end
   endgenerate

   assign value_out = reg_array;


   //-----------------------------------------------------------------------------
   // Multiplex value_in to uart_tx_value (two pipelined stages)
   //-----------------------------------------------------------------------------

   reg [LOG2_NUM_BYTES_PER_REG-1:0]  byte_counter_reg;
   reg [NUM_BYTES_PER_REG-1:0] [7:0] reg_word;
   reg                               uart_tx_value_write_comb;

   // First mux stage
   always @(posedge clock) begin
      // We memorize the input value only when the byte counter is
      // reset to prevent data change when sending the response. The
      // register index is loaded on the same edge, so the word is
      // selected by the index being loaded, not by reg_array_idx.
      if (byte_counter_reset == 1'b1) begin
         reg_word <= value_in[uart_rx_value[LOG2_NUM_REGISTERS-1:0]];
      end
   end

   // Second mux stage
   always @(posedge clock) begin
      byte_counter_reg <= byte_counter;
      uart_tx_value <= reg_word[byte_counter_reg];
   end

   always @(posedge clock) begin
      // The value is prepared two cycles before, how ever a register
      // is added to break the combinational logic delay.
      uart_tx_value_write <= uart_tx_value_write_comb;
   end


   //-----------------------------------------------------------------------------
   // Control
   //-----------------------------------------------------------------------------

   // The datapath flags of a state, decoded
   task automatic flags(input logic idx_enable, input logic write, input logic tx_write,
                        input logic incr, input logic reset);
      reg_array_idx_enable     = idx_enable;
      reg_array_write          = write;
      uart_tx_value_write_comb = tx_write;
      byte_counter_incr        = incr;
      byte_counter_reset       = reset;
   endtask

   // A cycle with every flag low, until a byte is received
   task automatic wait_byte();
      do begin
         flags(1'b0, 1'b0, 1'b0, 1'b0, 1'b0);
         @(posedge clock);
      end while (!uart_rx_value_ready);
   endtask

   (* veriparse_fsm, veriparse_reset = "srst" *)
   initial forever begin
      // A command starts with a register selection
      do begin
         flags(1'b0, 1'b0, 1'b0, 1'b0, 1'b0);
         @(posedge clock);
      end while (!(uart_rx_value_ready && uart_rx_value == PROTO_SET_REG));

      // The register index, latched the cycle after; the byte count restarts
      wait_byte();
      flags(1'b1, 1'b0, 1'b0, 1'b0, 1'b1);
      @(posedge clock);

      // The action
      wait_byte();
      if (uart_rx_value == PROTO_READ) begin
         // Send the bytes of the register, the next when the UART is done
         forever begin
            flags(1'b0, 1'b0, 1'b1, 1'b1, 1'b0);
            @(posedge clock);
            if (byte_counter == NUM_BYTES_PER_REG - 1)
               break;
            do begin
               flags(1'b0, 1'b0, 1'b0, 1'b0, 1'b0);
               @(posedge clock);
            end while (!uart_tx_value_done);
         end
      end
      else if (uart_rx_value == PROTO_WRITE) begin
         // Write each received byte, the cycle after it is received
         forever begin
            wait_byte();
            flags(1'b0, 1'b1, 1'b0, 1'b1, 1'b0);
            @(posedge clock);
            if (byte_counter == NUM_BYTES_PER_REG - 1)
               break;
         end
      end
   end

endmodule

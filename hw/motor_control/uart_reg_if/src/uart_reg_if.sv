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



`timescale 1 ns / 100 ps

module uart_reg_if
  #(parameter int NUM_BYTES_PER_REG = 4,
    parameter int NUM_REGISTERS     = 8)

  (input  logic clock,
   input  logic srst,

   // UART received interface
   input  logic [7:0] uart_rx_value,
   input  logic       uart_rx_value_ready,

   // UART send interface
   output logic [7:0] uart_tx_value,
   output logic       uart_tx_value_write,
   input  logic       uart_tx_value_done,

   // Registers are not in/out, the component instantiating
   // uart_reg_if must connect value_in[j] to value_out[j] in order to
   // read back written values.
   input  logic [NUM_REGISTERS-1:0] [NUM_BYTES_PER_REG-1:0] [7:0] value_in,
   output logic [NUM_REGISTERS-1:0] [NUM_BYTES_PER_REG-1:0] [7:0] value_out);


   //-----------------------------------------------------------------------------
   // Constants
   //-----------------------------------------------------------------------------

   localparam int LOG2_NUM_BYTES_PER_REG = $clog2(NUM_BYTES_PER_REG);
   localparam int LOG2_NUM_REGISTERS     = $clog2(NUM_REGISTERS);

   localparam logic [7:0] PROTO_SET_REG = "S";
   localparam logic [7:0] PROTO_READ    = "R";
   localparam logic [7:0] PROTO_WRITE   = "W";


   //-----------------------------------------------------------------------------
   // Checks
   //-----------------------------------------------------------------------------

   initial begin
      if (2**LOG2_NUM_BYTES_PER_REG != NUM_BYTES_PER_REG) begin
         $error("%m: NUM_BYTES_PER_REG is not a power of two");
      end
   end


   //-----------------------------------------------------------------------------
   // Register index
   //-----------------------------------------------------------------------------

   logic [LOG2_NUM_REGISTERS-1:0] reg_array_idx;
   logic                          reg_array_idx_enable;

   always_ff @(posedge clock) begin
      if (srst) begin
         reg_array_idx <= '0;
      end
      else if (reg_array_idx_enable) begin
         reg_array_idx <= uart_rx_value[LOG2_NUM_REGISTERS-1:0];
      end
   end


   //-----------------------------------------------------------------------------
   // Byte counter
   //-----------------------------------------------------------------------------

   logic [LOG2_NUM_BYTES_PER_REG-1:0] byte_counter;
   logic                              byte_counter_incr;
   logic                              byte_counter_reset;
   logic                              byte_counter_roll;

   always_ff @(posedge clock) begin
      if (byte_counter_reset) begin
         byte_counter <= '0;
      end
      else if (byte_counter_incr) begin
         byte_counter <= byte_counter + 1'b1;
      end
   end

   // The last byte of a register is being transferred
   always_comb begin
      byte_counter_roll = byte_counter_incr && (byte_counter == NUM_BYTES_PER_REG - 1);
   end


   //-----------------------------------------------------------------------------
   // Byte selection Demuxer
   //-----------------------------------------------------------------------------

   logic [NUM_REGISTERS-1:0] [NUM_BYTES_PER_REG-1:0] reg_array_sel;
   logic [NUM_BYTES_PER_REG-1:0]                     reg_array_byte_sel;

   // Decode byte_counter to generate byte select
   always_comb begin
      reg_array_byte_sel = NUM_BYTES_PER_REG'(1) << byte_counter;
   end

   // Generate all register write enables.
   always_comb begin
      for (int reg_idx = 0; reg_idx < NUM_REGISTERS; reg_idx++) begin
         if (reg_array_idx == reg_idx) begin
            reg_array_sel[reg_idx] = reg_array_byte_sel;
         end
         else begin
            reg_array_sel[reg_idx] = '0;
         end
      end
   end


   //-----------------------------------------------------------------------------
   // Registers (connected to value_out)
   //-----------------------------------------------------------------------------

   logic [NUM_REGISTERS-1:0] [NUM_BYTES_PER_REG-1:0] [7:0] reg_array;
   logic                                                   reg_array_write;

   // reg_array_write controls globally if the registers are written and
   // reg_array_sel gathers each register write enable (for each byte of
   // each register).
   for (genvar reg_idx = 0; reg_idx < NUM_REGISTERS; reg_idx++) begin: GEN_REGS
      for (genvar byte_idx = 0; byte_idx < NUM_BYTES_PER_REG; byte_idx++) begin: GEN_BYTES

         always_ff @(posedge clock) begin
            if (srst) begin
               reg_array[reg_idx][byte_idx] <= '0;
            end
            else if (reg_array_write && reg_array_sel[reg_idx][byte_idx]) begin
               reg_array[reg_idx][byte_idx] <= uart_rx_value;
            end
         end

      end
   end

   assign value_out = reg_array;


   //-----------------------------------------------------------------------------
   // Multiplex value_in to uart_tx_value (two pipelined stages)
   //-----------------------------------------------------------------------------

   logic [LOG2_NUM_BYTES_PER_REG-1:0]  byte_counter_reg;
   logic [NUM_BYTES_PER_REG-1:0] [7:0] reg_word;
   logic                               uart_tx_value_write_comb;

   // First mux stage
   always_ff @(posedge clock) begin
      // We memorize the input value only when the byte counter is
      // reset to prevent data change when sending the response. The
      // register index is loaded on the same edge, so the word is
      // selected by the index being loaded, not by reg_array_idx.
      if (byte_counter_reset) begin
         reg_word <= value_in[uart_rx_value[LOG2_NUM_REGISTERS-1:0]];
      end
   end

   // Second mux stage
   always_ff @(posedge clock) begin
      byte_counter_reg <= byte_counter;
      uart_tx_value    <= reg_word[byte_counter_reg];
   end

   always_ff @(posedge clock) begin
      // The value is prepared two cycles before, how ever a register
      // is added to break the combinational logic delay.
      uart_tx_value_write <= uart_tx_value_write_comb;
   end


   //-----------------------------------------------------------------------------
   // Control
   //-----------------------------------------------------------------------------

   typedef enum logic [2:0] {
      STATE_IDLE        = 3'd0,
      STATE_INDEX_WAIT  = 3'd1,
      STATE_INDEX_SET   = 3'd2,
      STATE_ACTION_WAIT = 3'd3,
      STATE_RESP_WRITE  = 3'd4,
      STATE_RESP_WAIT   = 3'd5,
      STATE_RECV_WAIT   = 3'd6,
      STATE_RECV_WRITE  = 3'd7
   } state_t;

   state_t state_new;
   state_t state_reg;

   // State register
   always_ff @(posedge clock) begin
      if (srst) begin
         state_reg <= STATE_IDLE;
      end
      else begin
         state_reg <= state_new;
      end
   end

   // Transitions
   always_comb begin
      state_new = state_reg;

      case (state_reg)
         STATE_IDLE: begin
            if (uart_rx_value_ready && uart_rx_value == PROTO_SET_REG) begin
               state_new = STATE_INDEX_WAIT;
            end
         end

         STATE_INDEX_WAIT: begin
            if (uart_rx_value_ready) begin
               state_new = STATE_INDEX_SET;
            end
         end

         STATE_INDEX_SET: begin
            state_new = STATE_ACTION_WAIT;
         end

         STATE_ACTION_WAIT: begin
            if (uart_rx_value_ready) begin
               if (uart_rx_value == PROTO_READ) begin
                  state_new = STATE_RESP_WRITE;
               end
               else if (uart_rx_value == PROTO_WRITE) begin
                  state_new = STATE_RECV_WAIT;
               end
               else begin
                  // Unknown action: the command is dropped
                  state_new = STATE_IDLE;
               end
            end
         end

         STATE_RESP_WRITE: begin
            if (byte_counter_roll) begin
               // If the counter rolls over, the response is fully
               // written.
               state_new = STATE_IDLE;
            end
            else begin
               state_new = STATE_RESP_WAIT;
            end
         end

         STATE_RESP_WAIT: begin
            if (uart_tx_value_done) begin
               state_new = STATE_RESP_WRITE;
            end
         end

         STATE_RECV_WAIT: begin
            if (uart_rx_value_ready) begin
               state_new = STATE_RECV_WRITE;
            end
         end

         STATE_RECV_WRITE: begin
            if (byte_counter_roll) begin
               state_new = STATE_IDLE;
            end
            else begin
               state_new = STATE_RECV_WAIT;
            end
         end

         default: begin
            state_new = STATE_IDLE;
         end
      endcase
   end

   // Actions
   always_comb begin
      reg_array_idx_enable     = 1'b0;
      reg_array_write          = 1'b0;
      uart_tx_value_write_comb = 1'b0;
      byte_counter_incr        = 1'b0;
      byte_counter_reset       = 1'b0;

      case (state_reg)
         STATE_INDEX_SET: begin
            reg_array_idx_enable = 1'b1;
            byte_counter_reset   = 1'b1;
         end

         STATE_RESP_WRITE: begin
            uart_tx_value_write_comb = 1'b1;
            byte_counter_incr        = 1'b1;
         end

         STATE_RECV_WRITE: begin
            reg_array_write   = 1'b1;
            byte_counter_incr = 1'b1;
         end

         default: begin
         end
      endcase
   end

endmodule

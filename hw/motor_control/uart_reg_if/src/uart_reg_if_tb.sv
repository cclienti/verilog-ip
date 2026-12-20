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

// The host and the UART are two clocked processes: the host sends the
// bytes queued in host_q, one ready pulse every NUM_CYCLES_PER_BAUD + 1
// cycles, and the UART pushes every byte the interface writes into
// resp_q and answers it with a done. The test only queues bytes and
// waits on the queues, so every port is driven and sampled at the clock
// edge by nonblocking assignments, the same way on every simulator.
//
// The test writes every register, reads them all back, drops a command
// with an unknown action, then runs random reads and writes against a
// model of the registers, also checking value_out after each write.

`timescale 1 ns / 100 ps

module uart_reg_if_tb;

   //----------------------------------------------------------------
   // Constants
   //----------------------------------------------------------------

   parameter int NUM_BYTES_PER_REG = 4;
   parameter int NUM_REGISTERS     = 8;

   localparam int NUM_CYCLES_PER_BAUD = 2;
   localparam int NUM_RANDOM_OPS      = 200;
   // Cycles a command may take before the test gives up on it
   localparam int TIMEOUT             = 64 * (NUM_BYTES_PER_REG + 3) * (NUM_CYCLES_PER_BAUD + 2);

   typedef logic [NUM_BYTES_PER_REG-1:0] [7:0] reg_t;


   //----------------------------------------------------------------
   // Signals
   //----------------------------------------------------------------

   logic                                                  clock = 1'b0;
   logic                                                  arst  = 1'b1;
   logic                                                  srst;
   logic [7:0]                                            uart_rx_value       = '0;
   logic                                                  uart_rx_value_ready = 1'b0;
   logic [7:0]                                            uart_tx_value;
   logic                                                  uart_tx_value_write;
   logic                                                  uart_tx_value_done  = 1'b0;
   logic [NUM_REGISTERS-1:0] [NUM_BYTES_PER_REG-1:0] [7:0] value_out;


   //----------------------------------------------------------------
   // Clock and Reset Generation
   //----------------------------------------------------------------

   initial #200 arst = 1'b0;

   always #20 clock = !clock;

   always_ff @(posedge clock) begin
      srst <= arst;
   end


   //----------------------------------------------------------------
   // DUT, its registers looped back to value_in
   //----------------------------------------------------------------

   uart_reg_if #(.NUM_BYTES_PER_REG (NUM_BYTES_PER_REG),
                 .NUM_REGISTERS     (NUM_REGISTERS))
   uart_reg_if_inst (.clock               (clock),
                     .srst                (srst),
                     .uart_rx_value       (uart_rx_value),
                     .uart_rx_value_ready (uart_rx_value_ready),
                     .uart_tx_value       (uart_tx_value),
                     .uart_tx_value_write (uart_tx_value_write),
                     .uart_tx_value_done  (uart_tx_value_done),
                     .value_in            (value_out),
                     .value_out           (value_out));


   //----------------------------------------------------------------
   // Host: sends the queued bytes
   //----------------------------------------------------------------

   logic [7:0] host_q[$];
   int         host_gap = 0;

   always @(posedge clock) begin
      uart_rx_value_ready <= 1'b0;
      if (host_gap > 0) begin
         host_gap <= host_gap - 1;
      end
      else if (!srst && host_q.size() > 0) begin
         uart_rx_value       <= host_q.pop_front();
         uart_rx_value_ready <= 1'b1;
         host_gap            <= NUM_CYCLES_PER_BAUD;
      end
   end


   //----------------------------------------------------------------
   // UART: receives the written bytes, a done after each
   //----------------------------------------------------------------

   logic [7:0] resp_q[$];
   int         tx_wait = 0;

   always @(posedge clock) begin
      uart_tx_value_done <= 1'b0;
      if (uart_tx_value_write) begin
         resp_q.push_back(uart_tx_value);
         tx_wait <= NUM_CYCLES_PER_BAUD;
      end
      else if (tx_wait > 0) begin
         tx_wait <= tx_wait - 1;
         if (tx_wait == 1) begin
            uart_tx_value_done <= 1'b1;
         end
      end
   end


   //----------------------------------------------------------------
   // Commands
   //----------------------------------------------------------------

   int   errors = 0;
   reg_t model[NUM_REGISTERS];

   // Wait for the host to send every queued byte, then for the
   // interface to go back to idle
   task automatic flush();
      int t = 0;
      while (host_q.size() > 0 && t < TIMEOUT) begin
         @(posedge clock);
         t++;
      end
      repeat (NUM_CYCLES_PER_BAUD + 4) @(posedge clock);
   endtask

   task automatic write_reg(input int index, input reg_t value);
      host_q.push_back("S");
      host_q.push_back(8'(index));
      host_q.push_back("W");
      for (int i = 0; i < NUM_BYTES_PER_REG; i++) begin
         host_q.push_back(value[i]);
      end
      flush();
      model[index] = value;
   endtask

   task automatic read_reg(input int index, output reg_t value);
      int t = 0;
      resp_q.delete();
      host_q.push_back("S");
      host_q.push_back(8'(index));
      host_q.push_back("R");
      while (resp_q.size() < NUM_BYTES_PER_REG && t < TIMEOUT) begin
         @(posedge clock);
         t++;
      end
      value = '0;
      if (resp_q.size() != NUM_BYTES_PER_REG) begin
         $display("register %0d: %0d response bytes, expected %0d",
                  index, resp_q.size(), NUM_BYTES_PER_REG);
         errors++;
      end
      for (int i = 0; i < NUM_BYTES_PER_REG && i < resp_q.size(); i++) begin
         value[i] = resp_q[i];
      end
      flush();
      if (resp_q.size() > NUM_BYTES_PER_REG) begin
         $display("register %0d: %0d response bytes, expected %0d",
                  index, resp_q.size(), NUM_BYTES_PER_REG);
         errors++;
      end
   endtask

   // Read a register back and compare it, and value_out, to the model
   task automatic check_reg(input int index);
      reg_t value;
      read_reg(index, value);
      if (value !== model[index]) begin
         $display("register %0d: read 0x%h, expected 0x%h", index, value, model[index]);
         errors++;
      end
      if (value_out[index] !== model[index]) begin
         $display("register %0d: value_out 0x%h, expected 0x%h",
                  index, value_out[index], model[index]);
         errors++;
      end
   endtask

   function automatic reg_t random_value();
      reg_t value;
      for (int i = 0; i < NUM_BYTES_PER_REG; i++) begin
         value[i] = 8'($urandom);
      end
      return value;
   endfunction


   //----------------------------------------------------------------
   // Test vectors
   //----------------------------------------------------------------

   int reads  = 0;
   int writes = 0;

   initial begin
      int r;

      for (r = 0; r < NUM_REGISTERS; r++) begin
         model[r] = '0;
      end

      @(negedge srst);
      repeat (4) @(posedge clock);

      // Every register is reset to zero
      for (int r = 0; r < NUM_REGISTERS; r++) begin
         check_reg(r);
         reads++;
      end

      // Every register written, then every one read back: a write
      // touches its register only
      for (int r = 0; r < NUM_REGISTERS; r++) begin
         write_reg(r, random_value());
         writes++;
      end
      for (int r = 0; r < NUM_REGISTERS; r++) begin
         check_reg(r);
         reads++;
      end

      // An unknown action drops the command: the bytes that would
      // have been written are ignored, and the next command is served
      host_q.push_back("S");
      host_q.push_back(8'(0));
      host_q.push_back("X");
      for (int i = 0; i < NUM_BYTES_PER_REG; i++) begin
         host_q.push_back(8'hA5);
      end
      flush();
      check_reg(0);
      reads++;

      // Random reads and writes
      for (int n = 0; n < NUM_RANDOM_OPS; n++) begin
         r = $urandom_range(0, NUM_REGISTERS - 1);
         if ($urandom_range(0, 1) == 0) begin
            check_reg(r);
            reads++;
         end
         else begin
            write_reg(r, random_value());
            writes++;
         end
      end

      if (errors == 0)
         $display("uart_reg_if_tb: ALL TESTS PASSED (%0d registers of %0d bytes, %0d reads, %0d writes)",
                  NUM_REGISTERS, NUM_BYTES_PER_REG, reads, writes);
      else
         $display("uart_reg_if_tb: %0d ERROR(S)", errors);
      $finish;
   end

endmodule

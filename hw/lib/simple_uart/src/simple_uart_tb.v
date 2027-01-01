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

module simple_uart_tb;

   //----------------------------------------------------------------
   // Constants
   //----------------------------------------------------------------
   localparam SYSTEM_FREQ       = 50_000_000;
   localparam BAUD_RATE         = 100_000;
   localparam BAUD_COUNTER_MAX  = SYSTEM_FREQ / BAUD_RATE;
   localparam BAUD_COUNTER_HALF = BAUD_COUNTER_MAX / 2;

   //----------------------------------------------------------------
   // Signals
   //----------------------------------------------------------------
   reg        clock;
   reg        arst;
   reg        srst;

   reg        rx_bit;
   wire       tx_bit;

   wire [7:0] rx_value;
   wire       rx_value_ready;

   reg [7:0]  tx_value;
   reg        tx_value_write;
   wire       tx_value_done;

   //----------------------------------------------------------------
   // Clock and Reset Generation
   //----------------------------------------------------------------
   initial begin
      clock  = 0;
      arst   = 1;
      // A uart line idles high. Left uninitialised it reads X under a
      // four-state simulator, which the receiver ignores, but 0 under
      // two-state semantics -- a phantom start bit at t=0, and every
      // following frame arrives slipped by one bit.
      rx_bit = 1;
      #200 arst = 0;
   end

   always begin
      #20 clock = !clock;
   end

   always @(posedge clock) begin
      srst <= arst;
   end

   //----------------------------------------------------------------
   // DUT
   //----------------------------------------------------------------

   simple_uart #(.SYSTEM_FREQ (SYSTEM_FREQ),
                 .BAUD_RATE   (BAUD_RATE))
   simple_uart_inst (.clock          (clock),
                     .srst           (srst),
                     .rx_bit         (rx_bit),
                     .tx_bit         (tx_bit),
                     .rx_value       (rx_value),
                     .rx_value_ready (rx_value_ready),
                     .tx_value       (tx_value),
                     .tx_value_write (tx_value_write),
                     .tx_value_done  (tx_value_done));


   //----------------------------------------------------------------
   // Helpers
   //----------------------------------------------------------------

   // Two references, because two things are checked: every frame sent
   // must come out of the receiver, and those sent with the loop back
   // closed must also come back on the TX pin.
   reg [7:0] rx_ref [0:2047];
   reg [7:0] pattern_ref [0:2047];
   integer rx_sent_idx = 0;
   integer rx_recv_idx = 0;
   integer send_pattern_idx = 0;
   integer errors = 0;
   integer recv_pattern_idx = 0;

   // The host's bit time in clock cycles, and whether received bytes are
   // looped back to the transmitter. The loop back is only closed at the
   // nominal bit time: it writes the transmitter the cycle a byte is
   // received, which a host faster than the transmitter overruns.
   integer host_cycles = BAUD_COUNTER_MAX;
   reg     loopback = 1'b1;

   // Send the stream on the RX pin of the simple_uart module.
   task send (input reg [7:0] value);
      integer i;
      integer cnt;
      begin
         // Register the reference patterns
         rx_ref[rx_sent_idx] = value;
         rx_sent_idx = rx_sent_idx + 1;
         if (loopback) begin
            pattern_ref[send_pattern_idx] = value;
            send_pattern_idx = send_pattern_idx + 1;
         end

         // Start bit
         rx_bit <= 0;
         for (cnt=0; cnt<host_cycles; cnt=cnt+1) @(posedge clock);

         // Send the value (lsb first)
         for (i=0; i<8; i=i+1) begin
            rx_bit <= value[i];
            for (cnt=0; cnt<host_cycles; cnt=cnt+1) @(posedge clock);
         end

         // One Stop bit
         rx_bit <= 1;
         for (cnt=0; cnt<host_cycles; cnt=cnt+1) @(posedge clock);
      end
   endtask

   // Reveive the stream on the RX pin of the simple_uart module.
   task receive (output reg [7:0] value);
      integer i;
      integer cnt;
      begin
         // Detect start bit
         while (tx_bit == 1'b1) begin
            @(posedge clock);
         end

         // synchronize at the middle of the baud rate to improve
         // the sampling.
         for (cnt=0; cnt<BAUD_COUNTER_HALF-1; cnt=cnt+1) @(posedge clock);

         // Sample
         // Blocking assignment on purpose: with value[i] <= tx_bit the
         // left-hand index of the non-blocking write is evaluated at
         // commit time by Verilator, after the loop has advanced i, and
         // every sample lands one bit position high -- each frame came
         // back rotated. A task-local sample has no reason to be
         // non-blocking in the first place.
         for (i=0; i<8; i=i+1) begin
            for (cnt=0; cnt<BAUD_COUNTER_MAX-1; cnt=cnt+1) @(posedge clock);
            value[i] = tx_bit;
         end

         // Detect stop bit
         for (cnt=0; cnt<BAUD_COUNTER_MAX-1; cnt=cnt+1) @(posedge clock);
         if (tx_bit == 1'b0) begin
            errors = errors + 1;
            $display("Error: bad stop bit at %0t", $time);
         end

         if (value !== pattern_ref[recv_pattern_idx]) begin
            errors = errors + 1;
            $display("Error: bad received value (0x%02h), reference (0x%02h)",
                     value, pattern_ref[recv_pattern_idx]);
         end
         else begin
            $display("Success: received value (0x%02h)", value);
         end

         recv_pattern_idx = recv_pattern_idx + 1;
      end
   endtask


   //----------------------------------------------------------------
   // Loop back
   //----------------------------------------------------------------

   always @(*) begin
      tx_value_write = rx_value_ready && loopback;
      tx_value = rx_value;
   end


   //----------------------------------------------------------------
   // Receiver check: each strobe carries the next byte sent. Counted
   // per cycle, so a strobe two cycles long is one byte too many.
   //----------------------------------------------------------------

   always @(posedge clock) begin
      if (rx_value_ready === 1'b1) begin
         if (rx_recv_idx >= rx_sent_idx) begin
            errors = errors + 1;
            $display("Error: byte 0x%02h received at %0t and none was sent", rx_value, $time);
         end
         else if (rx_value !== rx_ref[rx_recv_idx]) begin
            errors = errors + 1;
            $display("Error: frame %0d received as 0x%02h, 0x%02h sent (bit time %0d cycles)",
                     rx_recv_idx, rx_value, rx_ref[rx_recv_idx], host_cycles);
         end
         rx_recv_idx = rx_recv_idx + 1;
      end
   end


   //----------------------------------------------------------------
   // Test vectors
   //----------------------------------------------------------------

   integer pattern;

   // Three frames apart, then 200 with no gap between them
   task send_all;
      begin
         #100000 @(posedge clock);
         send(8'h55);
         #100000 @(posedge clock);
         send(8'hAA);
         #100000 @(posedge clock);
         send(8'hCC);

         for(pattern = 0; pattern < 200; pattern = pattern + 1) begin
            send(pattern[7:0]);
         end

         // The last frame's strobe and its echo
         for (pattern = 0; pattern < 12 * BAUD_COUNTER_MAX; pattern = pattern + 1)
           @(posedge clock);
         if (rx_recv_idx !== rx_sent_idx) begin
            errors = errors + 1;
            $display("Error: %0d frames received, %0d sent (bit time %0d cycles)",
                     rx_recv_idx, rx_sent_idx, host_cycles);
            // The next bit time is judged on its own frames
            rx_recv_idx = rx_sent_idx;
         end
      end
   endtask

   // Send process
   initial begin
      pattern = 0;
      rx_bit = 1; // line is idle

      // The host at the receiver's own bit time, the loop back closed
      send_all;

      // The host 2 % and 4 % either side of it, the receiver alone. The
      // unbroken run of 200 frames is the point: a receiver that is not
      // ready again before the stop bit ends takes each frame of a
      // faster host later than the one before, and slips a bit after a
      // few of them however small the difference.
      loopback = 1'b0;
      host_cycles = BAUD_COUNTER_MAX * 98 / 100;
      send_all;
      host_cycles = BAUD_COUNTER_MAX * 102 / 100;
      send_all;
      host_cycles = BAUD_COUNTER_MAX * 96 / 100;
      send_all;
      host_cycles = BAUD_COUNTER_MAX * 104 / 100;
      send_all;

      if (recv_pattern_idx !== send_pattern_idx) begin
         errors = errors + 1;
         $display("Error: %0d frames echoed, %0d sent with the loop back closed",
                  recv_pattern_idx, send_pattern_idx);
      end

      if (recv_pattern_idx == 0) begin
         $display("simple_uart_tb: NO DATA - nothing was ever received");
         $display("simple_uart_tb: 1 ERROR(S)");
      end
      else if (errors == 0)
        $display("simple_uart_tb: ALL TESTS PASSED (%0d frames)", recv_pattern_idx);
      else
        $display("simple_uart_tb: %0d ERROR(S)", errors);
      $finish;
   end

   // Receive process
   reg [7:0] received_value;
   initial begin
      #1000 @(posedge clock);

      while(1) begin
         receive(received_value);
      end
   end

endmodule

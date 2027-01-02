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
// Title         : TCP Transmit Ring, 64-bit streams, testbench
//-----------------------------------------------------------------------------
// File          : tcp_tx_ring_64b_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: Two ring sizes, each against a byte array. A writer
// stores beats of one to eight bytes at a pointer that moves on and
// wraps, with gaps; a reader asks at random for runs of bytes that
// were written in an earlier cycle and no later write can reach,
// from any address, across the wrap, under random backpressure, and
// checks every byte, tkeep and tlast of what comes out. Every start
// lane is read with every length from 1 to 24 first. A read asked for
// while one is under way must be ignored, and a stalled beat must not
// change.
//
// Reports tcp_tx_ring_64b_tb: ALL TESTS PASSED or N ERROR(S).

`timescale 1 ns / 100 ps

module tcp_tx_ring_64b_tb;

    localparam int NB_READS = 3000;

    integer errors = 0;
    integer done = 0;

    logic clock;
    logic sreset;

    initial begin
        clock      = 0;
        sreset     = 1;
        #40 sreset = 0;
    end

    always #10 clock = !clock;

    genvar g;
    generate
        for (g = 0; g < 2; g++) begin : gen_cfg
            localparam int LOG2_DEPTH = (g == 0) ? 6 : 11;
            localparam int SIZE       = 1 << LOG2_DEPTH;

            logic                  wr_en;
            logic [LOG2_DEPTH-1:0] wr_addr;
            logic [63:0]           wr_data;
            logic [7:0]            wr_keep;
            logic                  rd_start;
            logic [LOG2_DEPTH-1:0] rd_addr;
            logic [15:0]           rd_len;
            logic                  rd_busy;
            logic [63:0]           m_tdata;
            logic [7:0]            m_tkeep;
            logic                  m_tvalid;
            logic                  m_tlast;
            logic                  m_tready;

            tcp_tx_ring_64b #(
                .LOG2_DEPTH (LOG2_DEPTH)
            ) dut (
                .clock        (clock),
                .sreset       (sreset),
                .wr_en        (wr_en),
                .wr_addr      (wr_addr),
                .wr_data      (wr_data),
                .wr_keep      (wr_keep),
                .rd_start     (rd_start),
                .rd_addr      (rd_addr),
                .rd_len       (rd_len),
                .rd_busy      (rd_busy),
                .m_axi_tdata  (m_tdata),
                .m_axi_tkeep  (m_tkeep),
                .m_axi_tvalid (m_tvalid),
                .m_axi_tlast  (m_tlast),
                .m_axi_tready (m_tready)
            );

            //--------------------------------------------------------
            // Model. total counts the bytes ever written: byte n is
            // at address n % SIZE, and still there while no later
            // write has gone a ring further
            //--------------------------------------------------------
            logic [7:0] model [0:SIZE-1];
            integer     total = 0;
            logic       full_rate;

            always_ff @(posedge clock) begin
                if (sreset) m_tready <= 1'b0;
                else        m_tready <= full_rate || $urandom_range(0, 2) != 0;
            end

            // Writer: on its own, all along. It leaves alone the run
            // the reader holds: lock_lo, lock_n bytes
            integer lock_lo = 0;
            integer lock_n  = 0;
            integer wn;
            logic   wr_on = 1'b0;

            always @(negedge clock) begin
                wr_en = 1'b0;
                wr_data = {$urandom, $urandom};
                wr_keep = 8'($urandom);
                wn = $urandom_range(1, 8);
                // a write never comes round to bytes a read may still ask for
                if (wr_on && !sreset && $urandom_range(0, 2) != 0
                    && (lock_n == 0 || total + wn - lock_lo <= SIZE)) begin
                    wr_en   = 1'b1;
                    wr_addr = LOG2_DEPTH'(total);
                    wr_keep = 8'((1 << wn) - 1);
                    for (int i = 0; i < wn; i++) model[(total + i) % SIZE] = wr_data[8*i +: 8];
                    total = total + wn;
                end
            end

            // A stalled beat must not change
            logic [63:0] st_data;
            logic [7:0]  st_keep;
            logic        st_last;
            logic        st_pending = 1'b0;

            always @(posedge clock) begin
                if (!sreset) begin
                    if (st_pending && (!m_tvalid || m_tdata !== st_data || m_tkeep !== st_keep
                                       || m_tlast !== st_last)) begin
                        errors = errors + 1; $error("cfg %0d: a stalled beat changed", g);
                    end
                    st_pending <= m_tvalid && !m_tready;
                    st_data    <= m_tdata;
                    st_keep    <= m_tkeep;
                    st_last    <= m_tlast;
                    if (m_tvalid !== rd_busy) begin
                        errors = errors + 1; $error("cfg %0d: rd_busy is not m_axi_tvalid", g);
                    end
                end
            end

            // One read of len bytes from the byte numbered first, and
            // the check of what comes out. A second request is made
            // while the first drains when decoy is set.
            task automatic read_run(input integer first, input integer len, input bit decoy);
                integer got, nk, beats, stalls;
                logic [7:0] expect_byte [0:2047];
                for (int i = 0; i < len; i++) expect_byte[i] = model[(first + i) % SIZE];
                lock_lo = first; lock_n = len;
                @(negedge clock);
                rd_start = 1'b1;
                rd_addr  = LOG2_DEPTH'(first);
                rd_len   = 16'(len);
                @(negedge clock);
                rd_start = decoy;
                rd_addr  = LOG2_DEPTH'($urandom);
                rd_len   = 16'($urandom_range(1, 40));
                if (!m_tvalid) begin errors = errors + 1; $error("cfg %0d: no beat a cycle after rd_start", g); end
                got = 0; beats = 0; stalls = 0;
                while (got < len && beats < 4000) begin
                    @(posedge clock);
                    beats = beats + 1;
                    if (m_tvalid && m_tready) begin
                        nk = 0;
                        for (int l = 0; l < 8; l++) if (m_tkeep[l]) nk = nk + 1;
                        if (m_tkeep != 8'((1 << nk) - 1) || nk == 0) begin
                            errors = errors + 1; $error("cfg %0d: tkeep %02x", g, m_tkeep);
                        end
                        if (nk != (len - got >= 8 ? 8 : len - got)) begin
                            errors = errors + 1;
                            $error("cfg %0d: %0d lanes with %0d bytes left", g, nk, len - got);
                        end
                        if (m_tlast !== (len - got <= 8)) begin
                            errors = errors + 1; $error("cfg %0d: tlast %0d with %0d bytes left", g, m_tlast, len - got);
                        end
                        for (int l = 0; l < nk && got + l < len; l++) begin
                            if (m_tdata[8*l +: 8] !== expect_byte[got + l]) begin
                                errors = errors + 1;
                                $error("cfg %0d: byte %0d of a read of %0d from %0d is %02x, %02x expected",
                                       g, got + l, len, first, m_tdata[8*l +: 8], expect_byte[got + l]);
                            end
                        end
                        got = got + nk;
                    end
                    else if (m_tvalid) begin
                        stalls = stalls + 1;
                    end
                    else begin
                        errors = errors + 1; $error("cfg %0d: a cycle without a beat inside a read", g);
                    end
                end
                if (got != len) begin errors = errors + 1; $error("cfg %0d: read of %0d bytes gave %0d", g, len, got); end
                @(negedge clock);
                rd_start = 1'b0;
                if (m_tvalid) begin errors = errors + 1; $error("cfg %0d: a beat after the last", g); end
                lock_n = 0;
            endtask

            initial begin : test
                integer first, len, span;
                rd_start = 1'b0; rd_addr = '0; rd_len = 16'd1; full_rate = 1'b0;
                wr_en = 1'b0;
                @(negedge sreset);
                repeat (2) @(negedge clock);

                // Fill a ring and more before the first read
                wr_on = 1'b1;
                while (total < 2 * SIZE + 5) @(negedge clock);

                // Every start lane with every length up to three beats
                for (int o = 0; o < 8; o++) begin
                    for (int n = 1; n <= 24; n++) begin
                        // A run is chosen on a rising edge: the writer
                        // moves on the falling one, and may not have a
                        // write under way that the run does not know of
                        @(posedge clock);
                        // the oldest byte still whole, brought up to lane o
                        first = total - SIZE + 40;
                        while (first % 8 != o) first = first + 1;
                        while (total - first < n) @(posedge clock);
                        full_rate = (n % 2) == 0;
                        read_run(first, n, 1'(n % 3 == 0));
                    end
                end

                // Random reads, across the wrap as they come
                for (int i = 0; i < NB_READS; i++) begin
                    if (i % 50 == 0) full_rate = 1'($urandom);
                    @(posedge clock);
                    // down to the oldest byte of the ring, which the
                    // writer then may fill to the byte and no further
                    span  = SIZE < 200 ? SIZE : 200;
                    len   = $urandom_range(1, span);
                    first = total - $urandom_range(len, SIZE);
                    if ($urandom_range(0, 3) == 0) first = total - SIZE;
                    read_run(first, len, 1'($urandom));
                    repeat ($urandom_range(0, 3)) @(negedge clock);
                end

                done = done + 1;
            end
        end
    endgenerate

    initial begin
        wait (done == 2);
        repeat (5) @(posedge clock);
        if (errors == 0) $display("tcp_tx_ring_64b_tb: ALL TESTS PASSED");
        else             $display("tcp_tx_ring_64b_tb: %0d ERROR(S)", errors);
        $finish;
    end

    initial begin
        #400_000_000;
        $display("tcp_tx_ring_64b_tb: watchdog, 1 ERROR(S)");
        $finish;
    end

endmodule

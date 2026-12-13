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
// Title         : TCP Receive Segment Parser, behavioural form, registered
//                 flags
//-----------------------------------------------------------------------------
// File          : tcp_rx_parser_lw_reg.beh.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-12
//-----------------------------------------------------------------------------
// Description: The same parser as the hand-written tcp_rx_parser, its two
// state machines -- the segment walk and the option walk -- written as one
// imperative process that verilower lowers. The process reads the segment
// in byte order: twenty header bytes, each field captured at its own byte,
// then one loop lap per option, then the payload or the drop. The byte
// counter of the hand-written form is gone; the options region is bounded
// by a countdown of its own bytes.
//
// What stays outside the process is what its outputs cannot express: the
// outputs that combine the state with an input of the same cycle (ready,
// the payload stream, the pulses) and the checksum accumulator, which
// advances on every beat of every state. The process tells them where it
// is through three flags, here registers.
//
// A segment is expected to end on its tlast at or before s_length bytes.
// One that runs past s_length without a header failure is out of contract;
// the two forms then differ in how they skip its tail.

`timescale 1 ns / 100 ps

module tcp_rx_parser_lw_reg (
    input logic         clock,
    input logic         sreset,

    // Segment in: the L4 unit, with the parser side-bands on the first beat
    input logic [7:0]   s_axi_tdata,
    input logic         s_axi_tuser,
    input logic         s_axi_tvalid,
    input logic         s_axi_tlast,
    output logic        s_axi_tready,
    input logic [31:0]  s_src_ip,   // pseudo-header source, sampled on the first beat
    input logic [31:0]  s_dst_ip,   // pseudo-header destination
    input logic [15:0]  s_length,   // segment length in bytes

    // Payload out: the segment tail, tlast on its last byte, tuser the doom
    output logic [7:0]  m_pl_tdata,
    output logic        m_pl_tvalid,
    output logic        m_pl_tlast,
    output logic        m_pl_tuser,  // segment failed: doom the speculative write
    input logic         m_pl_tready,

    // Decoded header, stable from hdr_valid to seg_done
    output logic [15:0] src_port,
    output logic [15:0] dst_port,
    output logic [31:0] seq_num,
    output logic [31:0] ack_num,
    output logic [7:0]  flags,
    output logic [15:0] window,
    output logic [15:0] urgent,
    output logic [15:0] mss,        // MSS option value, 0 when absent
    output logic [15:0] payload_len,

    output logic        hdr_valid,  // pulse: the 20-byte header parsed, structurally ok
    output logic        seg_done,   // pulse: the segment ended
    output logic        seg_ok      // with seg_done: fully valid
);

    localparam int TCPH = 20;

    //-------------------------------------------
    // Where the process is
    //-------------------------------------------
    logic in_idle;      // waiting for the first byte of a segment
    logic in_payload;   // streaming the payload: ready follows the sink
    logic at_byte19;    // waiting for the last byte of the fixed header

    logic beat;         // a segment byte is consumed this cycle
    logic first;        // the first byte of a segment
    logic last_beat;    // the segment's final byte is consumed this cycle

    assign s_axi_tready = in_payload ? m_pl_tready : 1'b1;
    assign beat         = s_axi_tvalid && s_axi_tready;
    assign first        = in_idle && s_axi_tvalid;
    assign last_beat    = beat && s_axi_tlast;

    //-------------------------------------------
    // Registers of the process
    //-------------------------------------------
    logic [15:0] len_q;       // s_length, sampled on the first beat
    logic [15:0] hl_q;        // header length in bytes, doff*4, from byte 12
    logic        struct_bad;  // data offset failed its check
    logic [5:0]  opt_left;    // option bytes still to come, this one included
    logic        opt_is_mss;  // the option whose length byte comes next is MSS
    logic [7:0]  opt_skip;    // bytes after an option's length byte, read on that byte

    // Header bytes, one register each. A field written a byte at a time
    // would be a part-select target, which the lowering does not take,
    // and its whole-register rewrite reads the field before writing it,
    // which needs a reset value; the hand-written fields have none. Byte
    // registers are assigned whole and never read in the process.
    logic [7:0]  src_hi, src_lo;          // bytes 0, 1
    logic [7:0]  dst_hi, dst_lo;          // bytes 2, 3
    logic [7:0]  seq_3, seq_2, seq_1, seq_0;  // bytes 4..7, most significant first
    logic [7:0]  ack_3, ack_2, ack_1, ack_0;  // bytes 8..11, most significant first
    logic [7:0]  win_hi, win_lo;          // bytes 14, 15
    logic [7:0]  urg_hi, urg_lo;          // bytes 18, 19

    assign src_port = {src_hi, src_lo};
    assign dst_port = {dst_hi, dst_lo};
    assign seq_num  = {seq_3, seq_2, seq_1, seq_0};
    assign ack_num  = {ack_3, ack_2, ack_1, ack_0};
    assign window   = {win_hi, win_lo};
    assign urgent   = {urg_hi, urg_lo};

    assign opt_skip = s_axi_tdata - 8'd2;

    //-------------------------------------------
    // Checksum: pseudo-header once, then every byte, big-endian pairs,
    // folded to 16 bits after every byte -- the hand-written datapath,
    // unchanged. odd_q is the byte parity the hand-written form reads
    // from its counter.
    //-------------------------------------------
    logic        odd_q;        // the next byte is the low half of its pair
    logic        tuser_q;      // a tuser seen earlier in this segment
    logic [18:0] pseudo_sum;   // pseudo-header terms summed, before folding
    logic [18:0] pseudo_byte0; // pseudo-header plus byte 0, before its fold
    logic [15:0] fold_q;       // running checksum, folded to 16 bits after every byte
    logic [15:0] byte16;       // this byte placed in its halfword position
    logic [16:0] fold_a;       // this byte's addition into the fold, before the shared fold
    logic [15:0] fold_next;    // the folded result: next fold_q, and the live verdict operand
    logic        checksum_ok;  // verdict including the byte on the bus this cycle

    assign pseudo_sum   = {3'h0, s_src_ip[31:16]} + {3'h0, s_src_ip[15:0]}
                        + {3'h0, s_dst_ip[31:16]} + {3'h0, s_dst_ip[15:0]}
                        + {11'h0, 8'd6} + {3'h0, s_length};
    assign byte16       = odd_q ? {8'h0, s_axi_tdata} : {s_axi_tdata, 8'h0};
    assign pseudo_byte0 = pseudo_sum + {3'h0, byte16};

    assign fold_a       = first
                        ? {1'b0, pseudo_byte0[15:0]} + {14'h0, pseudo_byte0[18:16]}
                        : {1'b0, fold_q} + {1'b0, byte16};
    assign fold_next    = fold_a[15:0] + {15'h0, fold_a[16]};
    assign checksum_ok  = (fold_next == 16'hFFFF);

    always_ff @(posedge clock) begin
        if (sreset) begin
            odd_q   <= 1'b0;
            tuser_q <= 1'b0;
        end
        else if (beat) begin
            fold_q  <= fold_next;
            tuser_q <= (first ? 1'b0 : tuser_q) | s_axi_tuser;
            odd_q   <= !s_axi_tlast && !odd_q;
        end
    end

    assign payload_len = len_q - hl_q;   // valid once hl_q is set

    //-------------------------------------------
    // The segment walk
    //-------------------------------------------

    // Waits for the next byte of the segment. The flags say where the
    // process waits, for the logic outside it: registers committed on the
    // edge that enters the wait, they read as a decode of the state would.
    // tcp_rx_parser_lw_dec decodes them from the state instead.
    task automatic take(input logic idle = 1'b0, input logic payload = 1'b0,
                        input logic byte19 = 1'b0);
        forever begin
            in_idle    <= idle;
            in_payload <= payload;
            at_byte19  <= byte19;
            @(posedge clock);
            if (beat) break;
        end
    endtask

    // Waits for the next option byte and counts it
    task automatic take_option;
        take();
        opt_left <= opt_left - 6'd1;
    endtask

    (* veriparse_fsm, veriparse_reset = "sreset" *)
    initial begin
        // Reset values, for the registers the hand-written form resets.
        // The header fields, len_q and the option registers have none:
        // they hold through reset, as datapath registers do. The flags
        // take theirs from the first wait.
        hl_q       <= 16'(TCPH);
        struct_bad <= 1'b0;
        mss        <= 16'h0000;
        forever begin
            begin : HEADER
                for (int i = 0; i < TCPH; i++) begin
                    // Literal arguments: verilower v2.4.1 substitutes a
                    // constant actual, but takes i == 0 for a dynamic one
                    // before the loop unrolls, and gives it a register per
                    // call site -- 38 flip-flops for take(i == 0, 1'b0,
                    // i == TCPH - 1).
                    if (i == 0)             take(1'b1);
                    else if (i == TCPH - 1) take(1'b0, 1'b0, 1'b1);
                    else                    take();
                    case (i)
                        0: begin
                            len_q          <= s_length;
                            hl_q           <= 16'(TCPH);
                            struct_bad     <= 1'b0;
                            mss            <= 16'h0000;
                            src_hi         <= s_axi_tdata;
                        end
                        1:  src_lo <= s_axi_tdata;
                        2:  dst_hi <= s_axi_tdata;
                        3:  dst_lo <= s_axi_tdata;
                        4:  seq_3  <= s_axi_tdata;
                        5:  seq_2  <= s_axi_tdata;
                        6:  seq_1  <= s_axi_tdata;
                        7:  seq_0  <= s_axi_tdata;
                        8:  ack_3  <= s_axi_tdata;
                        9:  ack_2  <= s_axi_tdata;
                        10: ack_1  <= s_axi_tdata;
                        11: ack_0  <= s_axi_tdata;
                        12: begin
                            hl_q <= {10'h0, s_axi_tdata[7:4], 2'h0};
                            if ({10'h0, s_axi_tdata[7:4], 2'h0} < 16'(TCPH) ||
                                {10'h0, s_axi_tdata[7:4], 2'h0} > len_q)
                                struct_bad <= 1'b1;
                        end
                        13: flags  <= s_axi_tdata;
                        14: win_hi <= s_axi_tdata;
                        15: win_lo <= s_axi_tdata;
                        18: urg_hi <= s_axi_tdata;
                        19: urg_lo <= s_axi_tdata;
                        default: ;
                    endcase
                    if (s_axi_tlast) break;
                end
            end
            if (s_axi_tlast) continue;

            if (struct_bad) begin : DROP
                forever begin
                    take();
                    if (s_axi_tlast) break;
                end
                continue;
            end

            if (hl_q > 16'(TCPH)) begin : OPTIONS
                opt_left <= 6'(hl_q - 16'(TCPH));
                // One option per lap; every byte may be the last of the
                // segment or of the options region, and ends the walk
                forever begin
                    take_option();
                    opt_is_mss <= (s_axi_tdata == 8'h02);
                    if (s_axi_tlast || opt_left == 6'd1) break;
                    if (s_axi_tdata == 8'h00) begin : EOL
                        // End of list: the rest is padding
                        forever begin
                            take_option();
                            if (s_axi_tlast || opt_left == 6'd1) break;
                        end
                        break;
                    end
                    if (s_axi_tdata != 8'h01) begin : LENGTH
                        take_option();
                        if (s_axi_tlast || opt_left == 6'd1) break;
                        if (opt_is_mss && s_axi_tdata == 8'd4) begin : MSS
                            take_option();
                            mss <= {s_axi_tdata, mss[7:0]};
                            if (s_axi_tlast || opt_left == 6'd1) break;
                            take_option();
                            mss <= {mss[15:8], s_axi_tdata};
                            if (s_axi_tlast || opt_left == 6'd1) break;
                        end
                        else if (s_axi_tdata >= 8'd3) begin : SKIP
                            // The option's bytes after its length byte
                            (* veriparse_no_unroll *)
                            repeat (opt_skip) begin
                                take_option();
                                if (s_axi_tlast || opt_left == 6'd1) break;
                            end
                            if (s_axi_tlast || opt_left == 6'd1) break;
                        end
                    end
                end
                if (s_axi_tlast) continue;
            end

            if (len_q != hl_q) begin : PAYLOAD
                forever begin
                    take(1'b0, 1'b1);
                    if (s_axi_tlast) break;
                end
            end
        end
    end

    //-------------------------------------------
    // Outputs
    //-------------------------------------------
    always_comb begin
        // Payload stream: only in PAYLOAD, byte for byte
        m_pl_tvalid = in_payload && s_axi_tvalid;
        m_pl_tdata  = s_axi_tdata;
        m_pl_tlast  = s_axi_tlast;
        m_pl_tuser  = s_axi_tlast && (!checksum_ok || tuser_q || s_axi_tuser);

        // Header parsed and structurally sound, as byte 19 is consumed
        hdr_valid = at_byte19 && beat && !struct_bad;

        // Segment end and its verdict
        seg_done = last_beat;
        seg_ok   = last_beat && checksum_ok && !struct_bad && !tuser_q && !s_axi_tuser;
    end

endmodule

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
// Title         : TCP Receive Segment Parser, 64-bit stream
//-----------------------------------------------------------------------------
// File          : tcp_rx_parser_64b.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2027-01-01
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: tcp_rx_parser on a 64-bit stream, for 10G Ethernet: it
// decodes and validates one TCP segment as the IPv4 parser and demux
// deliver it, eight bytes a beat, and streams the payload out. Byte n
// of a segment is in beat n / 8, lane n % 8, lane 0 in the low bits;
// tkeep is read on the last beat only, where the lanes held start
// from lane 0, and every other beat is full.
//
// A segment is valid when it holds at least 20 bytes, its data offset
// is at least 5 and fits s_length, it ends on the byte s_length gives,
// its checksum over the pseudo-header, header and data verifies, and
// no beat carries tuser.
//
// Nothing stalls: s_axi_tready is constant one and the payload has no
// tready. The checksum runs through a register per adder, so its
// verdict follows the last beat by four cycles, and everything that
// leaves here is as many cycles late to meet it:
//
//   - the header fields and the three side-bands of the segment,
//     stable from hdr_valid to seg_done as they are on the input;
//   - hdr_valid, a pulse once the 20-byte header is in and sound,
//     never later than the first payload beat;
//   - the payload, brought down to lane 0 by an axi_stream_head_trim
//     behind a header of 20 to 60 bytes, tlast on its last beat and
//     tuser with it when the segment failed;
//   - seg_done, a pulse at the end of the segment, with seg_ok. The
//     last payload beat comes with it or in the cycle after.
//
// Two hdr_valid are three beats apart at least, so what a consumer
// decides on one holds to the last payload beat of its segment. A
// segment too short for a header may end in between: it gives a
// seg_done without seg_ok and nothing else.
//
// Of the options only an MSS that comes first is read, as every
// common stack sends it on a SYN; mss is zero otherwise, which a TCP
// takes as the 536-byte default. The others are skipped with the
// header, unread.

`timescale 1 ns / 100 ps

module tcp_rx_parser_64b (
    input logic         clock,
    input logic         sreset,

    // Segment in, with the parser side-bands, stable for the segment
    input logic [63:0]  s_axi_tdata,
    input logic [7:0]   s_axi_tkeep,
    input logic         s_axi_tuser,
    input logic         s_axi_tvalid,
    input logic         s_axi_tlast,
    output logic        s_axi_tready,  // constant one
    input logic [31:0]  s_src_ip,
    input logic [31:0]  s_dst_ip,
    input logic [15:0]  s_length,
    input logic [47:0]  s_src_mac,

    // Payload out, no backpressure: tuser on the last beat dooms it
    output logic [63:0] m_pl_tdata,
    output logic [7:0]  m_pl_tkeep,
    output logic        m_pl_tvalid,
    output logic        m_pl_tlast,
    output logic        m_pl_tuser,

    // Decoded header and side-bands, stable from hdr_valid to seg_done
    output logic [15:0] src_port,
    output logic [15:0] dst_port,
    output logic [31:0] seq_num,
    output logic [31:0] ack_num,
    output logic [7:0]  flags,
    output logic [15:0] window,
    output logic [15:0] urgent,
    output logic [15:0] mss,          // MSS option when it comes first, else 0
    output logic [15:0] payload_len,
    output logic [31:0] m_src_ip,
    output logic [31:0] m_dst_ip,
    output logic [47:0] m_src_mac,

    output logic        hdr_valid,    // pulse: the 20-byte header is in and sound
    output logic        seg_done,     // pulse: the segment ended
    output logic        seg_ok        // with seg_done: fully valid
);

    localparam int CTL_STAGES = 4;  // registers behind the input-time ones
    localparam int PL_STAGES  = 5;  // registers behind the realigned payload

    // The sum of halfwords 2h and 2h+1 of a beat, lanes not held left out
    function automatic logic [16:0] pair_sum(input logic [63:0] data, input logic [7:0] keep,
                                             input int h);
        logic [15:0] a;
        logic [15:0] b;
        a = {keep[4*h]   ? data[32*h    +: 8] : 8'h00, keep[4*h+1] ? data[32*h+8  +: 8] : 8'h00};
        b = {keep[4*h+2] ? data[32*h+16 +: 8] : 8'h00, keep[4*h+3] ? data[32*h+24 +: 8] : 8'h00};
        return 17'(a) + 17'(b);
    endfunction

    // Big-endian fields out of lanes: lane l is data[8*l +: 8]
    function automatic logic [15:0] be16(input logic [63:0] data, input int lane);
        return {data[8*lane +: 8], data[8*lane+8 +: 8]};
    endfunction

    function automatic logic [31:0] be32(input logic [63:0] data, input int lane);
        return {data[8*lane +: 8], data[8*lane+8 +: 8], data[8*lane+16 +: 8], data[8*lane+24 +: 8]};
    endfunction

    //-------------------------------------------
    // The segment as it comes in
    //-------------------------------------------
    typedef struct packed {
        logic [15:0] src_port;
        logic [15:0] dst_port;
        logic [31:0] seq_num;
        logic [31:0] ack_num;
        logic [7:0]  flags;
        logic [15:0] window;
        logic [15:0] urgent;
        logic [15:0] mss;
        logic [15:0] payload_len;
        logic [31:0] src_ip;
        logic [31:0] dst_ip;
        logic [47:0] src_mac;
    } fields_t;

    logic [12:0] beat;         // beat index within the segment
    fields_t     f_i;          // fields, registered as their beat passes
    logic [5:0]  hl_i;         // header length in bytes, from the data offset
    logic        bad_i;        // data offset under 5 or past the segment
    logic        tuser_i;      // tuser on an earlier beat
    logic        hv_i;         // the header is in and sound
    logic        done_i;       // the last beat went by
    logic        fail_i;       // and the segment is wrong but for its checksum
    logic [5:0]  hl_live;      // header length, on the beat that carries it
    logic [15:0] len_m1;       // s_length - 1
    logic [7:0]  len_keep;     // the lanes of the last beat s_length calls for
    logic        len_ok;       // the segment ends where s_length says, to the lane
    logic        hdr_short;    // it ends before its third beat: bad_i is not of this segment
    logic        fwd;          // the beat goes to the payload realignment

    assign s_axi_tready = 1'b1;

    assign hl_live = {s_axi_tdata[39:36], 2'b00};
    assign len_m1  = s_length - 16'd1;

    always_comb begin
        for (int l = 0; l < 8; l++)
            len_keep[l] = l <= 32'(len_m1[2:0]);
    end

    assign len_ok    = beat == len_m1[15:3] && s_axi_tkeep == len_keep;
    assign hdr_short = beat < 13'd2;

    always_ff @(posedge clock) begin
        if (sreset) begin
            beat   <= '0;
            hv_i   <= 1'b0;
            done_i <= 1'b0;
            bad_i  <= 1'b1;
        end
        else begin
            hv_i   <= 1'b0;
            done_i <= 1'b0;
            if (s_axi_tvalid) begin
                beat <= s_axi_tlast ? '0 : beat + 13'd1;
                if (beat == 13'd2 && !bad_i && !(s_axi_tlast && !s_axi_tkeep[3])) begin
                    hv_i <= 1'b1;
                end
                if (beat == 13'd1) begin
                    bad_i <= hl_live < 6'd20 || 16'(hl_live) > s_length;
                end
                done_i <= s_axi_tlast;
            end
        end
    end

    always_ff @(posedge clock) begin
        if (s_axi_tvalid) begin
            case (beat)
                13'd0: begin
                    f_i.src_port <= be16(s_axi_tdata, 0);
                    f_i.dst_port <= be16(s_axi_tdata, 2);
                    f_i.seq_num  <= be32(s_axi_tdata, 4);
                    f_i.mss      <= 16'h0000;
                    f_i.src_ip   <= s_src_ip;
                    f_i.dst_ip   <= s_dst_ip;
                    f_i.src_mac  <= s_src_mac;
                    tuser_i      <= s_axi_tuser;
                end
                13'd1: begin
                    f_i.ack_num     <= be32(s_axi_tdata, 0);
                    f_i.flags       <= s_axi_tdata[47:40];
                    f_i.window      <= be16(s_axi_tdata, 6);
                    f_i.payload_len <= s_length - 16'(hl_live);
                    hl_i            <= hl_live;
                end
                13'd2: begin
                    f_i.urgent <= be16(s_axi_tdata, 2);
                    if (hl_i >= 6'd24 && s_axi_tdata[47:32] == 16'h0402) begin
                        f_i.mss <= be16(s_axi_tdata, 6);
                    end
                end
                default: ;
            endcase
            if (beat != '0 && s_axi_tuser) begin
                tuser_i <= 1'b1;
            end
            // Read with done_i only. A segment of 17 to 19 bytes ends
            // in its third beat with bad_i set: its data offset is
            // under 5 or past it
            fail_i <= tuser_i && beat != '0 || s_axi_tuser || !len_ok || hdr_short || bad_i;
        end
    end

    //-------------------------------------------
    // Payload: what follows the header, its first
    // beat cut to the lane the header ends on
    //-------------------------------------------
    logic [63:0] t_tdata;
    logic [7:0]  t_tkeep;
    logic        t_tvalid;
    logic        t_tlast;
    logic        t_late;   // the last payload beat leaves the trim a cycle behind the segment

    // hl_i and bad_i are of this segment from its third beat on, and
    // of the one before until then: a sound header is 20 bytes at
    // least, so the first two beats are never taken either way. A
    // segment without payload may give the last lanes of its header:
    // the trim drops a frame that ends within its offset.
    assign fwd = s_axi_tvalid && beat >= 13'(hl_i[5:3]) && !bad_i;

    axi_stream_head_trim #(
        .DATA_WIDTH (64),
        .KEEP_WIDTH (8),
        .USER_WIDTH (1)
    ) trim (
        .clock        (clock),
        .sreset       (sreset),
        .s_offset     (hl_i[2:0]),
        .s_axi_tdata  (s_axi_tdata),
        .s_axi_tkeep  (s_axi_tkeep),
        .s_axi_tuser  (1'b0),
        .s_axi_tvalid (fwd),
        .s_axi_tlast  (s_axi_tlast),
        .s_axi_tready (),
        .m_axi_tdata  (t_tdata),
        .m_axi_tkeep  (t_tkeep),
        .m_axi_tuser  (),
        .m_axi_tvalid (t_tvalid),
        .m_axi_tlast  (t_tlast),
        .m_axi_tready (1'b1)
    );

    assign t_late = !(fwd && s_axi_tlast);

    //-------------------------------------------
    // Checksum, a register per adder. It never
    // stalls: a beat accepted at one edge has its
    // sum folded four edges later
    //-------------------------------------------
    logic [7:0]  keep_eff;   // lanes of the beat that count
    logic        cv1;        // a beat is in the pair sums
    logic        cf1;        // and it is a first beat
    logic [16:0] p01_q;      // halfwords 0 and 1 of the beat, summed
    logic [16:0] p23_q;      // halfwords 2 and 3
    logic [16:0] psa_q;      // pseudo-header: source IP halfwords
    logic [16:0] psb_q;      // destination IP halfwords
    logic [16:0] psc_q;      // protocol and length
    logic        cv2;
    logic        cf2;
    logic [17:0] bs_q;       // the four halfwords of a beat
    logic [18:0] ps_q;       // the pseudo-header
    logic [31:0] acc_q;      // sum of the segment so far
    logic [16:0] f1_q;       // folded once

    assign keep_eff = s_axi_tlast ? s_axi_tkeep : 8'hFF;

    always_ff @(posedge clock) begin
        if (sreset) begin
            cv1 <= 1'b0;
            cv2 <= 1'b0;
        end
        else begin
            cv1 <= s_axi_tvalid;
            cv2 <= cv1;
        end
    end

    always_ff @(posedge clock) begin
        // Stage 1. The side-bands are read with the first beat
        cf1   <= beat == '0;
        p01_q <= pair_sum(s_axi_tdata, keep_eff, 0);
        p23_q <= pair_sum(s_axi_tdata, keep_eff, 1);
        psa_q <= 17'(s_src_ip[31:16]) + 17'(s_src_ip[15:0]);
        psb_q <= 17'(s_dst_ip[31:16]) + 17'(s_dst_ip[15:0]);
        psc_q <= 17'(s_length) + 17'd6;
        // Stage 2
        cf2   <= cf1;
        bs_q  <= 18'(p01_q) + 18'(p23_q);
        ps_q  <= 19'(psa_q) + 19'(psb_q) + 19'(psc_q);
        // Stage 3: a first beat restarts the sum from its pseudo-header
        if (cv2) begin
            acc_q <= (cf2 ? 32'(ps_q) : acc_q) + 32'(bs_q);
        end
        // Stage 4: the fold. A segment verifies when this is 0xFFFF
        // and nothing else: the end-around carry could only make
        // 0xFFFF out of 0x1FFFE, two halves of all ones, and the
        // 64 KiB a segment holds at most do not sum past 31 bits.
        f1_q <= 17'(acc_q[15:0]) + 17'(acc_q[31:16]);
    end

    //-------------------------------------------
    // What leaves, four cycles behind the input
    //-------------------------------------------
    logic [$bits(fields_t)-1:0] f_d [1:CTL_STAGES];
    fields_t               f_o;     // the fields as they leave
    logic [CTL_STAGES:1]   hv_d;
    logic [CTL_STAGES:1]   done_d;
    logic [CTL_STAGES:1]   fail_d;
    logic                  ok_q;    // verdict of the last segment that ended
    logic                  ok_prev_q; // ok_q a cycle ago
    logic [PL_STAGES:1]    p_late;
    logic [63:0]           p_d    [1:PL_STAGES];
    logic [7:0]            p_k    [1:PL_STAGES];
    logic [PL_STAGES:1]    p_v;
    logic [PL_STAGES:1]    p_l;

    always_ff @(posedge clock) begin
        if (sreset) begin
            hv_d   <= '0;
            done_d <= '0;
            p_v    <= '0;
            ok_q   <= 1'b0;
            ok_prev_q <= 1'b0;
        end
        else begin
            hv_d   <= {hv_d[CTL_STAGES-1:1], hv_i};
            done_d <= {done_d[CTL_STAGES-1:1], done_i};
            p_v    <= {p_v[PL_STAGES-1:1], t_tvalid};
            ok_prev_q <= ok_q;
            // The fold of the last beat is there as seg_done is loaded
            if (done_d[CTL_STAGES-1]) begin
                ok_q <= !fail_d[CTL_STAGES-1] && f1_q == 17'h0FFFF;
            end
        end
    end

    always_ff @(posedge clock) begin
        f_d[1]    <= f_i;
        fail_d[1] <= fail_i;
        for (int s = 2; s <= CTL_STAGES; s++) begin
            f_d[s]    <= f_d[s-1];
            fail_d[s] <= fail_d[s-1];
        end
        p_d[1] <= t_tdata;
        p_k[1] <= t_tkeep;
        p_l[1] <= t_tlast;
        p_late[1] <= t_late;
        for (int s = 2; s <= PL_STAGES; s++) begin
            p_d[s] <= p_d[s-1];
            p_k[s] <= p_k[s-1];
            p_l[s] <= p_l[s-1];
            p_late[s] <= p_late[s-1];
        end
    end

    assign f_o = fields_t'(f_d[CTL_STAGES]);

    assign hdr_valid = hv_d[CTL_STAGES];
    assign seg_done  = done_d[CTL_STAGES];
    assign seg_ok    = done_d[CTL_STAGES] && ok_q;

    assign src_port    = f_o.src_port;
    assign dst_port    = f_o.dst_port;
    assign seq_num     = f_o.seq_num;
    assign ack_num     = f_o.ack_num;
    assign flags       = f_o.flags;
    assign window      = f_o.window;
    assign urgent      = f_o.urgent;
    assign mss         = f_o.mss;
    assign payload_len = f_o.payload_len;
    assign m_src_ip    = f_o.src_ip;
    assign m_dst_ip    = f_o.dst_ip;
    assign m_src_mac   = f_o.src_mac;

    assign m_pl_tdata  = p_d[PL_STAGES];
    assign m_pl_tkeep  = p_k[PL_STAGES];
    assign m_pl_tvalid = p_v[PL_STAGES];
    assign m_pl_tlast  = p_l[PL_STAGES];
    // The last payload beat leaves with seg_done, or a cycle later
    // when the trim had to hold it: a segment of one beat may have
    // ended in between and brought its own verdict
    assign m_pl_tuser  = p_l[PL_STAGES] && !(p_late[PL_STAGES] ? ok_prev_q : ok_q);

endmodule

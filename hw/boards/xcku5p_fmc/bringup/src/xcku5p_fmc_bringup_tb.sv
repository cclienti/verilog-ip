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
// Title         : XCKU5P-FMC Board Bring-up Testbench
//-----------------------------------------------------------------------------
// File          : xcku5p_fmc_bringup_tb.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-31
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description :
// The bench plays the board around the wrapper: the 200 MHz oscillator,
// the four keys, and a host on the serial port. The clock and the baud
// rate are the real ones -- the wrapper's SYSTEM_FREQ and BAUD_RATE are
// left at their defaults, so a wrong divider shows here as it would on
// the board. Only the two LED dividers are shortened, which keeps a
// heartbeat period and an activity flash within a byte time.
//
// The host is swept over three bit times, nominal and 2 % either side:
// a UART that only works against a transmitter derived from its own
// clock has proved nothing. At each one it sends single bytes, then
// bursts of eight frames with no gap between them.
//
// The fast bursts are the one case where the wrapper's hold register
// is used: a byte arrives before the previous echo has left, where at
// the other two rates the transmitter is always free in time. They are
// also what found, at two frames long, that simple_uart_rx slipped a
// bit on the third frame of such a stream; the receiver has been
// corrected since.
//
// Checked: every byte comes back, in order, and nothing else does; the
// transmit line idles high; its bit time is the nominal one, measured
// on the nine low bit times of an echoed 0x00; the heartbeat period is
// the divider's; the receive and transmit LEDs light on a byte, the
// receive one first, once per byte each, and go out after the
// stretch; LED4 follows each of KEY2..KEY4 and no other
// key; KEY1 stops the heartbeat, drops a byte sent meanwhile, and the
// echo works again once it is released.
//
// All of that runs with the PHY's receive clock stopped, as with no
// cable plugged in: the rest of the board must not depend on it. The
// bench then plays the RTL8211F, at the real 125 MHz and with the
// timing its straps give on this board: receive data moving 2 ns
// before and after each RXC edge, transmit data sampled 2 ns after
// each TXC edge. Frames go in with preamble and FCS; what comes out
// is compared with a model, byte for byte, preamble, padding and FCS
// included, and TX_ER must never show.
//
// Checked there: LED4 blinks at the Ethernet divider's period and a
// key inverts it; an ARP request for the local IP is answered; echo
// requests are answered for message lengths either side of the
// minimum frame and of the eight-byte beat, and at the largest an
// untagged frame carries; three requests with the minimum gap between
// them get three replies; a wrong FCS, RX_ER on a byte, another
// destination IP and an ARP request for another IP get none; the
// receive LED flashes for every frame taken without error and the
// transmit LED only for a reply; KEY1 silences the endpoint, which
// answers again once it is released. UDP datagrams to the echo port
// come back to the port they left from, for payloads either side of
// the minimum frame and of the beat, the largest unfragmented one, one
// without a checksum, and between a ping and another datagram with
// the minimum gap; another port, a wrong checksum, another IP and an
// empty datagram get nothing.
//
// ETH_TRANSPORT, a parameter of the bench, picks the wrapper's echo:
// 17, the default, is the UDP one above; 6 is the TCP one, run with
// TESTBENCH_PARAMS=ETH_TRANSPORT=6. A client then opens a connection,
// sends segments of 1 to 1460 bytes, each of which must come back in
// order at the sequence number owed, pings in the middle, and closes;
// the wrapper must acknowledge everything, close in turn, refuse a
// second client and a SYN for another port with a reset, and accept a
// new connection afterwards and after KEY1. Every TCP frame it sends
// is parsed by tcp_model_pkg, FCS and both checksums verified. Each
// transport must ignore the other's frames.

`timescale 1 ns / 100 ps

module xcku5p_fmc_bringup_tb #(
    parameter int ETH_TRANSPORT = 17  // echo under test: UDP (17) or TCP (6)
);
    import tcp_model_pkg::*;

    localparam bit TCP = ETH_TRANSPORT == 6;


    localparam int      BEAT_W    = 12;  // heartbeat period, 4096 cycles
    // Activity flash, 8191 cycles or 41 us. Long enough to still be lit
    // one bit time after the slowest host's stop bit, the receiver
    // having strobed at the center of its own
    localparam int      STRETCH_W = 13;

    localparam realtime CLK_NS    = 5.0;                   // 200 MHz
    localparam realtime BIT_NS    = 1000000000.0 / 115200; // nominal bit time
    localparam realtime FAST_NS   = BIT_NS * 0.98;         // a host 2 % fast
    localparam realtime SLOW_NS   = BIT_NS * 1.02;         // a host 2 % slow
    localparam realtime BEAT_NS   = CLK_NS * (1 << BEAT_W);
    localparam realtime FLASH_NS  = CLK_NS * (1 << STRETCH_W);

    localparam int      MAX_BYTES = 256;

    // Not the wrapper's defaults: an identity wired to a constant
    // instead of the parameters would answer for the wrong one
    localparam logic [47:0] LOCAL_MAC = 48'h02_12_34_56_78_C4;
    localparam logic [31:0] LOCAL_IP  = {8'd192, 8'd168, 8'd90, 8'd77};
    localparam logic [15:0] ECHO_PORT  = 16'd4660;

    localparam int      ETH_BEAT_W    = 10;  // Ethernet heartbeat, 1024 cycles
    localparam int      ETH_STRETCH_W = 9;   // frame flash, 511 cycles
    localparam int      ETH_RELOCK_W  = 8;   // MMCM retry, 256 system cycles
    localparam realtime RXC_NS        = 8.0; // 125 MHz
    localparam realtime ETH_BEAT_NS   = RXC_NS * (1 << ETH_BEAT_W);
    localparam realtime ETH_FLASH_NS  = RXC_NS * (1 << ETH_STRETCH_W);

    localparam int      MAX_FRAME   = 1600;  // bytes, FCS included
    localparam int      MAX_REPLIES = 64;

    integer errors = 0;

    //----------------------------------------------------------------
    // The board's oscillator, running from time 0. No reset is
    // driven: power-on comes from the wrapper's init values
    //----------------------------------------------------------------
    logic sys_clk_p;
    logic sys_clk_n;

    initial sys_clk_p = 0;

    always
        #(CLK_NS / 2) sys_clk_p = !sys_clk_p;

    assign sys_clk_n = !sys_clk_p;

    //----------------------------------------------------------------
    // Device under test
    //----------------------------------------------------------------
    logic [3:0] key_n;
    logic       host_tx;  // the host's transmit line, the board's uart_rx
    logic       host_rx;  // the host's receive line, the board's uart_tx
    logic [3:0] led;

    logic       phy_rxc;
    logic       phy_rx_ctl;
    logic [3:0] phy_rxd;
    logic       phy_txc;
    logic       phy_tx_ctl;
    logic [3:0] phy_txd;

    xcku5p_fmc_bringup
    #(
        .BEAT_W        (BEAT_W),
        .STRETCH_W     (STRETCH_W),
        .LOCAL_MAC     (LOCAL_MAC),
        .LOCAL_IP      (LOCAL_IP),
        .ETH_TRANSPORT (8'(ETH_TRANSPORT)),
        .ECHO_PORT     (ECHO_PORT),
        .ETH_BEAT_W    (ETH_BEAT_W),
        .ETH_STRETCH_W (ETH_STRETCH_W),
        .ETH_RELOCK_W  (ETH_RELOCK_W)
    )
    xcku5p_fmc_bringup_inst
    (
        .sys_clk_p  (sys_clk_p),
        .sys_clk_n  (sys_clk_n),
        .key_n      (key_n),
        .uart_rx    (host_tx),
        .uart_tx    (host_rx),
        .phy_rxc    (phy_rxc),
        .phy_rx_ctl (phy_rx_ctl),
        .phy_rxd    (phy_rxd),
        .phy_txc    (phy_txc),
        .phy_tx_ctl (phy_tx_ctl),
        .phy_txd    (phy_txd),
        .led        (led)
    );

    //----------------------------------------------------------------
    // Host transmitter: one 8N1 frame at the bit time under test
    //----------------------------------------------------------------
    localparam int HOST_NOMINAL = 0;
    localparam int HOST_FAST    = 1;
    localparam int HOST_SLOW    = 2;

    integer     host_rate;              // which of the three bit times
    logic [7:0] sent [0:MAX_BYTES-1];   // bytes the echo owes, in order
    integer     sent_n = 0;

    // One bit time of the host. Three constant delays behind a case
    // rather than one variable delay, which Verilator cannot bound
    task automatic host_bit;
        begin
            case (host_rate)
                HOST_FAST: #(FAST_NS);
                HOST_SLOW: #(SLOW_NS);
                default:   #(BIT_NS);
            endcase
        end
    endtask

    task automatic host_send(input logic [7:0] value, input logic expected);
        integer i;
        begin
            if (expected) begin
                sent[sent_n] = value;
                sent_n       = sent_n + 1;
            end
            host_tx = 1'b0;
            host_bit;
            for (i = 0; i < 8; i = i + 1) begin
                host_tx = value[i];
                host_bit;
            end
            host_tx = 1'b1;
            host_bit;
        end
    endtask

    //----------------------------------------------------------------
    // Host receiver: samples every frame of the board's transmit line
    // at the nominal bit centers and compares it with the byte the
    // echo owes at that rank
    //----------------------------------------------------------------
    integer     mon_n = 0;
    logic [7:0] mon_value;
    integer     mon_i;

    initial begin
        forever begin
            @(negedge host_rx);
            #(BIT_NS / 2);
            if (host_rx !== 1'b0) begin
                errors = errors + 1;
                $error("echo %0d: start bit not low at its center", mon_n);
            end
            for (mon_i = 0; mon_i < 8; mon_i = mon_i + 1) begin
                #(BIT_NS);
                mon_value[mon_i] = host_rx;
            end
            #(BIT_NS);
            if (host_rx !== 1'b1) begin
                errors = errors + 1;
                $error("echo %0d: stop bit not high at its center", mon_n);
            end
            if (mon_n >= sent_n) begin
                errors = errors + 1;
                $error("echo %0d: 0x%02x came back and nothing was owed", mon_n, mon_value);
            end
            else if (mon_value !== sent[mon_n]) begin
                errors = errors + 1;
                $error("echo %0d: 0x%02x came back, 0x%02x expected",
                       mon_n, mon_value, sent[mon_n]);
            end
            mon_n = mon_n + 1;
        end
    end

    // The last low pulse of the transmit line, for the bit time check
    realtime fall_time;
    realtime low_ns;

    always @(negedge host_rx) fall_time = $realtime;
    always @(posedge host_rx) low_ns = $realtime - fall_time;

    // The heartbeat period, between its last two rising edges
    realtime beat_time = 0.0;
    realtime beat_ns   = 0.0;

    always @(posedge led[0]) begin
        beat_ns   = $realtime - beat_time;
        beat_time = $realtime;
    end

    // The two activity LEDs, told apart by their order: a byte is
    // received, then echoed, so the receive flash starts with the
    // transmit one still dark. Their rising edges are counted as well,
    // one per byte each
    integer rx_flashes = 0;
    integer tx_flashes = 0;
    logic   eth_phase  = 1'b0;  // the Ethernet tests: frames may overlap a reply

    always @(posedge led[1]) begin
        rx_flashes = rx_flashes + 1;
        #(CLK_NS);
        if (!eth_phase && led[2] !== 1'b0) begin
            errors = errors + 1;
            $error("receive flash %0d: the transmit LED was already lit", rx_flashes);
        end
    end

    always @(posedge led[2]) tx_flashes = tx_flashes + 1;

    //----------------------------------------------------------------
    // Checks
    //----------------------------------------------------------------
    task automatic expect_echoes(input string what);
        begin
            if (mon_n !== sent_n) begin
                errors = errors + 1;
                $error("%s: %0d bytes came back, %0d sent", what, mon_n, sent_n);
            end
        end
    endtask

    task automatic expect_led(input integer index, input logic value, input string what);
        begin
            if (led[index] !== value) begin
                errors = errors + 1;
                $error("%s: led[%0d] is %b, %b expected", what, index, led[index], value);
            end
        end
    endtask

    // One byte, alone: echoed, and both activity LEDs flash for it
    task automatic single_byte(input logic [7:0] value);
        begin
            host_send(value, 1'b1);
            // The byte is strobed at the center of the stop bit as the
            // receiver times it, and the echo starts a few cycles
            // later: both LEDs are lit one bit time after the frame
            #(BIT_NS);
            expect_led(1, 1'b1, "byte received");
            expect_led(2, 1'b1, "byte sent");
            #(11 * BIT_NS);
            expect_echoes("single byte");
            #(FLASH_NS);
            expect_led(1, 1'b0, "receive flash over");
            expect_led(2, 1'b0, "transmit flash over");
        end
    endtask

    // Frames with no gap between them: a byte arrives while the
    // previous echo is still on the line
    task automatic burst(input integer count, input logic [7:0] seed);
        integer i;
        begin
            for (i = 0; i < count; i = i + 1) begin
                host_send(seed + 8'(i * 37), 1'b1);
            end
            #(13 * BIT_NS);
            expect_echoes("burst");
        end
    endtask

    task automatic uart_tests(input integer rate, input integer burst_len);
        begin
            host_rate = rate;
            $display("xcku5p_fmc_bringup_tb: host rate %0d, bursts of %0d", rate, burst_len);

            // The nine low bit times of an echoed 0x00, within 1 %
            single_byte(8'h00);
            if (low_ns < 9 * BIT_NS * 0.99 || low_ns > 9 * BIT_NS * 1.01) begin
                errors = errors + 1;
                $error("transmit bit time: 0x00 held the line low %0.1f ns, %0.1f expected",
                       low_ns, 9 * BIT_NS);
            end

            single_byte(8'hFF);
            single_byte(8'h55);
            single_byte(8'hA3);
            burst(burst_len, 8'h10);
            burst(burst_len, 8'hC1);
        end
    endtask

    //----------------------------------------------------------------
    // The PHY. Its receive clock is stopped until the Ethernet tests
    //----------------------------------------------------------------
    logic rxc_run = 1'b0;

    initial phy_rxc = 0;

    always
        #(RXC_NS / 2) phy_rxc = rxc_run && !phy_rxc;

    // Bit-serial CRC-32 reference, one byte, LSB first
    function automatic logic [31:0] crc_byte(input logic [31:0] crc, input logic [7:0] b);
        logic [31:0] c;
        c = crc;
        for (int i = 0; i < 8; i++) begin
            c = (c[0] ^ b[i]) ? (c >> 1) ^ 32'hEDB88320 : c >> 1;
        end
        return c;
    endfunction

    // Two frame buffers: the request being built and sent, and the
    // reply it calls for
    logic [7:0] req [0:MAX_FRAME-1];
    logic [7:0] rpl [0:MAX_FRAME-1];

    // Replies owed, in order, FCS included
    logic [7:0] rep_data [0:MAX_REPLIES*MAX_FRAME-1];
    integer     rep_len  [0:MAX_REPLIES-1];
    integer     rep_expected = 0;
    integer     rep_checked  = 0;

    // Internet checksum of nbytes bytes of the request or reply buffer
    function automatic logic [15:0] inet_csum(input logic is_reply, input integer start,
                                              input integer nbytes);
        logic [31:0] sum;
        logic [7:0]  hi;
        logic [7:0]  lo;
        sum = 0;
        for (int i = 0; i < nbytes; i += 2) begin
            hi  = is_reply ? rpl[start + i] : req[start + i];
            lo  = (i + 1 < nbytes) ? (is_reply ? rpl[start + i + 1] : req[start + i + 1]) : 8'h00;
            sum = sum + {16'h0, hi, lo};
        end
        sum = (sum & 32'hFFFF) + (sum >> 16);
        sum = (sum & 32'hFFFF) + (sum >> 16);
        return ~sum[15:0];
    endfunction

    // The reply buffer, padded to the minimum frame, with its FCS,
    // queued as owed
    task automatic expect_reply(input integer nbytes);
        logic [31:0] c;
        integer      n;
        begin
            n = nbytes;
            while (n < 60) begin
                rpl[n] = 8'h00;
                n = n + 1;
            end
            c = 32'hFFFFFFFF;
            for (int i = 0; i < n; i++) c = crc_byte(c, rpl[i]);
            c = ~c;
            for (int i = 0; i < 4; i++) rpl[n + i] = c[8*i +: 8];
            for (int i = 0; i < n + 4; i++) rep_data[rep_expected*MAX_FRAME + i] = rpl[i];
            rep_len[rep_expected] = n + 4;
            rep_expected = rep_expected + 1;
        end
    endtask

    // One byte on the receive pins: the low nibble 2 ns either side
    // of the rising edge, the high one either side of the falling edge
    task automatic phy_byte(input logic [7:0] value, input logic dv, input logic er);
        begin
            @(negedge phy_rxc);
            #(RXC_NS / 4);
            phy_rxd    = value[3:0];
            phy_rx_ctl = dv;
            @(posedge phy_rxc);
            #(RXC_NS / 4);
            phy_rxd    = value[7:4];
            phy_rx_ctl = dv ^ er;
        end
    endtask

    // The request buffer on the wire: padded to the minimum frame,
    // FCS appended, behind a preamble, and followed by the minimum
    // gap, during which the PHY shows its in-band status. bad_fcs
    // flips one bit of the frame, er_at raises RX_ER on one byte.
    task automatic phy_send(input integer nbytes, input logic bad_fcs, input integer er_at);
        logic [31:0] c;
        integer      n;
        begin
            n = nbytes;
            while (n < 60) begin
                req[n] = 8'h00;
                n = n + 1;
            end
            c = 32'hFFFFFFFF;
            for (int i = 0; i < n; i++) c = crc_byte(c, req[i]);
            c = ~c;
            for (int i = 0; i < 4; i++) req[n + i] = c[8*i +: 8];
            if (bad_fcs) req[20] = req[20] ^ 8'h10;

            for (int i = 0; i < 7; i++) phy_byte(8'h55, 1'b1, 1'b0);
            phy_byte(8'hD5, 1'b1, 1'b0);
            for (int i = 0; i < n + 4; i++) phy_byte(req[i], 1'b1, i == er_at);
            for (int i = 0; i < 12; i++) phy_byte(8'hDD, 1'b0, 1'b0);
        end
    endtask

    task automatic eth_header(input logic is_reply, input logic [47:0] dst,
                              input logic [47:0] src, input logic [15:0] etype);
        begin
            for (int i = 0; i < 6; i++) begin
                if (is_reply) begin
                    rpl[i]     = dst[8*(5-i) +: 8];
                    rpl[6 + i] = src[8*(5-i) +: 8];
                end
                else begin
                    req[i]     = dst[8*(5-i) +: 8];
                    req[6 + i] = src[8*(5-i) +: 8];
                end
            end
            if (is_reply) begin
                rpl[12] = etype[15:8];
                rpl[13] = etype[7:0];
            end
            else begin
                req[12] = etype[15:8];
                req[13] = etype[7:0];
            end
        end
    endtask

    localparam logic [47:0] PEER_MAC = 48'h02_AA_BB_CC_DD_EE;
    localparam logic [31:0] PEER_IP  = {8'd192, 8'd168, 8'd90, 8'd1};

    // An ARP request for target_ip, answered when it is the local one
    task automatic send_arp(input logic [31:0] target_ip);
        begin
            eth_header(1'b0, 48'hFFFF_FFFF_FFFF, PEER_MAC, 16'h0806);
            req[14] = 8'h00; req[15] = 8'h01; req[16] = 8'h08; req[17] = 8'h00;
            req[18] = 8'h06; req[19] = 8'h04; req[20] = 8'h00; req[21] = 8'h01;
            for (int i = 0; i < 6; i++) req[22 + i] = PEER_MAC[8*(5-i) +: 8];
            for (int i = 0; i < 4; i++) req[28 + i] = PEER_IP[8*(3-i) +: 8];
            for (int i = 0; i < 6; i++) req[32 + i] = 8'h00;
            for (int i = 0; i < 4; i++) req[38 + i] = target_ip[8*(3-i) +: 8];

            if (target_ip == LOCAL_IP) begin
                eth_header(1'b1, PEER_MAC, LOCAL_MAC, 16'h0806);
                rpl[14] = 8'h00; rpl[15] = 8'h01; rpl[16] = 8'h08; rpl[17] = 8'h00;
                rpl[18] = 8'h06; rpl[19] = 8'h04; rpl[20] = 8'h00; rpl[21] = 8'h02;
                for (int i = 0; i < 6; i++) rpl[22 + i] = LOCAL_MAC[8*(5-i) +: 8];
                for (int i = 0; i < 4; i++) rpl[28 + i] = LOCAL_IP[8*(3-i) +: 8];
                for (int i = 0; i < 6; i++) rpl[32 + i] = PEER_MAC[8*(5-i) +: 8];
                for (int i = 0; i < 4; i++) rpl[38 + i] = PEER_IP[8*(3-i) +: 8];
                expect_reply(42);
            end
            phy_send(42, 1'b0, -1);
        end
    endtask

    // An ICMP echo request of len message bytes to dst_ip. expected
    // says whether a reply is owed: not for another IP, a wrong FCS or
    // RX_ER on a byte.
    task automatic send_ping(input integer len, input logic [31:0] dst_ip,
                             input logic bad_fcs, input integer er_at);
        logic [15:0] cs;
        begin
            eth_header(1'b0, LOCAL_MAC, PEER_MAC, 16'h0800);
            for (int i = 14; i < 34 + len; i++) req[i] = 8'h00;
            req[14] = 8'h45;
            req[16] = 8'((20 + len) >> 8);
            req[17] = 8'(20 + len);
            req[18] = 8'($urandom);
            req[19] = 8'($urandom);
            req[22] = 8'd57;
            req[23] = 8'h01;
            for (int i = 0; i < 4; i++) begin
                req[26 + i] = PEER_IP[8*(3-i) +: 8];
                req[30 + i] = dst_ip[8*(3-i) +: 8];
            end
            cs = inet_csum(1'b0, 14, 20);
            req[24] = cs[15:8];
            req[25] = cs[7:0];
            for (int i = 4; i < len; i++) req[34 + i] = 8'($urandom);
            req[34] = 8'h08;
            cs = inet_csum(1'b0, 34, len);
            req[36] = cs[15:8];
            req[37] = cs[7:0];

            if (dst_ip == LOCAL_IP && !bad_fcs && er_at < 0) begin
                eth_header(1'b1, PEER_MAC, LOCAL_MAC, 16'h0800);
                for (int i = 14; i < 34 + len; i++) rpl[i] = 8'h00;
                rpl[14] = 8'h45;
                rpl[16] = 8'((20 + len) >> 8);
                rpl[17] = 8'(20 + len);
                rpl[20] = 8'h40;
                rpl[22] = 8'd64;
                rpl[23] = 8'h01;
                for (int i = 0; i < 4; i++) begin
                    rpl[26 + i] = LOCAL_IP[8*(3-i) +: 8];
                    rpl[30 + i] = PEER_IP[8*(3-i) +: 8];
                end
                cs = inet_csum(1'b1, 14, 20);
                rpl[24] = cs[15:8];
                rpl[25] = cs[7:0];
                for (int i = 4; i < len; i++) rpl[34 + i] = req[34 + i];
                cs = inet_csum(1'b1, 34, len);
                rpl[36] = cs[15:8];
                rpl[37] = cs[7:0];
                expect_reply(34 + len);
            end
            phy_send(34 + len, bad_fcs, er_at);
        end
    endtask

    localparam logic [15:0] PEER_PORT = 16'd51234;

    // UDP checksum field of the datagram of len payload bytes in the
    // request or reply buffer, the field itself read as zero: pseudo
    // header, UDP header and payload. RFC 768: zero is sent as ones.
    function automatic logic [15:0] udp_csum(input logic is_reply, input integer len);
        logic [31:0] sum;
        logic [7:0]  b;
        sum = 32'd17 + 32'(8 + len);
        for (int i = 26; i < 42 + len; i++) begin
            b = is_reply ? rpl[i] : req[i];
            if (i == 40 || i == 41) b = 8'h00;
            // Addresses start at an even offset of the frame, as does
            // the UDP header: byte i is a high one when i is even
            sum = sum + (i % 2 == 0 ? {16'h0, b, 8'h00} : {24'h0, b});
        end
        sum = (sum & 32'hFFFF) + (sum >> 16);
        sum = (sum & 32'hFFFF) + (sum >> 16);
        return sum[15:0] == 16'hFFFF ? 16'hFFFF : ~sum[15:0];
    endfunction

    // A UDP datagram of len payload bytes to dst_ip and dst_port.
    // csum_mode: 0 a right checksum, 1 none (field zero), 2 a wrong
    // one. It is echoed when it is for the local IP and the echo
    // port, holds a payload, and its checksum is right or absent.
    task automatic send_udp(input integer len, input logic [31:0] dst_ip,
                            input logic [15:0] dst_port, input integer csum_mode);
        logic [15:0] cs;
        begin
            eth_header(1'b0, LOCAL_MAC, PEER_MAC, 16'h0800);
            for (int i = 14; i < 42 + len; i++) req[i] = 8'h00;
            req[14] = 8'h45;
            req[16] = 8'((28 + len) >> 8);
            req[17] = 8'(28 + len);
            req[18] = 8'($urandom);
            req[19] = 8'($urandom);
            req[22] = 8'd57;
            req[23] = 8'd17;
            for (int i = 0; i < 4; i++) begin
                req[26 + i] = PEER_IP[8*(3-i) +: 8];
                req[30 + i] = dst_ip[8*(3-i) +: 8];
            end
            cs = inet_csum(1'b0, 14, 20);
            req[24] = cs[15:8];
            req[25] = cs[7:0];
            req[34] = PEER_PORT[15:8];
            req[35] = PEER_PORT[7:0];
            req[36] = dst_port[15:8];
            req[37] = dst_port[7:0];
            req[38] = 8'((8 + len) >> 8);
            req[39] = 8'(8 + len);
            for (int i = 0; i < len; i++) req[42 + i] = 8'($urandom);
            cs = udp_csum(1'b0, len);
            if (csum_mode == 1) cs = 16'h0000;
            if (csum_mode == 2) cs = cs ^ 16'h0100;
            req[40] = cs[15:8];
            req[41] = cs[7:0];

            if (dst_ip == LOCAL_IP && dst_port == ECHO_PORT && len > 0 && csum_mode != 2) begin
                eth_header(1'b1, PEER_MAC, LOCAL_MAC, 16'h0800);
                for (int i = 14; i < 42 + len; i++) rpl[i] = 8'h00;
                rpl[14] = 8'h45;
                rpl[16] = 8'((28 + len) >> 8);
                rpl[17] = 8'(28 + len);
                rpl[20] = 8'h40;
                rpl[22] = 8'd64;
                rpl[23] = 8'd17;
                for (int i = 0; i < 4; i++) begin
                    rpl[26 + i] = LOCAL_IP[8*(3-i) +: 8];
                    rpl[30 + i] = PEER_IP[8*(3-i) +: 8];
                end
                cs = inet_csum(1'b1, 14, 20);
                rpl[24] = cs[15:8];
                rpl[25] = cs[7:0];
                rpl[34] = ECHO_PORT[15:8];
                rpl[35] = ECHO_PORT[7:0];
                rpl[36] = PEER_PORT[15:8];
                rpl[37] = PEER_PORT[7:0];
                rpl[38] = 8'((8 + len) >> 8);
                rpl[39] = 8'(8 + len);
                for (int i = 0; i < len; i++) rpl[42 + i] = req[42 + i];
                cs = udp_csum(1'b1, len);
                rpl[40] = cs[15:8];
                rpl[41] = cs[7:0];
                expect_reply(42 + len);
            end
            phy_send(42 + len, 1'b0, -1);
        end
    endtask

    //----------------------------------------------------------------
    // TCP client. One connection at a time: what it sent, what came
    // back, and the two sequence numbers.
    //----------------------------------------------------------------
    localparam int TCP_MAX = 8192;

    logic [7:0]  tcp_sent [0:TCP_MAX-1];  // bytes sent on the connection
    integer      tcp_sent_n   = 0;
    integer      tcp_echoed_n = 0;        // of them, echoed in order
    logic [15:0] cli_port     = 16'd0;    // 0: no connection
    logic [31:0] cli_seq;                 // next sequence number to send
    logic [31:0] cli_ack;                 // next one expected from the wrapper
    logic [31:0] srv_acked;               // highest acknowledgement received
    logic [15:0] srv_window;              // window of the last frame
    logic        syn_acked  = 1'b0;       // SYN-ACK received
    logic        fin_seen   = 1'b0;       // the wrapper's FIN received
    integer      tcp_frames = 0;          // TCP frames the wrapper sent
    integer      tcp_resets = 0;          // of them, resets to a knock
    logic [15:0] knock_port = 16'd0;      // source port of a segment a reset must answer
    logic [15:0] knock_dst;               // the port it was sent to
    logic [31:0] knock_ack;               // and the acknowledgement it must carry

    // One segment from src_port to dst_port on the wire. seq and ack
    // are the caller's; the payload is len random bytes, appended to
    // the connection's record when it is the connection's.
    task automatic tcp_send(input logic [15:0] src_port, input logic [15:0] dst_port,
                            input logic [31:0] seq, input logic [31:0] ack,
                            input logic [7:0] flags, input integer len, input logic [15:0] mss);
        tcp_hdr_t h;
        bytes_t   payload;
        bytes_t   f;
        begin
            h          = '0;
            h.dst_mac  = LOCAL_MAC;
            h.src_mac  = PEER_MAC;
            h.ip_id    = 16'($urandom);
            h.ttl      = 8'd57;
            h.src_ip   = PEER_IP;
            h.dst_ip   = LOCAL_IP;
            h.src_port = src_port;
            h.dst_port = dst_port;
            h.seq      = seq;
            h.ack      = ack;
            h.flags    = flags;
            h.window   = 16'd65535;
            h.mss      = mss;
            payload    = bytes_new(len);
            for (int i = 0; i < len; i++) begin
                payload[i] = 8'($urandom);
                if (src_port == cli_port) begin
                    tcp_sent[tcp_sent_n] = payload[i];
                    tcp_sent_n = tcp_sent_n + 1;
                end
            end
            f = build_frame(h, payload);
            for (int i = 0; i < f.size(); i++) req[i] = f[i];
            phy_send(f.size(), 1'b0, -1);
        end
    endtask

    // A TCP frame the wrapper sent, FCS stripped: parsed, checked
    // against the connection, and the connection moved on
    task automatic tcp_receive(input bytes_t f);
        tcp_hdr_t h;
        string    err;
        bit       ok;
        bytes_t   payload;
        begin
            parse_frame(f, h, err, ok);
            if (!ok) begin
                errors = errors + 1;
                $error("TCP frame %0d does not parse: %s", tcp_frames, err);
            end
            else if (h.dst_mac !== PEER_MAC || h.src_mac !== LOCAL_MAC ||
                     h.dst_ip !== PEER_IP || h.src_ip !== LOCAL_IP) begin
                errors = errors + 1;
                $error("TCP frame %0d: addresses %h %h %h %h", tcp_frames,
                       h.dst_mac, h.src_mac, h.dst_ip, h.src_ip);
            end
            else if (knock_port != 16'd0 && h.dst_port === knock_port) begin
                // The answer to a segment no connection takes
                // It leaves from the port that was knocked on: a client
                // drops a reset from any other
                if (h.flags !== (F_RST | F_ACK) || h.seq !== 32'd0 || h.ack !== knock_ack ||
                    h.src_port !== knock_dst) begin
                    errors = errors + 1;
                    $error("reset to port %0d: from port %0d, flags %s seq %0d ack %h; %0d and %h expected",
                           knock_port, h.src_port, flags_str(h.flags), h.seq, h.ack,
                           knock_dst, knock_ack);
                end
                tcp_resets = tcp_resets + 1;
                knock_port = 16'd0;
            end
            else if (cli_port == 16'd0 || h.dst_port !== cli_port || h.src_port !== ECHO_PORT) begin
                errors = errors + 1;
                $error("TCP frame %0d from port %0d to port %0d, flags %s, and none was owed",
                       tcp_frames, h.src_port, h.dst_port, flags_str(h.flags));
            end
            else if (!syn_acked) begin
                if (h.flags !== (F_SYN | F_ACK) || h.ack !== cli_seq || h.mss === 16'd0) begin
                    errors = errors + 1;
                    $error("SYN-ACK: flags %s ack %h mss %0d", flags_str(h.flags), h.ack, h.mss);
                end
                cli_ack    = h.seq + 32'd1;
                srv_acked  = h.ack;
                srv_window = h.window;
                syn_acked  = 1'b1;
            end
            else begin
                payload = frame_payload(f);
                if ((h.flags & ~(F_ACK | F_PSH | F_FIN)) != 8'h00 || !h.flags[4]) begin
                    errors = errors + 1;
                    $error("TCP frame %0d: flags %s on an open connection",
                           tcp_frames, flags_str(h.flags));
                end
                if (h.seq !== cli_ack) begin
                    errors = errors + 1;
                    $error("TCP frame %0d: sequence %h, %h expected", tcp_frames, h.seq, cli_ack);
                end
                if (seq_lt(cli_seq, h.ack) || seq_lt(h.ack, srv_acked)) begin
                    errors = errors + 1;
                    $error("TCP frame %0d: acknowledges %h, after %h and with %h sent",
                           tcp_frames, h.ack, srv_acked, cli_seq);
                end
                else begin
                    srv_acked = h.ack;
                end
                srv_window = h.window;
                if (fin_seen && (payload.size() != 0 || h.flags[0])) begin
                    errors = errors + 1;
                    $error("TCP frame %0d: %0d bytes, flags %s after the wrapper's FIN",
                           tcp_frames, payload.size(), flags_str(h.flags));
                end
                if (tcp_echoed_n + payload.size() > tcp_sent_n) begin
                    errors = errors + 1;
                    $error("TCP frame %0d: %0d bytes echoed with %0d owed", tcp_frames,
                           payload.size(), tcp_sent_n - tcp_echoed_n);
                end
                else begin
                    for (int i = 0; i < payload.size(); i++) begin
                        if (payload[i] !== tcp_sent[tcp_echoed_n + i]) begin
                            errors = errors + 1;
                            $error("TCP frame %0d: echoed byte %0d is 0x%02x, 0x%02x sent",
                                   tcp_frames, tcp_echoed_n + i, payload[i],
                                   tcp_sent[tcp_echoed_n + i]);
                        end
                    end
                    tcp_echoed_n = tcp_echoed_n + payload.size();
                end
                cli_ack = cli_ack + 32'(payload.size());
                if (h.flags[0]) begin
                    // The close comes back behind every byte, as it was sent
                    if (tcp_echoed_n != tcp_sent_n) begin
                        errors = errors + 1;
                        $error("FIN with %0d bytes still owed", tcp_sent_n - tcp_echoed_n);
                    end
                    fin_seen = 1'b1;
                    cli_ack  = cli_ack + 32'd1;
                end
            end
            tcp_frames = tcp_frames + 1;
        end
    endtask

    // The PHY's transmit side: with its TXC delay on, it samples the
    // pins 2 ns after each edge of the clock it is given
    logic [7:0] cap [0:MAX_FRAME+15];  // frame being captured, preamble included
    integer     cap_n = 0;
    logic [3:0] tx_low;                // nibble of the rising edge
    logic       tx_en_m;               // TX_CTL of the rising edge
    integer     tx_frames = 0;

    // A captured frame is the TCP echo's: IPv4, protocol 6
    function automatic logic cap_is_tcp;
        return TCP && cap_n >= 8 + 64 && cap[8 + 12] === 8'h08 && cap[8 + 13] === 8'h00 &&
               cap[8 + 23] === 8'd6;
    endfunction

    // A TCP frame: preamble and FCS checked here, the rest by the client
    task automatic check_tcp;
        logic [31:0] c;
        bytes_t      f;
        begin
            c = 32'hFFFFFFFF;
            for (int i = 8; i < cap_n - 4; i++) c = crc_byte(c, cap[i]);
            c = ~c;
            for (int i = 0; i < 8; i++) begin
                if (cap[i] !== (i < 7 ? 8'h55 : 8'hD5)) begin
                    errors = errors + 1;
                    $error("TCP frame %0d: preamble byte %0d is 0x%02x", tcp_frames, i, cap[i]);
                end
            end
            if ({cap[cap_n-1], cap[cap_n-2], cap[cap_n-3], cap[cap_n-4]} !== c) begin
                errors = errors + 1;
                $error("TCP frame %0d: wrong FCS", tcp_frames);
            end
            f = bytes_new(cap_n - 12);
            for (int i = 0; i < cap_n - 12; i++) f[i] = cap[8 + i];
            tcp_receive(f);
        end
    endtask

    task automatic check_reply;
        integer base;
        begin
            tx_frames = tx_frames + 1;
            if (cap_is_tcp()) begin
                check_tcp;
            end
            else if (rep_checked >= rep_expected) begin
                errors = errors + 1;
                $error("a frame of %0d bytes was sent and none was owed", cap_n);
            end
            else begin
                base = rep_checked * MAX_FRAME;
                if (cap_n !== rep_len[rep_checked] + 8) begin
                    errors = errors + 1;
                    $error("reply %0d: %0d bytes on the wire, %0d expected",
                           rep_checked, cap_n, rep_len[rep_checked] + 8);
                end
                else begin
                    for (int i = 0; i < cap_n; i++) begin
                        if (cap[i] !== (i < 7 ? 8'h55 : i == 7 ? 8'hD5 : rep_data[base + i - 8])) begin
                            errors = errors + 1;
                            $error("reply %0d: wire byte %0d is 0x%02x", rep_checked, i, cap[i]);
                        end
                    end
                end
                rep_checked = rep_checked + 1;
            end
        end
    endtask

    always @(posedge phy_txc) begin
        #(RXC_NS / 4);
        tx_low  = phy_txd;
        tx_en_m = phy_tx_ctl;
    end

    always @(negedge phy_txc) begin
        #(RXC_NS / 4);
        if (tx_en_m === 1'b1) begin
            if (phy_tx_ctl !== 1'b1) begin
                errors = errors + 1;
                $error("TX_ER on wire byte %0d of a frame", cap_n);
            end
            if (cap_n < MAX_FRAME + 16) begin
                cap[cap_n] = {phy_txd, tx_low};
                cap_n      = cap_n + 1;
            end
        end
        else begin
            if (tx_en_m === 1'b0 && phy_tx_ctl !== 1'b0) begin
                errors = errors + 1;
                $error("TX_ER with no frame on the wire");
            end
            if (cap_n > 0) begin
                check_reply;
                cap_n = 0;
            end
        end
    end

    // Waits for every reply owed, at most a frame time and a margin
    task automatic wait_replies(input string what);
        integer spent;
        begin
            spent = 0;
            while (rep_checked < rep_expected && spent < 6000) begin
                @(posedge phy_rxc);
                spent = spent + 1;
            end
            if (rep_checked !== rep_expected) begin
                errors = errors + 1;
                $error("%s: %0d replies came back, %0d owed", what, rep_checked, rep_expected);
            end
        end
    endtask

    // One exchange alone, and the two activity LEDs around it
    task automatic ping_alone(input integer len);
        integer rx_before;
        integer tx_before;
        begin
            rx_before = rx_flashes;
            tx_before = tx_flashes;
            // The receive flash is checked once the request is in: the
            // longest reply outlasts it
            send_ping(len, LOCAL_IP, 1'b0, -1);
            expect_led(1, 1'b1, "frame received");
            wait_replies("echo request");
            expect_led(2, 1'b1, "frame sent");
            #(2 * ETH_FLASH_NS);
            expect_led(1, 1'b0, "frame received flash over");
            expect_led(2, 1'b0, "frame sent flash over");
            if (rx_flashes !== rx_before + 1 || tx_flashes !== tx_before + 1) begin
                errors = errors + 1;
                $error("echo of %0d bytes: %0d receive and %0d transmit flashes",
                       len, rx_flashes - rx_before, tx_flashes - tx_before);
            end
        end
    endtask

    // One datagram alone, echoed, with one flash of each LED
    task automatic udp_alone(input integer len, input integer csum_mode);
        integer rx_before;
        integer tx_before;
        begin
            rx_before = rx_flashes;
            tx_before = tx_flashes;
            send_udp(len, LOCAL_IP, ECHO_PORT, csum_mode);
            wait_replies("UDP datagram");
            #(2 * ETH_FLASH_NS);
            if (rx_flashes !== rx_before + 1 || tx_flashes !== tx_before + 1) begin
                errors = errors + 1;
                $error("datagram of %0d bytes: %0d receive and %0d transmit flashes",
                       len, rx_flashes - rx_before, tx_flashes - tx_before);
            end
        end
    endtask

    integer silent_rx_before;  // receive flashes before an unanswered frame

    // Waits, a frame at a time, for the connection to reach a state
    localparam int TCP_WAIT = 60000;  // clocks: a delayed acknowledgement and a long frame

    task automatic tcp_wait_syn_ack;
        integer spent;
        begin
            spent = 0;
            while (!syn_acked && spent < TCP_WAIT) begin
                @(posedge phy_rxc);
                spent = spent + 1;
            end
            if (!syn_acked) begin
                errors = errors + 1;
                $error("no SYN-ACK");
            end
        end
    endtask

    // Everything sent is acknowledged and echoed
    task automatic tcp_wait_echo(input string what);
        integer spent;
        begin
            spent = 0;
            while ((tcp_echoed_n != tcp_sent_n || srv_acked !== cli_seq) && spent < TCP_WAIT) begin
                @(posedge phy_rxc);
                spent = spent + 1;
            end
            if (tcp_echoed_n != tcp_sent_n || srv_acked !== cli_seq) begin
                errors = errors + 1;
                $error("%s: %0d bytes echoed of %0d, acknowledged %h of %h", what,
                       tcp_echoed_n, tcp_sent_n, srv_acked, cli_seq);
            end
        end
    endtask

    task automatic tcp_wait_reset(input string what);
        integer spent;
        begin
            spent = 0;
            while (knock_port != 16'd0 && spent < TCP_WAIT) begin
                @(posedge phy_rxc);
                spent = spent + 1;
            end
            if (knock_port != 16'd0) begin
                errors = errors + 1;
                $error("%s: no reset", what);
                knock_port = 16'd0;
            end
        end
    endtask

    // A SYN nothing may accept: answered by a reset that acknowledges it
    task automatic tcp_knock(input logic [15:0] src_port, input logic [15:0] dst_port,
                             input string what);
        logic [31:0] seq;
        begin
            seq        = $urandom;
            knock_ack  = seq + 32'd1;
            knock_port = src_port;
            knock_dst  = dst_port;
            tcp_send(src_port, dst_port, seq, 32'd0, F_SYN, 0, 16'd1460);
            tcp_wait_reset(what);
        end
    endtask

    task automatic tcp_open(input logic [15:0] port);
        begin
            cli_port     = port;
            cli_seq      = $urandom;
            syn_acked    = 1'b0;
            fin_seen     = 1'b0;
            tcp_sent_n   = 0;
            tcp_echoed_n = 0;
            tcp_send(cli_port, ECHO_PORT, cli_seq, 32'd0, F_SYN, 0, 16'd1460);
            cli_seq = cli_seq + 32'd1;
            tcp_wait_syn_ack;
            tcp_send(cli_port, ECHO_PORT, cli_seq, cli_ack, F_ACK, 0, 16'd0);
        end
    endtask

    // One segment of len bytes, its echo, and the acknowledgement of it
    task automatic tcp_data(input integer len);
        begin
            if (int'(srv_window) < len) begin
                errors = errors + 1;
                $error("window of %0d bytes before a segment of %0d", srv_window, len);
            end
            tcp_send(cli_port, ECHO_PORT, cli_seq, cli_ack, F_ACK | F_PSH, len, 16'd0);
            cli_seq = cli_seq + 32'(len);
            tcp_wait_echo($sformatf("segment of %0d bytes", len));
            tcp_send(cli_port, ECHO_PORT, cli_seq, cli_ack, F_ACK, 0, 16'd0);
        end
    endtask

    // One segment and its echo, which is left unacknowledged
    task automatic tcp_data_held(input integer len);
        begin
            tcp_send(cli_port, ECHO_PORT, cli_seq, cli_ack, F_ACK | F_PSH, len, 16'd0);
            cli_seq = cli_seq + 32'(len);
            tcp_wait_echo($sformatf("segment of %0d bytes", len));
        end
    endtask

    // The client closes; the wrapper acknowledges and closes in turn
    task automatic tcp_close;
        integer spent;
        begin
            tcp_send(cli_port, ECHO_PORT, cli_seq, cli_ack, F_FIN | F_ACK, 0, 16'd0);
            cli_seq = cli_seq + 32'd1;
            spent   = 0;
            while ((!fin_seen || srv_acked !== cli_seq) && spent < TCP_WAIT) begin
                @(posedge phy_rxc);
                spent = spent + 1;
            end
            if (!fin_seen || srv_acked !== cli_seq) begin
                errors = errors + 1;
                $error("close: FIN received %b, acknowledged %h of %h", fin_seen, srv_acked, cli_seq);
            end
            tcp_send(cli_port, ECHO_PORT, cli_seq, cli_ack, F_ACK, 0, 16'd0);
            // Nothing more is owed on that connection
            #(2 * ETH_FLASH_NS);
            cli_port = 16'd0;
        end
    endtask

    integer tcp_frames_before;
    logic [31:0] held_ack;  // acknowledgement number kept back by the client

    task automatic tcp_tests;
        begin
            // A SYN for another port, before any connection
            tcp_knock(16'd40001, ECHO_PORT + 16'd1, "SYN for another port");

            // One connection: segments either side of the beat and of
            // the minimum frame (6 bytes), and the largest
            tcp_open(16'd50123);
            tcp_data(1);
            tcp_data(5);
            tcp_data(6);
            tcp_data(7);
            tcp_data(8);
            tcp_data(9);
            tcp_data(100);
            // A ping and a second client in the middle of it
            send_ping(48, LOCAL_IP, 1'b0, -1);
            wait_replies("echo request on an open connection");
            tcp_knock(16'd40002, ECHO_PORT, "second client");
            tcp_data(1460);
            tcp_data(33);
            // Two segments with the minimum gap, echoed in order
            tcp_send(cli_port, ECHO_PORT, cli_seq, cli_ack, F_ACK | F_PSH, 300, 16'd0);
            cli_seq = cli_seq + 32'd300;
            tcp_send(cli_port, ECHO_PORT, cli_seq, cli_ack, F_ACK | F_PSH, 11, 16'd0);
            cli_seq = cli_seq + 32'd11;
            tcp_wait_echo("two segments in a row");
            tcp_send(cli_port, ECHO_PORT, cli_seq, cli_ack, F_ACK, 0, 16'd0);

            // The echo wire stalled: a segment whose echo is left
            // unacknowledged stays in the transmit ring, which the
            // next one then fills. Its last bytes wait on the wire
            // until the acknowledgement frees the ring, and must not
            // be lost there.
            held_ack = cli_ack;
            tcp_data_held(1460);
            // The second segment must not acknowledge the echo either
            tcp_send(cli_port, ECHO_PORT, cli_seq, held_ack, F_ACK | F_PSH, 1460, 16'd0);
            cli_seq = cli_seq + 32'd1460;
            repeat (4000) @(posedge phy_rxc);
            tcp_send(cli_port, ECHO_PORT, cli_seq, cli_ack, F_ACK, 0, 16'd0);
            tcp_wait_echo("segment behind a full ring");
            tcp_send(cli_port, ECHO_PORT, cli_seq, cli_ack, F_ACK, 0, 16'd0);
            tcp_close;

            // The port is free again
            tcp_open(16'd50124);
            tcp_data(64);
            tcp_close;

            // A datagram to the echo port is not this transport's
            tcp_frames_before = tcp_frames;
            silent_rx_before  = rx_flashes;
            send_udp(64, LOCAL_IP, ECHO_PORT, 0);
            rep_expected = rep_expected - 1;
            expect_silence("UDP datagram with the TCP echo", 1'b1);
        end
    endtask


    // A frame that must stay unanswered: what has to follow is sent
    // by the caller, this waits long enough for a reply to show
    task automatic expect_silence(input string what, input logic rx_flash);
        integer frames_before;
        begin
            frames_before = tx_frames;
            #(2 * ETH_FLASH_NS);
            if (tx_frames !== frames_before || led[2] !== 1'b0) begin
                errors = errors + 1;
                $error("%s: a frame was sent", what);
            end
            if (rx_flash !== (rx_flashes != silent_rx_before)) begin
                errors = errors + 1;
                $error("%s: receive LED flashed %0d times", what, rx_flashes - silent_rx_before);
            end
            silent_rx_before = rx_flashes;
        end
    endtask

    realtime eth_beat_time;
    realtime eth_beat_ns;
    logic    led3_before;

    // The Ethernet logic must still be in reset when the MMCM locks:
    // a reset that did not wait for the lock would have fallen by then
    always @(posedge xcku5p_fmc_bringup_inst.eth_locked) begin
        if (xcku5p_fmc_bringup_inst.eth_sreset !== 1'b1) begin
            errors = errors + 1;
            $error("Ethernet reset released before the MMCM locked");
        end
    end

    integer mmcm_rst_cycles;
    integer mmcm_rst_pulses;
    logic   mmcm_rst_last;

    task automatic ethernet_tests;
        begin
            $display("xcku5p_fmc_bringup_tb: Ethernet");
            eth_phase  = 1'b1;
            phy_rxd    = 4'hD;
            phy_rx_ctl = 1'b0;

            // RXC is stopped, as with no link: the MMCM cannot lock and
            // is reset once per retry period, sixteen cycles each time
            mmcm_rst_cycles = 0;
            mmcm_rst_pulses = 0;
            @(negedge xcku5p_fmc_bringup_inst.eth_mmcm_rst);
            repeat (4 << ETH_RELOCK_W) begin
                @(posedge sys_clk_p);
                mmcm_rst_last = xcku5p_fmc_bringup_inst.eth_mmcm_rst;
                #1;
                if (xcku5p_fmc_bringup_inst.eth_mmcm_rst) mmcm_rst_cycles = mmcm_rst_cycles + 1;
                if (xcku5p_fmc_bringup_inst.eth_mmcm_rst && !mmcm_rst_last) mmcm_rst_pulses = mmcm_rst_pulses + 1;
            end
            if (mmcm_rst_pulses != 4 || mmcm_rst_cycles != 64) begin
                errors = errors + 1;
                $error("MMCM reset without RXC: %0d pulses, %0d cycles, 4 and 64 expected",
                       mmcm_rst_pulses, mmcm_rst_cycles);
            end
            if (xcku5p_fmc_bringup_inst.eth_locked) begin
                errors = errors + 1;
                $error("MMCM locked without RXC");
            end

            // With RXC it locks within a retry period and is left alone
            rxc_run = 1'b1;
            #((2 << ETH_RELOCK_W) * CLK_NS);
            if (!xcku5p_fmc_bringup_inst.eth_locked) begin
                errors = errors + 1;
                $error("MMCM not locked two retry periods after RXC started");
            end
            mmcm_rst_cycles = 0;
            repeat (4 << ETH_RELOCK_W) begin
                @(posedge sys_clk_p);
                #1;
                if (xcku5p_fmc_bringup_inst.eth_mmcm_rst) mmcm_rst_cycles = mmcm_rst_cycles + 1;
            end
            if (mmcm_rst_cycles != 0) begin
                errors = errors + 1;
                $error("MMCM reset %0d cycles while locked", mmcm_rst_cycles);
            end

            // LED4 is the Ethernet clock's heartbeat, and a key inverts it
            @(posedge led[3]);
            eth_beat_time = $realtime;
            @(posedge led[3]);
            eth_beat_ns = $realtime - eth_beat_time;
            if (eth_beat_ns != ETH_BEAT_NS) begin
                errors = errors + 1;
                $error("Ethernet heartbeat period %0.1f ns, %0.1f expected",
                       eth_beat_ns, ETH_BEAT_NS);
            end
            #(10 * CLK_NS);
            led3_before = led[3];
            key_n[2]    = 1'b0;
            #(10 * CLK_NS);
            expect_led(3, !led3_before, "key held over the Ethernet heartbeat");
            key_n[2]    = 1'b1;
            #(10 * CLK_NS);
            expect_led(3, led3_before, "key released over the Ethernet heartbeat");

            // ARP, then echo requests either side of the minimum frame
            // (26 message bytes) and of the beat, and the largest
            send_arp(LOCAL_IP);
            wait_replies("ARP request");
            #(2 * ETH_FLASH_NS);
            ping_alone(8);
            ping_alone(9);
            ping_alone(25);
            ping_alone(26);
            ping_alone(27);
            ping_alone(30);
            ping_alone(31);
            ping_alone(64);
            ping_alone(1480);

            // Three requests with the minimum gap: three replies
            send_ping(64, LOCAL_IP, 1'b0, -1);
            send_ping(17, LOCAL_IP, 1'b0, -1);
            send_ping(100, LOCAL_IP, 1'b0, -1);
            wait_replies("three requests in a row");
            #(2 * ETH_FLASH_NS);

            // Unanswered. The receive LED is the MAC's: it flashes for
            // any frame taken without RX_ER, the FCS is checked later
            silent_rx_before = rx_flashes;
            send_ping(64, LOCAL_IP, 1'b1, -1);
            expect_silence("wrong FCS", 1'b1);
            send_ping(64, LOCAL_IP, 1'b0, 40);
            expect_silence("RX_ER on a byte", 1'b0);
            send_ping(64, LOCAL_IP ^ 32'h100, 1'b0, -1);
            expect_silence("echo request for another IP", 1'b1);
            send_arp(LOCAL_IP ^ 32'h1);
            expect_silence("ARP request for another IP", 1'b1);

            if (TCP) begin
                tcp_tests;
            end
            else begin
                // UDP echo: payloads either side of the beat, of the
                // minimum frame (18 bytes) and the largest unfragmented
                // one, then one without a checksum
                udp_alone(1, 0);
                udp_alone(6, 0);
                udp_alone(7, 0);
                udp_alone(8, 0);
                udp_alone(17, 0);
                udp_alone(18, 0);
                udp_alone(19, 0);
                udp_alone(1472, 0);
                udp_alone(33, 1);

                // A ping between two datagrams, minimum gap: three frames
                send_udp(64, LOCAL_IP, ECHO_PORT, 0);
                send_ping(48, LOCAL_IP, 1'b0, -1);
                send_udp(5, LOCAL_IP, ECHO_PORT, 0);
                wait_replies("datagram, ping, datagram in a row");
                #(2 * ETH_FLASH_NS);

                // Datagrams nothing answers
                silent_rx_before = rx_flashes;
                send_udp(64, LOCAL_IP, ECHO_PORT + 16'd1, 0);
                expect_silence("datagram for another port", 1'b1);
                send_udp(64, LOCAL_IP, ECHO_PORT, 2);
                expect_silence("datagram with a wrong checksum", 1'b1);
                send_udp(64, LOCAL_IP ^ 32'h100, ECHO_PORT, 0);
                expect_silence("datagram for another IP", 1'b1);
                send_udp(0, LOCAL_IP, ECHO_PORT, 0);
                expect_silence("datagram without payload", 1'b1);

                // A SYN to the echo port is not this transport's
                silent_rx_before = rx_flashes;
                tcp_send(16'd50123, ECHO_PORT, 32'd1000, 32'd0, F_SYN, 0, 16'd1460);
                expect_silence("TCP SYN with the UDP echo", 1'b1);
            end

            // KEY1 silences the endpoint, which comes back after it
            key_n[0] = 1'b0;
            #(40 * RXC_NS);
            // and it resets the MMCM, which loses its lock
            if (!xcku5p_fmc_bringup_inst.eth_mmcm_rst || xcku5p_fmc_bringup_inst.eth_locked) begin
                errors = errors + 1;
                $error("KEY1 held: MMCM reset %b, locked %b, 1 and 0 expected",
                       xcku5p_fmc_bringup_inst.eth_mmcm_rst, xcku5p_fmc_bringup_inst.eth_locked);
            end
            send_arp(LOCAL_IP ^ 32'h1);
            send_ping(64, LOCAL_IP ^ 32'h100, 1'b0, -1);
            // The same two frames, now for this endpoint, and dropped
            // from the replies owed since it is held in reset
            send_arp(LOCAL_IP);
            send_ping(40, LOCAL_IP, 1'b0, -1);
            rep_expected = rep_expected - 2;
            #(2 * ETH_FLASH_NS);
            if (tx_frames - tcp_frames !== rep_checked || rep_checked !== rep_expected) begin
                errors = errors + 1;
                $error("a frame was sent during reset");
            end
            key_n[0] = 1'b1;
            #(80 * RXC_NS);
            send_arp(LOCAL_IP);
            wait_replies("ARP request after reset");
            #(2 * ETH_FLASH_NS);
            ping_alone(56);
            if (TCP) begin
                tcp_open(16'd50125);
                tcp_data(100);
                tcp_close;
            end
            else begin
                udp_alone(100, 0);
            end

            // One ARP reply, nine echoes alone, three in a row, and
            // the two after the reset; with UDP nine datagrams alone,
            // three frames in a row and one after the reset, with TCP
            // one echo on the open connection. The TCP frames are
            // counted apart: two resets, and at least a SYN-ACK, an
            // echo per segment and a FIN on each of three connections.
            if (rep_expected !== (TCP ? 16 : 28) || rep_checked !== rep_expected ||
                tx_frames - tcp_frames !== rep_expected) begin
                errors = errors + 1;
                $error("%0d replies checked, %0d owed, %0d frames sent, %0d of them TCP",
                       rep_checked, rep_expected, tx_frames, tcp_frames);
            end
            $display("xcku5p_fmc_bringup_tb: %s echo, %0d frames sent, %0d of them TCP",
                     TCP ? "TCP" : "UDP", tx_frames, tcp_frames);
            if (TCP ? (tcp_resets !== 2 || tcp_frames < 2 + 3 * 2 + 13) : tcp_frames !== 0) begin
                errors = errors + 1;
                $error("%0d TCP frames, %0d of them resets", tcp_frames, tcp_resets);
            end
        end
    endtask

    integer k;

    initial begin
        key_n     = 4'b1111;
        host_tx   = 1'b1;
        host_rate = HOST_NOMINAL;

        // Out of power-on: the line idles high, the key LED is off,
        // and the heartbeat runs at the divider's period
        #(3 * BEAT_NS);
        if (host_rx !== 1'b1) begin
            errors = errors + 1;
            $error("transmit line not idle high after power-on");
        end
        expect_led(3, 1'b0, "no key held");
        if (beat_ns != BEAT_NS) begin
            errors = errors + 1;
            $error("heartbeat period %0.1f ns, %0.1f expected", beat_ns, BEAT_NS);
        end

        // The host, at the nominal rate and 2 % either side
        uart_tests(HOST_NOMINAL, 8);
        uart_tests(HOST_FAST,    8);
        uart_tests(HOST_SLOW,    8);

        // LED4 follows KEY2, KEY3 and KEY4, one at a time
        for (k = 1; k < 4; k = k + 1) begin
            key_n[k] = 1'b0;
            #(10 * CLK_NS);
            expect_led(3, 1'b1, "key held");
            key_n[k] = 1'b1;
            #(10 * CLK_NS);
            expect_led(3, 1'b0, "key released");
        end

        // KEY1 is the reset and nothing else: no key LED, heartbeat
        // held low, and a byte sent meanwhile is not echoed
        host_rate = HOST_NOMINAL;
        key_n[0]  = 1'b0;
        #(20 * CLK_NS);
        expect_led(3, 1'b0, "reset key held");
        beat_time = $realtime;
        beat_ns   = 0.0;
        host_send(8'h5A, 1'b0);
        #(12 * BIT_NS);
        expect_echoes("byte sent during reset");
        expect_led(0, 1'b0, "heartbeat during reset");
        if (beat_ns != 0.0) begin
            errors = errors + 1;
            $error("heartbeat ran during reset");
        end
        if (host_rx !== 1'b1) begin
            errors = errors + 1;
            $error("transmit line not idle high during reset");
        end

        // Released: the heartbeat and the echo come back
        key_n[0] = 1'b1;
        #(3 * BEAT_NS);
        if (beat_ns != BEAT_NS) begin
            errors = errors + 1;
            $error("heartbeat period %0.1f ns after reset, %0.1f expected", beat_ns, BEAT_NS);
        end
        single_byte(8'h3C);

        if (sent_n == 0 || mon_n !== sent_n) begin
            errors = errors + 1;
            $error("%0d bytes came back, %0d sent", mon_n, sent_n);
        end
        if (rx_flashes !== sent_n || tx_flashes !== sent_n) begin
            errors = errors + 1;
            $error("%0d receive and %0d transmit flashes for %0d bytes",
                   rx_flashes, tx_flashes, sent_n);
        end

        // The PHY's receive clock starts here
        ethernet_tests;

        if (errors == 0)
          $display("xcku5p_fmc_bringup_tb: ALL TESTS PASSED");
        else
          $display("xcku5p_fmc_bringup_tb: %0d ERROR(S)", errors);
        $finish;
    end

    // Watchdog: the whole sequence is about sixty byte times and a
    // few dozen frames, well under ten milliseconds
    initial begin
        #20000000;
        errors = errors + 1;
        $error("watchdog: %0d bytes came back, %0d sent", mon_n, sent_n);
        $display("xcku5p_fmc_bringup_tb: %0d ERROR(S)", errors);
        $finish;
    end

endmodule

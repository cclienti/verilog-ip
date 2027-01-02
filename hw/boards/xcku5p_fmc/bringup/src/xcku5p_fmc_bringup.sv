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
// Title         : XCKU5P-FMC Board Bring-up
//-----------------------------------------------------------------------------
// File          : xcku5p_fmc_bringup.sv
// Author        : Christophe Clienti <cclienti@wavecruncher.net>
// Created       : 2026-12-31
// Last modified : 2027-01-01
//-----------------------------------------------------------------------------
// Description: First design for the OpenSourceSDRLab XCKU5P-FMC board.
// It exists to prove the board's basic resources and this repository's
// flow on the part, nothing more: the 200 MHz differential oscillator,
// the four LEDs, the four keys, the UART behind the FT2232HQ of the
// USB debug port, and the Gigabit Ethernet port.
//
// What each resource shows once the bitstream is loaded:
//
//   - LED1 blinks at about 1.5 Hz: the oscillator runs and is 200 MHz.
//   - Characters typed on the serial port, 115200 baud 8N1, come back:
//     both UART pins are the right way round, and the baud rate being
//     derived from SYSTEM_FREQ, the clock frequency is right as well.
//     LED2 flashes on every byte received, LED3 on every byte sent.
//   - LED4 is lit while KEY2, KEY3 or KEY4 is held.
//   - KEY1 is the reset: held, the heartbeat stops and nothing is
//     echoed.
//   - On a gigabit link the board answers ARP and ping at LOCAL_IP,
//     and echoes on ECHO_PORT: every UDP datagram back to its sender
//     with ETH_TRANSPORT at 17, every byte of one TCP connection at a
//     time with ETH_TRANSPORT at 6.
//     LED4 blinks at about 1.9 Hz while the PHY's receive clock runs
//     and the MMCM behind it is locked, a key then inverting it; LED2
//     also flashes on every frame the MAC receives without error, and
//     LED3 on every frame it sends.
//
// Ethernet. The PHY is an RTL8211F on RGMII, in the 1.8 V bank 66. Its
// straps, read on the schematic, turn on both of its internal clock
// delays: it sends RXC 2 ns after the receive data, so in the middle of
// each nibble, and expects TXC on the edges of the transmit data, which
// it delays itself. The FPGA therefore captures the receive pins on the
// edges of RXC and sends TXC as a copy of its transmit clock, through
// the same kind of output register as the data.
//
// The whole Ethernet datapath runs on RXC, the transmit side included:
// one clock domain, no crossing, and TXC at the PHY's own frequency. An
// MMCM sits on RXC only to place the clock at the pin registers, which
// the 1.2 ns the PHY leaves either side of an edge does not forgive; it
// multiplies by nothing. Nothing else here runs on that clock, so a
// link down, or a PHY that stops RXC, stalls the Ethernet part alone.
//
// Gigabit only: the MACs take one byte per clock. At 10 or 100 Mb/s the
// PHY repeats each nibble on both edges and no frame is recognized.
//
// The datapath is the 64-bit one: the receive MAC gives bytes, an
// upsizer packs them eight to a beat for
// the endpoint, and a downsizer unpacks its frames for the transmit
// MAC. The endpoint is axi_stream_eth_udp_endpoint_64b or
// axi_stream_eth_tcp_endpoint_64b, as ETH_TRANSPORT says: the 64-bit
// endpoint carries one transport, so the board has one of the two at
// a time. Either way the endpoint's application output is wired back
// to its application input, and that wire is the whole echo server:
// for UDP the peer it names becomes the destination, for TCP the
// close token travels in the stream, so the connection closes when
// the client closes it. The
// endpoint hands over one beat every eight clocks, which is the rate
// of the wire: the transmit MAC never waits for a byte. MDIO is not
// driven: the PHY runs on its straps and on auto-negotiation.
//
// The keys read low when pressed and the LEDs light on a high level.
// Both polarities are taken from the vendor's example designs and
// were confirmed on the board with this design.
//
// The echo holds one byte: a byte that arrives while the previous one
// is still being sent waits in a register. One byte is all it holds:
// a host that keeps sending faster than this transmitter drains ends
// up overwriting it, since nothing stops a UART without flow control.
// At 2 % fast that is about fifty back-to-back frames by the
// arithmetic, a fifth of a bit time lost per frame; not simulated.

`timescale 1 ns / 100 ps

module xcku5p_fmc_bringup
#(
    parameter int SYSTEM_FREQ = 200_000_000,  // sys_clk frequency in Hz
    parameter int BAUD_RATE   = 115_200,      // UART baud rate, 8N1
    parameter int BEAT_W      = 27,           // heartbeat divider, ~1.5 Hz blink
    parameter int STRETCH_W   = 24,           // activity stretch, ~84 ms

    parameter logic [47:0] LOCAL_MAC = 48'h02_12_34_56_78_9B,       // locally administered
    parameter logic [31:0] LOCAL_IP  = {8'd192, 8'd168, 8'd90, 8'd43},
    parameter logic [7:0]  ETH_TRANSPORT = 8'd17,                   // echo over UDP (17) or TCP (6)
    parameter logic [15:0] ECHO_PORT = 16'd7,                       // echo, RFC 862
    parameter int ETH_BEAT_W    = 26,         // Ethernet clock heartbeat, ~1.9 Hz blink
    parameter int ETH_STRETCH_W = 23,         // frame activity stretch, ~67 ms
    parameter int ETH_RELOCK_W  = 18          // MMCM retry period without lock, ~1.3 ms
)
(
    input logic        sys_clk_p,  // 200 MHz oscillator, T24
    input logic        sys_clk_n,  // 200 MHz oscillator, U24

    input logic [3:0]  key_n,      // KEY1..KEY4, low when pressed; KEY1 is the reset

    input logic        uart_rx,    // FPGA_UART_RX, from the FT2232HQ
    output logic       uart_tx,    // FPGA_UART_TX, to the FT2232HQ

    // RTL8211F, RGMII
    input logic        phy_rxc,    // receive clock, 125 MHz on a gigabit link
    input logic        phy_rx_ctl, // RX_DV on the rising edge, RX_DV xor RX_ER on the falling
    input logic [3:0]  phy_rxd,    // low nibble on the rising edge, high on the falling
    output logic       phy_txc,    // transmit clock, a copy of the receive clock
    output logic       phy_tx_ctl, // TX_EN on the rising edge, TX_EN xor TX_ER on the falling
    output logic [3:0] phy_txd,    // low nibble on the rising edge, high on the falling

    // LED1..LED4: heartbeat, byte or frame received, byte or frame
    // sent, KEY2..KEY4 held xor Ethernet clock heartbeat
    output logic [3:0] led
);

    //-------------------------------------------
    // Clock: the differential oscillator onto a
    // global buffer, the clock of everything but
    // the Ethernet part
    //-------------------------------------------
    logic clock;  // 200 MHz system clock

`ifdef SYNTHESIS
    logic sys_clk;  // oscillator after the differential input buffer

    IBUFDS sys_clk_ibufds
    (
        .I  (sys_clk_p),
        .IB (sys_clk_n),
        .O  (sys_clk)
    );

    BUFG sys_clk_bufg
    (
        .I (sys_clk),
        .O (clock)
    );
`else
    assign clock = sys_clk_p;

    // Read here so that the port is not left unused out of synthesis
    logic unused_sys_clk_n;
    assign unused_sys_clk_n = sys_clk_n;
`endif

    //-------------------------------------------
    // Reset: the init values cover power-on, and
    // KEY1 goes through a shift register that
    // synchronizes it and holds the reset eight
    // cycles past its release
    //-------------------------------------------
    logic [7:0] rst_shift = '1;    // KEY1 synchronizer and stretcher
    logic       sreset    = 1'b1;  // synchronous reset, active high

    always_ff @(posedge clock) begin
        rst_shift <= {rst_shift[6:0], !key_n[0]};
        sreset    <= |rst_shift;
    end

    //-------------------------------------------
    // Asynchronous inputs: KEY2..KEY4 and the
    // UART receive line, two flops each. The
    // receive line idles high
    //-------------------------------------------
    (* ASYNC_REG = "TRUE" *) logic [2:0] key_meta = '0;    // KEY2..KEY4 pressed, first flop
    (* ASYNC_REG = "TRUE" *) logic [2:0] key_sync = '0;    // KEY2..KEY4 pressed, synchronized
    (* ASYNC_REG = "TRUE" *) logic       rx_meta  = 1'b1;  // receive line, first flop
    (* ASYNC_REG = "TRUE" *) logic       rx_sync  = 1'b1;  // receive line, synchronized

    always_ff @(posedge clock) begin
        key_meta <= ~key_n[3:1];
        key_sync <= key_meta;
        rx_meta  <= uart_rx;
        rx_sync  <= rx_meta;
    end

    //-------------------------------------------
    // The UART
    //-------------------------------------------
    logic [7:0] rx_value;  // received byte
    logic       rx_ready;  // received byte strobe
    logic [7:0] tx_value;  // byte to send
    logic       tx_write;  // send strobe
    logic       tx_done;   // byte sent strobe

    simple_uart
    #(
        .SYSTEM_FREQ (SYSTEM_FREQ),
        .BAUD_RATE   (BAUD_RATE)
    )
    simple_uart_inst
    (
        .clock          (clock),
        .srst           (sreset),
        .rx_bit         (rx_sync),
        .tx_bit         (uart_tx),
        .rx_value       (rx_value),
        .rx_value_ready (rx_ready),
        .tx_value       (tx_value),
        .tx_value_write (tx_write),
        .tx_value_done  (tx_done)
    );

    //-------------------------------------------
    // Echo: a received byte waits in hold until
    // the transmitter is free. The transmitter
    // takes a byte only when idle, so tx_busy
    // covers it from the write to its done strobe
    //-------------------------------------------
    logic [7:0] hold;        // byte waiting for the transmitter
    logic       hold_valid;  // hold carries a byte not yet sent
    logic       tx_busy;     // a byte is being sent

    always_ff @(posedge clock) begin
        if (sreset) begin
            hold_valid <= 1'b0;
            tx_busy    <= 1'b0;
            tx_write   <= 1'b0;
        end
        else begin
            tx_write <= 1'b0;

            if (tx_done) begin
                tx_busy <= 1'b0;
            end

            if (hold_valid && !tx_busy) begin
                tx_value   <= hold;
                tx_write   <= 1'b1;
                tx_busy    <= 1'b1;
                hold_valid <= 1'b0;
            end

            // After the send above: a byte received in the cycle that
            // empties hold refills it
            if (rx_ready) begin
                hold       <= rx_value;
                hold_valid <= 1'b1;
            end
        end
    end

    //-------------------------------------------
    // Ethernet clock: RXC through an MMCM whose
    // feedback goes round a global buffer, which
    // cancels the clock insertion delay, and
    // whose output is 45 degrees late, 1 ns. The
    // delay cancelled alone left the clock 0.66 ns
    // ahead of RXC at the pin registers, with the
    // data 0.77 ns behind its pin: measured, setup
    // failed by 0.31 ns with 1.61 ns of hold to
    // spare. One nanosecond later is the step of
    // 125 ps nearest to the middle.
    //
    // The PHY stops RXC when the link goes, and
    // an MMCM that lost its input does not lock
    // again by itself: while it is not locked it
    // is reset once per retry period, sixteen
    // system cycles at the end of each, and KEY1
    // resets it as well
    //-------------------------------------------
    logic eth_clock;   // 125 MHz, RXC deskewed: the Ethernet clock
    logic eth_locked;  // the MMCM follows RXC

    (* ASYNC_REG = "TRUE" *) logic [1:0] eth_locked_meta = '0;    // lock, in the system domain
    logic [ETH_RELOCK_W-1:0]             eth_relock_cnt  = '0;    // time without lock
    logic                                eth_mmcm_rst    = 1'b1;  // MMCM reset

    always_ff @(posedge clock) begin
        eth_locked_meta <= {eth_locked_meta[0], eth_locked};

        if (sreset) begin
            eth_relock_cnt <= '0;
            eth_mmcm_rst   <= 1'b1;
        end else if (eth_locked_meta[1]) begin
            eth_relock_cnt <= '0;
            eth_mmcm_rst   <= 1'b0;
        end else begin
            eth_relock_cnt <= eth_relock_cnt + 1'b1;
            eth_mmcm_rst   <= &eth_relock_cnt[ETH_RELOCK_W-1:4];
        end
    end

    // phy_txc_oddr is named in the xdc: rename here and the
    // constraints go silently missing
`ifdef SYNTHESIS
    logic eth_fb_mmcm;     // MMCM feedback output, before its global buffer
    logic eth_fb;          // MMCM feedback, after it
    logic eth_clock_mmcm;  // MMCM output, 1 ns late, before its global buffer

    MMCME4_BASE
    #(
        .CLKIN1_PERIOD    (8.000),
        .DIVCLK_DIVIDE    (1),
        .CLKFBOUT_MULT_F  (8.000),   // VCO at 1000 MHz
        .CLKOUT0_DIVIDE_F (8.000),
        .CLKOUT0_PHASE    (45.000)   // 1 ns late, in steps of 125 ps
    )
    eth_mmcm
    (
        .CLKIN1    (phy_rxc),
        .CLKFBIN   (eth_fb),
        .CLKFBOUT  (eth_fb_mmcm),
        .CLKFBOUTB (),
        .CLKOUT0   (eth_clock_mmcm),
        .CLKOUT0B  (),
        .CLKOUT1   (),
        .CLKOUT1B  (),
        .CLKOUT2   (),
        .CLKOUT2B  (),
        .CLKOUT3   (),
        .CLKOUT3B  (),
        .CLKOUT4   (),
        .CLKOUT5   (),
        .CLKOUT6   (),
        .LOCKED    (eth_locked),
        .PWRDWN    (1'b0),
        .RST       (eth_mmcm_rst)
    );

    BUFG eth_fb_bufg
    (
        .I (eth_fb_mmcm),
        .O (eth_fb)
    );

    BUFG eth_clock_bufg
    (
        .I (eth_clock_mmcm),
        .O (eth_clock)
    );
`else
    // Behavioural lock: 32 RXC cycles after the reset is released,
    // longer than the Ethernet reset takes to fall by itself
    logic [5:0] eth_lock_cnt = '0;

    always_ff @(posedge phy_rxc or posedge eth_mmcm_rst) begin
        if (eth_mmcm_rst) begin
            eth_lock_cnt <= '0;
        end else if (!eth_lock_cnt[5]) begin
            eth_lock_cnt <= eth_lock_cnt + 1'b1;
        end
    end

    assign eth_clock  = phy_rxc;
    assign eth_locked = eth_lock_cnt[5];
`endif

    //-------------------------------------------
    // Ethernet reset: the system reset and the
    // MMCM lock, synchronized and held eight
    // cycles past their release
    //-------------------------------------------
    (* ASYNC_REG = "TRUE" *) logic [1:0] eth_rst_meta  = '1;    // reset request, synchronizer
    logic [7:0]                          eth_rst_shift = '1;    // reset stretcher
    logic                                eth_sreset    = 1'b1;  // synchronous reset, active high

    always_ff @(posedge eth_clock) begin
        eth_rst_meta  <= {eth_rst_meta[0], sreset || !eth_locked};
        eth_rst_shift <= {eth_rst_shift[6:0], eth_rst_meta[1]};
        eth_sreset    <= |eth_rst_shift;
    end

    //-------------------------------------------
    // RGMII pin registers. Receive: each pin is
    // captured on both edges and the two halves
    // come out together, on the rising edge that
    // follows them. Transmit: the low half leaves
    // on the rising edge, the high half on the
    // falling one, and TXC is the same register
    // fed with one and zero
    //-------------------------------------------
    logic [3:0] rxd_rise;     // receive data captured on the rising edge
    logic [3:0] rxd_fall;     // receive data captured on the falling edge
    logic       rx_ctl_rise;  // RX_CTL captured on the rising edge
    logic       rx_ctl_fall;  // RX_CTL captured on the falling edge

    logic [7:0] gmii_txd;     // byte to send, from the transmit MAC
    logic       gmii_tx_en;   // transmit enable
    logic       gmii_tx_er;   // transmit error

`ifdef SYNTHESIS
    genvar gi;
    generate
        for (gi = 0; gi < 4; gi++) begin : gen_rgmii_data
            IDDRE1
            #(
                .DDR_CLK_EDGE   ("SAME_EDGE_PIPELINED"),
                .IS_CB_INVERTED (1'b1)
            )
            phy_rxd_iddr
            (
                .C  (eth_clock),
                .CB (eth_clock),
                .D  (phy_rxd[gi]),
                .R  (1'b0),
                .Q1 (rxd_rise[gi]),
                .Q2 (rxd_fall[gi])
            );

            ODDRE1
            #(
                .SIM_DEVICE ("ULTRASCALE_PLUS")
            )
            phy_txd_oddr
            (
                .C  (eth_clock),
                .D1 (gmii_txd[gi]),
                .D2 (gmii_txd[4 + gi]),
                .SR (1'b0),
                .Q  (phy_txd[gi])
            );
        end
    endgenerate

    IDDRE1
    #(
        .DDR_CLK_EDGE   ("SAME_EDGE_PIPELINED"),
        .IS_CB_INVERTED (1'b1)
    )
    phy_rx_ctl_iddr
    (
        .C  (eth_clock),
        .CB (eth_clock),
        .D  (phy_rx_ctl),
        .R  (1'b0),
        .Q1 (rx_ctl_rise),
        .Q2 (rx_ctl_fall)
    );

    ODDRE1
    #(
        .SIM_DEVICE ("ULTRASCALE_PLUS")
    )
    phy_tx_ctl_oddr
    (
        .C  (eth_clock),
        .D1 (gmii_tx_en),
        .D2 (gmii_tx_en ^ gmii_tx_er),
        .SR (1'b0),
        .Q  (phy_tx_ctl)
    );

    // Clock forwarding: D1 high, D2 low reproduces eth_clock on the
    // pin through the same output path as the data
    ODDRE1
    #(
        .SIM_DEVICE ("ULTRASCALE_PLUS")
    )
    phy_txc_oddr
    (
        .C  (eth_clock),
        .D1 (1'b1),
        .D2 (1'b0),
        .SR (1'b0),
        .Q  (phy_txc)
    );
`else
    // The same registers, behaviourally
    logic [4:0] rx_rise_q;  // {ctl, data} of the last rising edge
    logic [4:0] rx_fall_q;  // {ctl, data} of the last falling edge
    logic [4:0] tx_rise_q;  // {ctl, data} to drive while the clock is high
    logic [4:0] tx_fall_q;  // {ctl, data} to drive while the clock is low

    always_ff @(posedge eth_clock) begin
        rx_rise_q <= {phy_rx_ctl, phy_rxd};
        {rx_ctl_rise, rxd_rise} <= rx_rise_q;
        {rx_ctl_fall, rxd_fall} <= rx_fall_q;

        tx_rise_q <= {gmii_tx_en, gmii_txd[3:0]};
        tx_fall_q <= {gmii_tx_en ^ gmii_tx_er, gmii_txd[7:4]};
    end

    always_ff @(negedge eth_clock) begin
        rx_fall_q <= {phy_rx_ctl, phy_rxd};
    end

    assign {phy_tx_ctl, phy_txd} = eth_clock ? tx_rise_q : tx_fall_q;
    assign phy_txc               = eth_clock;
`endif

    //-------------------------------------------
    // Receive: MAC, then eight bytes to a beat.
    // The upsizer carries one error bit per byte,
    // the endpoint takes one per beat
    //-------------------------------------------
    logic [7:0]  mrx_tdata;   // received frame, bytes
    logic        mrx_tuser;   // frame in error, with tlast
    logic        mrx_tvalid;  // byte valid
    logic        mrx_tlast;   // last byte of the frame
    logic        mrx_tready;  // upsizer ready, the endpoint's constant one

    logic [63:0] ups_tdata;   // received frame, 64-bit beats
    logic [7:0]  ups_tkeep;   // lanes held by the last beat
    logic [7:0]  ups_tuser;   // error bit of each lane
    logic        ups_tvalid;  // beat valid
    logic        ups_tlast;   // last beat of the frame
    logic        ups_tready;  // endpoint ready, constant one

    rgmii_mac_rx rgmii_mac_rx_inst
    (
        .clock      (eth_clock),
        .srst       (eth_sreset),
        .rxd        ({rxd_fall, rxd_rise}),
        .rx_dv      (rx_ctl_rise),
        .rx_er      (rx_ctl_rise ^ rx_ctl_fall),
        .axi_tvalid (mrx_tvalid),
        .axi_tlast  (mrx_tlast),
        .axi_tdata  (mrx_tdata),
        .axi_tuser  (mrx_tuser),
        .axi_tready (mrx_tready)
    );

    axi_stream_upsizer
    #(
        .UPSIZE_RATIO  (8),
        .IN_DATA_WIDTH (8),
        .IN_USER_WIDTH (1)
    )
    axi_stream_upsizer_inst
    (
        .clock        (eth_clock),
        .sreset       (eth_sreset),
        .s_axi_tdata  (mrx_tdata),
        .s_axi_tuser  (mrx_tuser),
        .s_axi_tvalid (mrx_tvalid),
        .s_axi_tlast  (mrx_tlast),
        .s_axi_tready (mrx_tready),
        .m_axi_tdata  (ups_tdata),
        .m_axi_tuser  (ups_tuser),
        .m_axi_tvalid (ups_tvalid),
        .m_axi_tlast  (ups_tlast),
        .m_axi_tkeep  (ups_tkeep),
        .m_axi_tready (ups_tready)
    );

    //-------------------------------------------
    // The endpoint: ARP and ICMP echo
    //-------------------------------------------
    logic [63:0] ep_tdata;      // frame to transmit, 64-bit beats
    logic [7:0]  ep_tkeep;      // lanes held by the last beat
    logic        ep_tuser;      // frame to abort
    logic        ep_tvalid;     // beat valid
    logic        ep_tlast;      // last beat of the frame
    logic        ep_tready;     // downsizer took the beat's last byte

    logic        learn_valid;   // valid ARP mapping seen, unused here
    logic [47:0] learn_mac;     // learned MAC, unused here
    logic [31:0] learn_ip;      // learned IP, unused here

    // The echo wire: what the endpoint hands the application goes
    // straight back in
    logic [63:0] app_tdata;      // payload, eight bytes a beat
    logic [7:0]  app_tkeep;      // lanes held by the last beat
    logic        app_tuser;      // TCP close token, zero with UDP
    logic        app_tvalid;     // beat valid
    logic        app_tlast;      // last beat of the datagram or segment
    logic        app_tready;     // the transmit side takes the beat

    if (ETH_TRANSPORT == 8'd17) begin : gen_udp
        logic [47:0] app_peer_mac;   // sender of the datagram
        logic [31:0] app_peer_ip;
        logic [15:0] app_peer_port;

        assign app_tuser = 1'b0;

        // A datagram leaves as it came, to where it came from
        axi_stream_eth_udp_endpoint_64b axi_stream_eth_udp_endpoint_64b_inst
        (
            .clock           (eth_clock),
            .sreset          (eth_sreset),
            .local_mac       (LOCAL_MAC),
            .local_ip        (LOCAL_IP),
            .listen_port     (ECHO_PORT),
            .s_axi_tdata     (ups_tdata),
            .s_axi_tkeep     (ups_tkeep),
            .s_axi_tuser     (|ups_tuser),
            .s_axi_tvalid    (ups_tvalid),
            .s_axi_tlast     (ups_tlast),
            .s_axi_tready    (ups_tready),
            .m_axi_tdata     (ep_tdata),
            .m_axi_tkeep     (ep_tkeep),
            .m_axi_tuser     (ep_tuser),
            .m_axi_tvalid    (ep_tvalid),
            .m_axi_tlast     (ep_tlast),
            .m_axi_tready    (ep_tready),
            .m_app_tdata     (app_tdata),
            .m_app_tkeep     (app_tkeep),
            .m_app_tvalid    (app_tvalid),
            .m_app_tlast     (app_tlast),
            .m_app_tready    (app_tready),
            .m_app_peer_mac  (app_peer_mac),
            .m_app_peer_ip   (app_peer_ip),
            .m_app_peer_port (app_peer_port),
            .s_app_tdata     (app_tdata),
            .s_app_tkeep     (app_tkeep),
            .s_app_tvalid    (app_tvalid),
            .s_app_tlast     (app_tlast),
            .s_app_tready    (app_tready),
            .s_app_dst_mac   (app_peer_mac),
            .s_app_dst_ip    (app_peer_ip),
            .s_app_dst_port  (app_peer_port),
            .learn_valid     (learn_valid),
            .learn_mac       (learn_mac),
            .learn_ip        (learn_ip)
        );
    end
    else if (ETH_TRANSPORT == 8'd6) begin : gen_tcp
        logic        tcp_connected;  // a connection is open, unused here
        logic [31:0] tcp_peer_ip;    // and with whom, unused here
        logic [15:0] tcp_peer_port;

        // The bytes of a connection go back to it, and the client's
        // close, looped as well, closes this side
        axi_stream_eth_tcp_endpoint_64b axi_stream_eth_tcp_endpoint_64b_inst
        (
            .clock        (eth_clock),
            .sreset       (eth_sreset),
            .local_mac    (LOCAL_MAC),
            .local_ip     (LOCAL_IP),
            .listen_port  (ECHO_PORT),
            .s_axi_tdata  (ups_tdata),
            .s_axi_tkeep  (ups_tkeep),
            .s_axi_tuser  (|ups_tuser),
            .s_axi_tvalid (ups_tvalid),
            .s_axi_tlast  (ups_tlast),
            .s_axi_tready (ups_tready),
            .m_axi_tdata  (ep_tdata),
            .m_axi_tkeep  (ep_tkeep),
            .m_axi_tuser  (ep_tuser),
            .m_axi_tvalid (ep_tvalid),
            .m_axi_tlast  (ep_tlast),
            .m_axi_tready (ep_tready),
            .m_app_tdata  (app_tdata),
            .m_app_tkeep  (app_tkeep),
            .m_app_tuser  (app_tuser),
            .m_app_tvalid (app_tvalid),
            .m_app_tlast  (app_tlast),
            .m_app_tready (app_tready),
            .s_app_tdata  (app_tdata),
            .s_app_tkeep  (app_tkeep),
            .s_app_tuser  (app_tuser),
            .s_app_tvalid (app_tvalid),
            .s_app_tlast  (app_tlast),
            .s_app_tready (app_tready),
            .connected    (tcp_connected),
            .peer_ip      (tcp_peer_ip),
            .peer_port    (tcp_peer_port),
            .learn_valid  (learn_valid),
            .learn_mac    (learn_mac),
            .learn_ip     (learn_ip)
        );
    end
    else begin : gen_bad_transport
        $error("ETH_TRANSPORT is %0d: 17 for UDP or 6 for TCP", ETH_TRANSPORT);
    end

    //-------------------------------------------
    // Transmit: one byte per clock out of each
    // beat, then the MAC
    //-------------------------------------------
    logic [7:0] mtx_tdata;   // frame to transmit, bytes
    logic       mtx_tuser;   // frame to abort
    logic       mtx_tvalid;  // byte valid
    logic       mtx_tlast;   // last byte of the frame
    logic       mtx_tready;  // transmit MAC takes the byte

    axi_stream_downsizer
    #(
        .DOWNSIZE_RATIO (8),
        .OUT_DATA_WIDTH (8),
        .OUT_USER_WIDTH (1)
    )
    axi_stream_downsizer_inst
    (
        .clock        (eth_clock),
        .sreset       (eth_sreset),
        .s_axi_tdata  (ep_tdata),
        .s_axi_tuser  ({8{ep_tuser}}),
        .s_axi_tvalid (ep_tvalid),
        .s_axi_tlast  (ep_tlast),
        .s_axi_tkeep  (ep_tkeep),
        .s_axi_tready (ep_tready),
        .m_axi_tdata  (mtx_tdata),
        .m_axi_tuser  (mtx_tuser),
        .m_axi_tvalid (mtx_tvalid),
        .m_axi_tlast  (mtx_tlast),
        .m_axi_tready (mtx_tready)
    );

    rgmii_mac_tx rgmii_mac_tx_inst
    (
        .clock      (eth_clock),
        .srst       (eth_sreset),
        .axi_tvalid (mtx_tvalid),
        .axi_tlast  (mtx_tlast),
        .axi_tdata  (mtx_tdata),
        .axi_tuser  (mtx_tuser),
        .axi_tready (mtx_tready),
        .txd        (gmii_txd),
        .tx_en      (gmii_tx_en),
        .tx_er      (gmii_tx_er)
    );

    //-------------------------------------------
    // Ethernet activity, on the Ethernet clock:
    // its own heartbeat and one stretch counter
    // per direction. The init values keep the
    // LEDs defined while that clock is stopped
    //-------------------------------------------
    logic [ETH_BEAT_W-1:0]    eth_beat_cnt   = '0;  // Ethernet clock heartbeat divider
    logic [ETH_STRETCH_W-1:0] eth_rx_stretch = '0;  // frame received hold
    logic [ETH_STRETCH_W-1:0] eth_tx_stretch = '0;  // frame sent hold

    always_ff @(posedge eth_clock) begin
        if (eth_sreset) begin
            eth_beat_cnt   <= '0;
            eth_rx_stretch <= '0;
            eth_tx_stretch <= '0;
        end
        else begin
            eth_beat_cnt <= eth_beat_cnt + 1'b1;

            // A frame the MAC took to its end without an error
            if (mrx_tvalid && mrx_tlast && !mrx_tuser) begin
                eth_rx_stretch <= '1;
            end
            else if (eth_rx_stretch != '0) begin
                eth_rx_stretch <= eth_rx_stretch - 1'b1;
            end

            if (gmii_tx_en) begin
                eth_tx_stretch <= '1;
            end
            else if (eth_tx_stretch != '0) begin
                eth_tx_stretch <= eth_tx_stretch - 1'b1;
            end
        end
    end

    //-------------------------------------------
    // LEDs: one heartbeat divider, one stretch
    // counter per activity strobe. The Ethernet
    // sources are combined at the pins, which are
    // read by eyes: no crossing is needed
    //-------------------------------------------
    logic [BEAT_W-1:0]    beat_cnt;    // free-running heartbeat divider
    logic [STRETCH_W-1:0] rx_stretch;  // byte received hold
    logic [STRETCH_W-1:0] tx_stretch;  // byte sent hold

    always_ff @(posedge clock) begin
        if (sreset) begin
            beat_cnt   <= '0;
            rx_stretch <= '0;
            tx_stretch <= '0;
        end
        else begin
            beat_cnt <= beat_cnt + 1'b1;

            if (rx_ready) begin
                rx_stretch <= '1;
            end
            else if (rx_stretch != '0) begin
                rx_stretch <= rx_stretch - 1'b1;
            end

            if (tx_write) begin
                tx_stretch <= '1;
            end
            else if (tx_stretch != '0) begin
                tx_stretch <= tx_stretch - 1'b1;
            end
        end
    end

    assign led[0] = beat_cnt[BEAT_W-1];
    assign led[1] = rx_stretch != '0 || eth_rx_stretch != '0;
    assign led[2] = tx_stretch != '0 || eth_tx_stretch != '0;
    assign led[3] = (|key_sync) ^ eth_beat_cnt[ETH_BEAT_W-1];

endmodule

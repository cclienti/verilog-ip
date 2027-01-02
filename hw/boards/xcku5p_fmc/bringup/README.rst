XCKU5P-FMC Board Bring-up
=========================

Description
-----------

First design for the OpenSourceSDRLab `XCKU5P-FMC
<https://opensourcesdrlab.com/products/opensourcesdrlab-ku5p-fpga-development-board-xcku5p-fmc-hpc-qsfp28-100g-optical-port-pcie30>`_
board, a Kintex UltraScale+ XCKU5P-2FFVB676I card. It proves the board's basic
resources and this repository's flow on the part, and nothing else:
the 200 MHz differential oscillator, the four LEDs, the four keys,
the UART behind the FT2232HQ of the USB Type-C debug port, echoed
through `simple_uart <../../../lib/simple_uart/README.rst>`_, and the
Gigabit Ethernet port, which answers ARP and ping and echoes UDP or TCP.

What the board shows once the bitstream is loaded:

- **LED1** blinks at about 1.5 Hz: the oscillator runs, and it is
  200 MHz.
- Characters typed on the serial port, 115200 baud 8N1, come back.
  Both UART pins are then the right way round, and since the baud rate
  is derived from the clock frequency, that frequency is confirmed a
  second time. **LED2** flashes for ~84 ms on every byte received,
  **LED3** on every byte sent.
- **LED4** is lit while KEY2, KEY3 or KEY4 is held.
- **KEY1** is the reset: while it is held the heartbeat stops and
  nothing is echoed.
- On a gigabit link the board answers ``arping`` and ``ping`` at
  192.168.90.43, MAC 02:12:34:56:78:9B. **LED4** blinks at about
  1.9 Hz while the PHY's receive clock runs and the MMCM behind it is
  locked, a key then inverting it. **LED2** also flashes on every
  frame the MAC receives without error, **LED3** on every frame it
  sends.
- With ``ETH_TRANSPORT`` at 6 instead of its default 17, port 7 is a
  TCP echo instead: one connection at a time, every byte sent back,
  closed when the client closes. Measured on the board on 2027-01-02
  from a Linux PC: 200 exchanges at each of ten sizes from 1 to 1460
  bytes, all identical, about 1.3 ms each; the board closes when the
  client does; 20 connections in a row; a second client and ports 8
  and 5000 refused at once, the open connection still serving after
  them; 2 MB streamed and returned identical at 12.7 Mb/s, which is
  the 2048-byte window every 1.3 ms of round trip, most of it the
  PC's USB adapter. That bitstream takes 6938 LUT (5888 logic, 1050
  memory), 4220 flops and 3 block RAM tiles, and the Ethernet logic
  keeps 1.889 ns of setup slack at 8 ns. The first load showed what
  the bench had missed: a SYN for another port got no answer, the
  reset leaving from the listening port; fixed in the sockets.
- A UDP datagram sent to port 7 of that address comes back to the
  port it left from, payload unchanged. Measured on the board on
  2027-01-02: 1000 datagrams at each of 1, 6, 7, 8, 17, 18, 19, 100,
  500, 1471 and 1472 payload bytes, sent one after the reply of the
  previous, all came back identical, about 1.3 ms each; port 8 stays
  silent. With the echo the design takes 4724 LUT (4065 logic, 659
  memory), 2578 flops and 3 block RAM tiles, and the Ethernet logic
  keeps 2.560 ns of setup slack at 8 ns.
- Bursts of 20000 numbered datagrams sent without waiting for the
  echoes, three times each, same day: all back and in order at 100
  and 500 payload bytes; 1 missing of 20000 at 1000 bytes and 2 at
  1472, whole datagrams, none corrupted, the PC saturating the link
  at those two sizes. Before ``rgmii_mac_tx`` was made to follow a
  waiting frame by exactly 12 byte times instead of 13, the same
  bursts lost 25, 17 and 14 datagrams at 500, 1000 and 1472 bytes.
  What is left scales with the bytes sent, not with the frames,
  which is what a transmit clock a little slower than the PC's would
  give: a guess, the two clocks were not measured.

Status: the oscillator, LED, key and UART part is simulated, linted,
placed and routed, and loaded on the board over JTAG with Vivado
2026.2 (one device in the chain, ``xcku5p_0``, IDCODE ``04A62093``).
The UART echo is measured on the board, and the LEDs and the keys were
checked by eye there and behave as described above.

**The Ethernet part answers on the board**, with the transmit pins
missing their timing constraint in Vivado; the figures are under
`Ethernet`_. On the board, 2027-01-01, a PC on a gigabit USB adapter
wired straight to the RJ45, default identity: the ARP request is
answered with ``02:12:34:56:78:9b``, and 1000 echo requests at each of
0, 1, 17, 56, 500 and 1472 data bytes, 2 ms apart, come back 1000 of
1000, with no receive error counted by the PC over the 6004 frames.
1473 data bytes, which the PC fragments, get no reply, as designed.
Not tried: a stopped or renegotiated link, another link partner,
temperature. The figures below are those of the design without
Ethernet.

On the board, 2026-12-31, from a script on ``/dev/ttyUSB1`` that reads
while it writes, with the corrected ``simple_uart_rx`` (see below):
six single bytes echoed 6/6, bursts of 16 and 256 bytes back
identical, and of 65536 bytes sent in one unbroken stream 65505 came
back, none corrupted and 31 missing, one every 2101 or 2102 bytes.
The same 65536 bytes with a 5 ms pause every 1024 came back complete.

Measured, Vivado 2026.2 on ``xcku5p-ffvb676-2-i``, all constraints
met: setup slack 3.564 ns of the 5 ns period, hold 0.014 ns; 136 LUT,
all logic, 178 flops, no block RAM; no error and no critical warning.
With the receiver as it was before its correction: 3.562 ns, 0.033 ns,
140 LUT and 186 flops.

The board
---------

``../xcku5p_fmc.xdc`` is the whole pin map, 311 pins, every line
commented out: a reference to copy from, generated from the vendor's
``docs/Pinout.md``. Each project keeps its own ``.xdc`` with the pins
it uses.

What comes from the vendor's files, and how far it is checked:

- **Polarities.** The keys read low when pressed and the LEDs light on
  a high level, as the vendor's ``01_LED`` and ``02_key_led`` examples
  use them. Confirmed on the board with this design; the schematic
  was not read.
- **I/O standards.** ``LVCMOS33`` for the keys, the LEDs and the UART
  (banks 84 and 86), ``DIFF_SSTL12`` for the oscillator, which sits in
  bank 65 with the DDR4 address pins. The design works with them; the
  banks' supplies were not measured.

The USB debug port is one FT2232H, ``0403:6010``: channel A is the
JTAG cable, which ``hw_server`` takes from the kernel's serial driver
when it starts, and channel B is the UART. With no other FTDI device
plugged in, the UART is ``/dev/ttyUSB1``.

**Do not program the QSPI flash from a recent Vivado.** The vendor's
README says that Vivado 2023.2 and later handle the MX25U51245G
incorrectly and can leave it write-protected. ``program.vivado`` loads
the FPGA over JTAG and does not touch the flash, so the design is gone
at the next power cycle, which is what a bring-up wants.

The 40-pin header
-----------------

J1 is a 2x20 header at 2.54 mm pitch with 34 FPGA pins, routed as 17
pairs, in banks 86 and 87: 3.3 V only. This design does not use it.
The FPGA pins are from the vendor's ``docs/Pinout.md``; the header pin
numbers and the supply pins were read from the schematic, page 17.
Nothing here was measured on the board.

====== ========== ======== ====== ========== ======== ====
J1 pin Net        FPGA pin J1 pin Net        FPGA pin Bank
====== ========== ======== ====== ========== ======== ====
1      GND                 2      +5V
3      ``IO1_N``  D10      4      ``IO1_P``  D11      86
5      ``IO2_N``  E10      6      ``IO2_P``  E11      86
7      ``IO3_N``  B11      8      ``IO3_P``  C11      86
9      ``IO4_N``  C9       10     ``IO4_P``  D9       86
11     ``IO5_N``  A9       12     ``IO5_P``  B9       86
13     ``IO6_N``  A10      14     ``IO6_P``  B10      86
15     ``IO7_N``  A12      16     ``IO7_P``  A13      87
17     ``IO8_N``  A14      18     ``IO8_P``  B14      87
19     ``IO9_N``  C13      20     ``IO9_P``  C14      87
21     ``IO10_N`` B12      22     ``IO10_P`` C12      87
23     ``IO11_N`` D13      24     ``IO11_P`` D14      87
25     ``IO12_N`` E12      26     ``IO12_P`` E13      87
27     ``IO13_N`` F13      28     ``IO13_P`` F14      87
29     ``IO14_N`` F12      30     ``IO14_P`` G12      87
31     ``IO15_N`` G14      32     ``IO15_P`` H14      87
33     ``IO16_N`` J14      34     ``IO16_P`` J15      87
35     ``IO17_N`` H13      36     ``IO17_P`` J13      87
37     GND                 38     GND
39     +3.3V               40     +3.3V
====== ========== ======== ====== ========== ======== ====

Six pairs land on clock-capable pins (``HDGC``): ``IO1``, ``IO2`` and
``IO11`` to ``IO14``.

J1 is the shrouded header along the board edge, between the power
switch and the keys. Pin 1 is at the end nearest the power switch and
the 12 V jack, in the row on the FPGA side; pin 2, +5V, is beside it
in the row on the board-edge side, and pins 39 and 40 are at the end
nearest the keys. Read from the vendor's placement drawing, where the
silkscreen boxes that corner and the shroud's key faces the FPGA, and
confirmed against the pin numbers printed on the back of the board.

The two supplies on the header, from the schematic, pages 17 and 20.
The regulator ratings are the parts' nominal ones, not measurements,
and no current was drawn from either rail here:

- **+5V, pin 2.** A buck converter of its own, U21 (TLV62130, a 3 A
  part), fed from the 12 V input and set to 5.0 V by its 105 k / 20 k
  divider. The net appears nowhere else in the schematic: the header
  is its only load. It goes to the pin directly, with no fuse and no
  switch, through a single header pin, and a 2.54 mm pin is usually
  rated around 3 A at best: count on 1 to 2 A.
- **+3.3V, pins 39 and 40.** The board's main 3.3 V rail, U19
  (TPS54821, an 8 A part), also direct to the pins. It is shared with
  the 3.3 V banks, the Ethernet PHY, the QSFP28 cage, the FMC
  connector and the regulator of the transceivers' auxiliary supply,
  so what is left for the header depends on what is plugged in, and
  was not worked out. A fault on these pins takes the FPGA's own I/O
  supply down with it.

Both rails are sequenced: +5V starts once the 0.85 V core supply is
good, +3.3V after the 1.8 V one, and neither is present with the
board off. Upstream, the 12 V input goes through a resettable fuse,
F1 (``BSMD1812-300-24V``, 3 A hold by its part number), and the
vendor's adapter is 12 V / 3 A: about 36 W for the whole board, header
included.

Ethernet
--------

The PHY is an RTL8211F on RGMII, in bank 66. Read on the schematic,
page 14, since the vendor has no Ethernet example:

- **Both internal clock delays are on.** ``RXDLY`` and ``TXDLY`` are
  strapped high (R84 and R86, 4.7 k to the PHY's I/O supply). The PHY
  sends RXC 2 ns after the receive data, in the middle of each nibble,
  and wants TXC on the edges of the transmit data, which it delays
  itself.
- **I/O at 1.8 V.** The PHY's I/O supply is ``VCC_ADJ1``, the FMC's
  VADJ, hence ``LVCMOS18``; a board whose RA resistor was changed for
  1.2 V needs another standard.
- **No reset from the FPGA.** ``PHYRSTB`` is pulled up to 3.3 V and
  goes nowhere else; the interrupt pin is not routed either.
- **MDIO address 1** (``PHYAD0`` high, the other two low). MDC and MDIO
  reach the FPGA and are left out of the design: the PHY runs on its
  straps and on auto-negotiation.

The datapath, all of it on the PHY's receive clock::

  RGMII pins -> DDR registers -> rgmii_mac_rx -> axi_stream_upsizer (8 -> 64)
             -> axi_stream_eth_udp_endpoint_64b or axi_stream_eth_tcp_endpoint_64b
                (m_app wired back to s_app)
             -> axi_stream_downsizer (64 -> 8) -> rgmii_mac_tx -> DDR registers

`rgmii_mac_rx <../../../network/ethernet/rgmii_mac_rx/README.rst>`_ and
`rgmii_mac_tx <../../../network/ethernet/rgmii_mac_tx/README.rst>`_ are
byte-wide; ``axi_stream_eth_udp_endpoint_64b`` is `axi_stream_eth_endpoint_64b
<../../../network/ethernet/axi_stream_eth_endpoint_64b/README.rst>`_,
the ARP and ICMP echo endpoint on a 64-bit stream, with a UDP socket
behind it. Its received-datagram stream is wired straight back to its
datagram input, the peer it names becoming the destination: that wire
is the whole echo server, on ``ECHO_PORT``, 7 by default.

The 64-bit endpoint carries one transport, so ``ETH_TRANSPORT`` picks
which of the two the bitstream holds: 17, the default, the UDP
endpoint above; 6, `axi_stream_eth_tcp_endpoint_64b
<../../../network/ethernet/axi_stream_eth_tcp_endpoint_64b/README.rst>`_,
the same endpoint with a passive TCP socket, wired back the same way,
the close token included, so the connection closes when the client
does. For a TCP bitstream::

  make impl.vivado VIVADO_SYNTH_OPTIONS='"-flatten_hierarchy full -generic ETH_TRANSPORT=6"'

The downsizer takes
one beat every eight clocks, which is the rate of the wire: in
simulation the transmit MAC never waited for a byte, from the shortest
reply to a 1514-byte one.

Three choices that a board run may reverse:

- **One clock, the PHY's.** Receive and transmit both run on RXC, so
  there is no clock crossing and TXC is at the PHY's own frequency.
  The price is that the Ethernet part stops with RXC. Whether the
  RTL8211F keeps RXC running with no link is not known here; LED4
  shows it.
- **An MMCM that multiplies by nothing.** The PHY leaves 1.2 ns either
  side of an RXC edge (``TsetupT`` and ``TholdT``, RTL8211F-CG
  datasheet rev. 1.4, table 60), which a clock delayed by a global
  buffer does not fit in. The MMCM cancels that delay through its
  feedback and then sets the clock 45 degrees late, 1 ns, which is
  where the measurements below put the middle of the data. While it
  is not locked it is reset every 1.3 ms, and by KEY1: an MMCM that
  lost its input does not lock again by itself. The datasheet calls
  RXC continuous; the LiteX port of this board says it stops with the
  link.
- **Gigabit only.** The MACs take one byte per clock. On a 10 or
  100 Mb/s link the PHY repeats each nibble on both edges and no frame
  is recognized.

litex-boards carries this board as ``aliexpress_rk_xcku5p``, same
PHY and same pins, and settles on the same three things: the MMCM
with its feedback through a buffer, 45 degrees on the receive clock,
and transmit data aligned with TXC. The retry of the lock comes from
there.

Measured, Vivado 2026.2 on ``xcku5p-ffvb676-2-i``, no error and no
critical warning, three runs:

+------------------------------+-----------+-----------------------+
| Worst slack, ns              | 0 degrees | 45 degrees, relock    |
+==============================+===========+=======================+
| Receive pins, setup          | -0.308    | 0.663                 |
+------------------------------+-----------+-----------------------+
| Receive pins, hold           | 1.611     | 0.624                 |
+------------------------------+-----------+-----------------------+
| Transmit pins, setup         | -0.171    | -0.186                |
+------------------------------+-----------+-----------------------+
| Transmit pins, hold          | -0.152    | -0.152                |
+------------------------------+-----------+-----------------------+
| Ethernet logic, 8 ns, setup  | 3.040     | 2.841                 |
+------------------------------+-----------+-----------------------+
| System logic, 5 ns, setup    | 3.278     | 2.988                 |
+------------------------------+-----------+-----------------------+

The whole design is 3228 LUT, 3224 of them logic and 4 memory, 1509
flops, 2 block RAM tiles, one MMCM and three global buffers.

**The transmit pins do not meet their constraint**, on all five, by
0.19 ns one way and 0.15 ns the other. The constraint is the
datasheet's ``TskewT``, data within 0.5 ns of TXC either way. Data and
TXC leave through the same kind of register on the same clock, so no
phase moves one slack without costing the other: what fails is the
spread the tool takes between the slowest and the fastest such
register, 0.67 ns. On the one board tried the PHY does not mind: 6000
replies, none lost.

The UART echo and its limit
---------------------------

A received byte waits in a one-byte register until the transmitter is
free, then goes out. One byte is all it holds: a host that keeps
sending faster than this transmitter drains ends up overwriting it,
since nothing stops a UART without flow control. That is the byte
lost every 2101 on the board: the adapter sends about 0.05 % faster
than this transmitter echoes, gains one frame in 2101, and the
register is overwritten once. Any pause lets the transmitter catch
up. A deeper buffer would only move the figure, so it stays one byte.

This bench is what found a fault in ``simple_uart_rx``: the receiver
was ready for a start bit only at the end of its own stop bit, so
against a faster host each back-to-back frame was taken a little later
than the one before, until a bit slipped — the third frame at 2 % in
simulation, and on the board a 4096-byte burst went wrong at byte 379.
The receiver now returns to idle at the center of the stop bit, its
own bench runs 200 frames in a row up to 4 % either side, and the
65536 bytes above came back with none corrupted.

Build and run
-------------

::

  cd project
  make impl.vivado
  make program.vivado

``VIVADO_BITSTREAM=1`` in the Makefile makes ``impl.vivado`` also
write ``vivado-post-impl/xcku5p_fmc_bringup.bit``, and
``program.vivado`` loads it over JTAG into the ``xcku5p_0`` device the
Makefile names. The part is ``xcku5p-ffvb676-2-i``, the one on the
board. Then::

  screen /dev/ttyUSB1 115200

and type.

The testbench plays the board around the wrapper — the oscillator,
the keys, a host on the serial port — with the real clock and baud
rate, so a wrong divider shows there as it would on the board. The
host is swept over three bit times, nominal and 2 % either side, with
single bytes and back-to-back bursts of eight; the bursts from the
fast host are the one case that makes a byte wait in the hold
register. Each echo is compared byte for byte,
the transmit bit time is measured, and the LEDs, the keys and the
reset are checked one by one. What it cannot see is everything this
design is for: the pins, the polarities and the oscillator itself.

All of that runs with the PHY's receive clock stopped, as with no
cable: the rest of the board does not depend on it. With the clock
still stopped the MMCM's reset must pulse once per retry period,
sixteen cycles each time, then stop once the clock runs and the lock
is there, and the Ethernet reset must outlast the lock; nine
mutations of that logic were run, eight failing the bench and the
ninth equivalent, KEY1 reaching the Ethernet reset through the lock
as well. The bench then
plays the RTL8211F at 125 MHz with the timing its straps give, receive
data moving 2 ns either side of each RXC edge and transmit data
sampled 2 ns after each TXC edge. An ARP request and echo requests of
8 to 1480 message bytes are answered, each reply compared byte for
byte with a model, preamble, padding and FCS included; three requests
with the minimum gap get three replies; a wrong FCS, RX_ER on a byte,
another destination IP and an ARP request for another IP get none;
KEY1 silences the endpoint. The bench gives the endpoint an identity
that is not the default one, so that parameters wired to a constant
would show. Twenty mutations of the wrapper's Ethernet part were run
against it, each one failing the bench.

UDP datagrams to the echo port come back for payloads of 1 to 1472
bytes, either side of the beat and of the minimum frame, and for one
without a checksum; a ping between two datagrams with the minimum gap
gives three frames; another port, a wrong checksum, another IP and an
empty datagram get nothing. Seven mutations of the echo wire were
run: six fail the bench, and the seventh, the echo ignoring the
transmit buffer's backpressure, passes, because that buffer empties
as fast as the wire fills it and never refuses a beat here. The
endpoint's own bench is where that path is stalled.

The bench takes the transport as a parameter and
``make check-all.iverilog`` or ``check-all.verilator`` runs it for
both. The iverilog binary does not depend on the parameter, so a
plain ``check.iverilog TESTBENCH_PARAMS=ETH_TRANSPORT=6`` after a UDP
run replays the UDP one; the target removes the binary between runs.
With TCP a client opens a connection, sends segments of 1 to 1460
bytes, each echoed at the sequence number owed and acknowledged,
pings in the middle, and closes, the wrapper closing in turn; a
second client and a SYN for another port get a reset; the port
serves a new connection afterwards, and after KEY1. Every TCP frame
sent is parsed by ``tcp_model_pkg``, FCS and both checksums verified.
Here the echo wire is stalled: the client withholds its
acknowledgement so that the transmit ring fills, and the bytes that
wait on the wire must all come out afterwards. Seven mutations of the
TCP wiring were run, all failing, that stall being what catches a
ready tied high. Each transport is also sent one frame of the other
and must stay silent.

The pin registers and the MMCM are device primitives, replaced in
simulation by a behavioural equivalent written beside them: the bench
proves the logic and the nibble order, not the primitives' wiring or
the pin timing, which only a Vivado run and the board can.

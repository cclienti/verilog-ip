XCKU5P-FMC Board Bring-up
=========================

Description
-----------

First design for the OpenSourceSDRLab `XCKU5P-FMC
<https://opensourcesdrlab.com/products/opensourcesdrlab-ku5p-fpga-development-board-xcku5p-fmc-hpc-qsfp28-100g-optical-port-pcie30>`_
board, a Kintex UltraScale+ XCKU5P-2FFVB676I card. It proves the board's basic
resources and this repository's flow on the part, and nothing else:
the 200 MHz differential oscillator, the four LEDs, the four keys, and
the UART behind the FT2232HQ of the USB Type-C debug port, echoed
through `simple_uart <../../../lib/simple_uart/README.rst>`_.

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

Status: simulated, linted, placed and routed, and loaded on the board
over JTAG with Vivado 2026.2 (one device in the chain, ``xcku5p_0``,
IDCODE ``04A62093``). **The UART echo is verified on the board; the
LEDs and the keys have not been looked at yet**, so the two polarities
below are still the vendor's word.

On the board, 2026-12-31, from a script on ``/dev/ttyUSB1``: six
single bytes echoed 6/6, and unbroken bursts of 16 and 256 bytes came
back identical. A burst of 4096 did not: 4091 bytes back, the first
wrong one at byte 379 — the receiver limit described below, one run.

Measured, Vivado 2026.2 on ``xcku5p-ffvb676-2-i``, all constraints
met: setup slack 3.562 ns of the 5 ns period, hold 0.033 ns; 140 LUT,
all logic, 186 flops, no block RAM; DRC with 0 errors and no critical
warning.

The board
---------

``../xcku5p_fmc.xdc`` is the whole pin map, 311 pins, every line
commented out: a reference to copy from, generated from the vendor's
``docs/Pinout.md``. Each project keeps its own ``.xdc`` with the pins
it uses.

What is taken from the vendor's files rather than checked:

- **Polarities.** The keys read low when pressed and the LEDs light on
  a high level, as the vendor's ``01_LED`` and ``02_key_led`` examples
  use them. The schematic was not read; the first run settles it, and
  a wrong guess shows at once — LED4 lit with no key held, or the
  design stuck in reset.
- **I/O standards.** ``LVCMOS33`` for the keys, the LEDs and the UART
  (banks 84 and 86), ``DIFF_SSTL12`` for the oscillator, which sits in
  bank 65 with the DDR4 address pins. The banks' supplies were not
  measured.

The USB debug port is one FT2232H, ``0403:6010``: channel A is the
JTAG cable, which ``hw_server`` takes from the kernel's serial driver
when it starts, and channel B is the UART. With no other FTDI device
plugged in, the UART is ``/dev/ttyUSB1``.

**Do not program the QSPI flash from a recent Vivado.** The vendor's
README says that Vivado 2023.2 and later handle the MX25U51245G
incorrectly and can leave it write-protected. ``program.vivado`` loads
the FPGA over JTAG and does not touch the flash, so the design is gone
at the next power cycle, which is what a bring-up wants.

The UART echo and its limit
---------------------------

A received byte waits in a one-byte register until the transmitter is
free, then goes out. That is enough for typed characters and for a
host at the nominal rate or slower.

An unbroken stream from a host even slightly *faster* than this
clock's 115200 baud is not received reliably, and that is a limit of
``simple_uart_rx``, not of this wrapper: the receiver returns to idle
at the end of its own stop bit, so each back-to-back frame is taken a
little later than the one before, until a bit slips. In simulation
with a host 2 % fast, the third frame of a burst is corrupted. A real
adapter is far closer than 2 %, so the slip would take many more
frames, but pasting a long text into the terminal is exactly that
case. On this board the one burst long enough to show it went wrong at
byte 379.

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
single bytes and back-to-back bursts; the burst from the fast host is
two frames long, for the reason above, and is the one case that makes
a byte wait in the hold register. Each echo is compared byte for byte,
the transmit bit time is measured, and the LEDs, the keys and the
reset are checked one by one. What it cannot see is everything this
design is for: the pins, the polarities and the oscillator itself.

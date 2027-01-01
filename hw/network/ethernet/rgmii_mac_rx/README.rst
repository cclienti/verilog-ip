Gigabit Ethernet RGMII MAC Receiver
===================================

Description
-----------

Counterpart of `rmii_mac_rx <../rmii_mac_rx/README.rst>`_ for a gigabit
link behind an RGMII PHY. The module takes the receive bus as the input
DDR registers deliver it, one byte per clock, and outputs each frame on
a byte-wide AXI stream, from the destination MAC to the FCS. The
preamble and the SFD are not part of the stream, and nothing here
checks the FCS.

The DDR registers are device primitives and stay with the board. What
comes in is ``rxd = {falling nibble, rising nibble}``, ``rx_dv`` the
level of RX_CTL on the rising edge, and ``rx_er`` that level xor the
one of the falling edge, as RGMII encodes them.

A frame starts on a rise of ``rx_dv`` and is taken only if it shows
0x55 bytes, any number of them, none included, and then 0xD5. Anything
else before the SFD drops the frame, as does ``rx_er`` there. From the
SFD on, every byte leaves one clock late: the end of a frame is known
when ``rx_dv`` falls, one clock after its last byte, and that delay is
what lets the last byte carry ``axi_tlast``. ``rx_er`` on any byte of
the frame raises ``axi_tuser`` with ``axi_tlast``.

The wire cannot wait. ``axi_tready`` low on a valid beat ends the frame
there: that beat is replaced by a last beat with ``axi_tuser``, held
until it is taken, and the rest of the frame is ignored. ``axi_tlast``
and ``axi_tuser`` change on a beat that was not taken, which the AXI
stream rules forbid; a receiver that must never be refused should be
given a sink that is always ready, as the 64-bit endpoint is.

Gigabit only. At 10 and 100 Mb/s an RGMII PHY repeats each nibble on
both edges and a byte takes two clocks: the SFD then reads 0xDD, and
the frame is ignored whole. The in-band status a PHY shows on ``rxd``
between frames is ignored as well.

Parameters
----------

None.

Signals
-------

- ``clock``: receive clock, 125 MHz.
- ``srst``: synchronous reset, active high.
- ``rxd[7:0]``, ``rx_dv``, ``rx_er``: receive bus after the DDR
  registers, registered again on entry.
- ``axi_tvalid``, ``axi_tlast``, ``axi_tdata[7:0]``, ``axi_tuser``,
  ``axi_tready``: AXI stream master carrying the frame bytes;
  ``axi_tuser`` comes with ``axi_tlast`` and flags a frame in error.

Testing
-------

``rgmii_mac_rx_tb`` drives 900 frames and compares every beat with a
model: every length from 1 to 80 bytes behind every preamble length
from none to seven bytes, with idle gaps from one clock, then frames
at random among a whole one, one with ``rx_er`` on a byte, a wrong
preamble byte, the 0xDD of a 100 Mb/s PHY, ``rx_er`` in the preamble,
an SFD with nothing behind it, and a beat refused by ``axi_tready``.
The dropped frames carry 0xD5 bytes in their payload, none of which
may restart the receiver.

Twelve mutations of the receiver were run against it, each one failing
the bench.

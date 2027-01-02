Gigabit Ethernet RGMII MAC Transmitter
======================================

Description
-----------

Counterpart of `rgmii_mac_rx <../rgmii_mac_rx/README.rst>`_, and of
`rmii_mac_tx <../rmii_mac_tx/README.rst>`_ for a gigabit link. The
module reads an Ethernet frame from a byte-wide AXI stream and drives
the transmit bus as the output DDR registers take it, one byte per
clock: it generates the preamble and the SFD, streams the frame on
``txd``/``tx_en``, and enforces the 96 bit-time inter-frame gap by
holding ``axi_tready`` low between frames. The stream carries the
frame as it must appear on the wire, FCS included: nothing here
computes the CRC.

The DDR registers are device primitives and stay with the board. They
send ``txd[3:0]`` on the rising edge and ``txd[7:4]`` on the falling
one, ``tx_en`` on the rising edge of TX_CTL and ``tx_en ^ tx_er`` on
the falling one, as RGMII encodes them.

The line cannot pause, so the source must sustain one beat per clock
from the first accepted beat to ``axi_tlast``. On an underflow, or on a
beat that carries ``axi_tuser``, the frame ends there with one byte
sent under ``tx_er``: the PHY then sends an error symbol and the far
end drops the frame whatever its FCS. The rest of the frame is consumed
and discarded up to ``axi_tlast``. A frame whose very first beat
carries ``axi_tuser`` is drained without a preamble, so that a dead
frame forwarded by an upstream FCS generator never reaches the wire.

That is where this transmitter differs from the RMII one, which has no
error signal to the PHY and can only cut the frame short.

Parameters
----------

None. The preamble length (8 bytes with the SFD) and the inter-frame
gap (12 clocks) are fixed by the standard. A frame that is already
waiting follows the previous one by exactly those 12 clocks. It was 13
until 2027-01-02, one clock being spent idle after the gap: on a board
that echoes on its receive clock, that one byte time per frame made it
send slower than a saturated link fed it, and it dropped about one
datagram in a thousand (measured on the XCKU5P-FMC bring-up).

Signals
-------

- ``clock``: transmit clock, 125 MHz.
- ``srst``: synchronous reset, active high.
- ``axi_tvalid``, ``axi_tlast``, ``axi_tdata[7:0]``, ``axi_tuser``,
  ``axi_tready``: AXI stream slave carrying the frame bytes;
  ``axi_tuser`` aborts the frame.
- ``txd[7:0]``, ``tx_en``, ``tx_er``: transmit bus for the DDR
  registers, registered outputs.

Testing
-------

``rgmii_mac_tx_tb`` records every byte expected on the wire before a
frame is driven and compares ``txd``, ``tx_en`` and ``tx_er`` with that
record clock by clock; it checks the gap on every rise of ``tx_en``,
at least 12 clocks and exactly 12 for the 81 frames presented at once. An
``rgmii_mac_rx`` loops the wire back and must recover each frame, the
ones cut short flagged. 700 frames: every length from 1 to 80 bytes,
one of 1518 and one of 60, each presented as soon as the previous one ends, then
at random a whole frame, ``axi_tvalid`` dropped mid-frame, ``axi_tuser``
on a beat in the middle, on the last one, or on the first.

Eleven mutations of the transmitter were run against it, each one
failing the bench.

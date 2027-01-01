AXI Stream Ethernet FCS Generator
=================================

Description
-----------

Appends the Ethernet FCS (CRC-32, IEEE 802.3) to a byte-wide AXI stream
frame. The input frame starts at the destination MAC — exactly the CRC
coverage — and frames shorter than ``MIN_FRAME_BYTES`` are zero-padded
first, so with the default of 60 the output meets the 64-byte minimum
frame size once the FCS is counted. The FCS is emitted least significant
byte first, ready for a downsizer and ``rmii_mac_tx``.

A beat with ``s_axi_tuser`` set aborts the frame: from that beat on the
input passes through unchanged (``tuser`` and ``tlast`` included) and no
padding or FCS is appended, so a downstream MAC drains the remains and
the far end can never mistake them for a valid frame.

Backpressure is honored on both sides; during padding and FCS emission
``s_axi_tready`` stays low.

Parameters
----------

- ``MIN_FRAME_BYTES``: frame length before FCS below which zero padding
  is inserted (default 60, the 802.3 minimum; 0 disables padding).

Signals
-------

- ``clock``, ``sreset``: clock and synchronous reset, active high.
- ``s_axi_*``: AXI stream slave, one frame byte per beat, ``tuser``
  aborts the frame.
- ``m_axi_*``: AXI stream master, the frame with padding and FCS.

64-bit stream
-------------

``axi_stream_eth_fcs_gen_64b`` is the same generator on a 64-bit
stream, for 10G Ethernet: byte ``n`` of a frame in beat ``n / 8``, lane ``n % 8``, lane 0 in
the low bits. ``tkeep`` is read on the last beat only, where the lanes
held start from lane 0; every other beat is full.
The FCS follows the last byte in the same beat when four lanes are
free there, and runs over into one more beat otherwise; a short frame
is padded with zero lanes first. The CRC of a beat comes from
`crc32_lanes <../../../lib/crc32_lanes/README.rst>`_. An aborted frame
passes through with its ``tuser``, unpadded and without an FCS.

Same parameter and ports, with a 64-bit ``tdata`` and an 8-bit
``tkeep`` on both streams. ``make check.iverilog`` runs both benches;
``SIBLING=64b`` on the command line points every other target at the
64-bit module, as in ``make lint.verilator SIBLING=64b``.

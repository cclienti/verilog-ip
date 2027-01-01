AXI Stream IPv4 Parser
======================

Description
-----------

Strips the IPv4 header from the byte stream behind the `eth parser
<../axi_stream_eth_parser/README.rst>`_'s demux output and decodes it
for a second `packet demux
<../../../lib/axi_stream_packet_demux/README.rst>`_, one output per
transport protocol. Like the eth parser it never drops a payload beat
itself: ``m_sel`` carries the index of the protocol in the
``PROTOCOLS`` list — the lowest matching index wins — or
``NB_PROTOCOLS``, the demux discard code, when no entry matches or the
header fails validation: version/IHL other than ``0x45`` (options are
dead on modern networks and a variable-length header stage is not
worth them), a fragment (MF set or a non-zero offset), a header
checksum that does not verify, or a destination that is neither
``local_ip`` nor limited broadcast — whether to answer a broadcast is
the protocol block's policy, so the destination is exposed on
``m_dst_ip``.

The Ethernet minimum frame pads short IP packets, so the payload is
cut at ``total_length``: ``m_axi_tlast`` fires on the last real
payload byte and the padding is consumed silently. A frame that ends
before ``total_length`` is aborted with ``tuser`` on its final beat,
the receive drop convention. That convention is only complete with
the drop FIFO upstream: the FCS checker flags a bad frame on its
*wire*-final beat, which for every padded (short) packet is a padding
beat — by then the payload has already left with a clean ``tlast``
and the flag can no longer be honored, so FCS-flagged frames must be
removed before the parser, which the documented `packet FIFO
<../../../lib/axi_stream_packet_fifo/README.rst>`_ in DROP_ON_FULL
mode does. A frame with no L4 payload
(``total_length`` of 20 or less, or ending inside the header) emits
nothing, so a zero-beat frame can never reach the demux. Source and
destination IP, protocol and payload length are registered before the
first payload beat and stable to the last, the packet FIFO convention.

Parameters
----------

- ``NB_PROTOCOLS``: number of decoded protocols (default 1).
- ``PROTOCOLS``: packed list of protocol numbers, element *i* on bit
  slice ``[i*8 +: 8]``, matched to select code *i* (default ICMP
  ``0x01`` on 0).

Signals
-------

- ``clock``, ``sreset``: clock and synchronous reset, active high.
- ``local_ip``: endpoint identity, sampled with each frame's first
  beat.
- ``s_axi_*``: AXI stream slave, IPv4 frames from the eth parser's
  demux.
- ``m_axi_*``: AXI stream master, the L4 payload cut at
  ``total_length``.
- ``m_sel``, ``m_src_ip``, ``m_dst_ip``, ``m_protocol``,
  ``m_length``: decoded header side-band, stable for the whole payload
  frame.

64-bit stream
-------------

``axi_stream_ipv4_parser_64b`` is the same parser on a 64-bit stream,
for 10G Ethernet: byte ``n`` of a frame in beat ``n / 8``, lane ``n % 8``, lane 0 in
the low bits. ``tkeep`` is read on the last beat only, where the lanes
held start from lane 0; every other beat is full.
The 20-byte header ends in the third beat, so the payload comes out
four lanes down. The header checksum is summed a beat at a time and
folded in one cycle of its own, during which the input waits: one
cycle per packet, before the first payload beat. The payload is cut at
``total_length`` to the byte, Ethernet padding dropped.

Same parameters and ports, with a 64-bit ``tdata`` and an 8-bit
``tkeep`` on both streams. ``make check.iverilog`` runs both benches;
``SIBLING=64b`` points every other target at the 64-bit module.

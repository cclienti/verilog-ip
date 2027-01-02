AXI Stream Ethernet Endpoint, 64-bit stream
===========================================

Description
-----------

The ARP/ICMP endpoint of `rmii_eth_endpoint
<../rmii_eth_endpoint/README.rst>`_ on a 64-bit stream and without a
MAC: everything between the receive and the transmit stream of a 10G
Ethernet MAC, in one clock domain. It answers ARP requests and ICMP
echo requests for ``local_ip`` and consumes everything else silently.

Byte ``n`` of a frame is in beat ``n / 8``, lane ``n % 8``, lane 0 in
the low bits. ``tkeep`` is read on the last beat only, where the lanes
held start from lane 0; every other beat is full.

Receive: frames come in whole, destination MAC to FCS.
`axi_stream_eth_fcs_check_64b
<../axi_stream_eth_fcs_check/README.rst>`_ strips the FCS and flags
bad frames, and the `packet FIFO
<../../../lib/axi_stream_packet_fifo/README.rst>`_ in ``DROP_ON_FULL``
mode absorbs them, so that only complete valid frames exist behind it,
with their length in bytes. ``s_axi_tready`` never falls: a MAC cannot
pause the wire, and a frame that does not fit is dropped. The `eth
parser <../axi_stream_eth_parser/README.rst>`_ steers a packet demux,
IPv4 to the `IPv4 parser <../axi_stream_ipv4_parser/README.rst>`_ and
the `ICMP echo responder <../axi_stream_icmp_echo/README.rst>`_, ARP
to the `ARP responder <../axi_stream_eth_arp/README.rst>`_.

Transmit: a packet mux merges the two responders' frames and
`axi_stream_eth_fcs_gen_64b <../axi_stream_eth_fcs_gen/README.rst>`_
pads them and appends the FCS. A reply leaves without a gap when
``m_axi_tready`` is held, which a MAC transmitter requires.

A transport plugs in from outside. With ``L4_PROTOCOL`` set to an IPv4
protocol number — 17 for UDP, 6 for TCP — the IPv4 parser selects that
protocol beside ICMP: its datagrams leave on ``m_l4_*``, IP header
removed, with the four side-bands a socket needs, and the socket's
Ethernet frames enter on ``s_l4_*``, a third input of the transmit
mux. The side-bands are the parsers' own and hold for the datagram on
``m_l4_*``, as they do for the ICMP echo responder. With
``L4_PROTOCOL`` zero, the default, none of it is generated: ``m_l4_*``
is silent and ``s_l4_*`` is not read. `axi_stream_eth_udp_endpoint_64b
<../axi_stream_eth_udp_endpoint_64b/README.rst>`_ and
`axi_stream_eth_tcp_endpoint_64b
<../axi_stream_eth_tcp_endpoint_64b/README.rst>`_ are this endpoint
with a socket on those ports.

Parameters
----------

- ``LOG2_FIFO_DEPTH``: receive packet FIFO depth in beats, log2
  (default 9, 4096 bytes).
- ``LOG2_ICMP_DEPTH``: ICMP message buffer depth in beats, log2
  (default 8, 2048 bytes). A longer echo request is not answered.
- ``L4_PROTOCOL``: IPv4 protocol number handed to ``m_l4_*``, 0 for
  none (default 0).

Signals
-------

- ``clock``, ``sreset``: clock and synchronous reset, active high.
- ``local_mac``, ``local_ip``: endpoint identity, sampled per frame.
- ``s_axi_*``: AXI stream slave, received frames with their FCS;
  ``tuser`` on any beat flags a frame the MAC knows is bad.
- ``m_axi_*``: AXI stream master, frames to transmit, padded and with
  their FCS.
- ``m_l4_*``: AXI stream master, datagrams of ``L4_PROTOCOL`` for
  ``local_ip``, with ``m_l4_src_ip``, ``m_l4_dst_ip``, ``m_l4_length``
  (bytes) and ``m_l4_src_mac``.
- ``s_l4_*``: AXI stream slave, whole Ethernet frames of the
  transport, without FCS.
- ``learn_valid``, ``learn_mac``, ``learn_ip``: sender mapping of
  every valid ARP packet, one-cycle pulse.

Testing
-------

``axi_stream_eth_endpoint_64b_tb`` plays the MAC on both streams:
ARP requests and echo requests of every message length from 8 to 72
bytes, each reply compared byte for byte with a model, padding and FCS
included, among frames that must stay silent.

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

Parameters
----------

- ``LOG2_FIFO_DEPTH``: receive packet FIFO depth in beats, log2
  (default 9, 4096 bytes).
- ``LOG2_ICMP_DEPTH``: ICMP message buffer depth in beats, log2
  (default 8, 2048 bytes). A longer echo request is not answered.

Signals
-------

- ``clock``, ``sreset``: clock and synchronous reset, active high.
- ``local_mac``, ``local_ip``: endpoint identity, sampled per frame.
- ``s_axi_*``: AXI stream slave, received frames with their FCS;
  ``tuser`` on any beat flags a frame the MAC knows is bad.
- ``m_axi_*``: AXI stream master, frames to transmit, padded and with
  their FCS.
- ``learn_valid``, ``learn_mac``, ``learn_ip``: sender mapping of
  every valid ARP packet, one-cycle pulse.

Testing
-------

``axi_stream_eth_endpoint_64b_tb`` plays the MAC on both streams:
ARP requests and echo requests of every message length from 8 to 72
bytes, each reply compared byte for byte with a model, padding and FCS
included, among frames that must stay silent.

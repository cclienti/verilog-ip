AXI Stream Ethernet UDP Endpoint, 64-bit stream
===============================================

Description
-----------

`axi_stream_eth_endpoint_64b
<../axi_stream_eth_endpoint_64b/README.rst>`_ with a UDP listener
behind it: everything between the two streams of a 10G Ethernet MAC
and an application that receives and sends datagrams, in one clock
domain. It is the 64-bit counterpart of `rmii_eth_udp_endpoint
<../rmii_eth_udp_endpoint/README.rst>`_, without the MAC.

ARP requests and ICMP echo requests for ``local_ip`` are answered as
the endpoint answers them. UDP datagrams for ``local_ip`` leave the
endpoint on its transport ports, ``L4_PROTOCOL`` set to 17, and go to
an `axi_stream_udp_socket_64b
<../axi_stream_udp_socket/README.rst>`_, whose frames join the two
responders' in the transmit mux. Nothing is added here but the wiring:
the two modules say what each does.

``m_app_*`` carries one frame a datagram received on ``listen_port``,
with the station it came from; ``s_app_*`` one frame a datagram to
send, with the station it goes to. Wiring ``m_app`` to ``s_app``, peer
to destination, is the echo server. A datagram without data is not
delivered.

Parameters
----------

- ``LOG2_FIFO_DEPTH``, ``LOG2_ICMP_DEPTH``: the endpoint's (defaults
  9 and 8).
- ``LOG2_RX_DEPTH``, ``LOG2_RX_FRAMES``, ``LOG2_TX_DEPTH``,
  ``LOG2_TX_FRAMES``: the socket's buffers, in beats and in datagrams
  (defaults 8, 6, 8, 6).

Signals
-------

- ``clock``, ``sreset``: clock and synchronous reset, active high.
- ``local_mac``, ``local_ip``, ``listen_port``: endpoint identity and
  the UDP port listened on.
- ``s_axi_*``: AXI stream slave, received frames with their FCS;
  ``s_axi_tready`` is constant one.
- ``m_axi_*``: AXI stream master, frames to transmit, padded and with
  their FCS.
- ``m_app_*``, ``m_app_peer_mac``, ``m_app_peer_ip``,
  ``m_app_peer_port``: received datagrams and their sender.
- ``s_app_*``, ``s_app_dst_mac``, ``s_app_dst_ip``,
  ``s_app_dst_port``: datagrams to send and their destination.
- ``learn_valid``, ``learn_mac``, ``learn_ip``: sender mapping of
  every valid ARP packet, one-cycle pulse.

Testing
-------

``axi_stream_eth_udp_endpoint_64b_tb`` plays the MAC on both streams
and wires ``m_app`` back to ``s_app``. Three stations send datagrams
and echo requests, mixed at random, in bursts of one to four frames
with one idle cycle between two: the frame behind one comes from
another station while the socket still works on the first. Every
frame that leaves must carry a valid FCS and be the next reply owed,
UDP and ICMP each in their order — a datagram built by
``udp_model_pkg`` from the swapped addresses around the same payload,
or the echo reply, byte for byte. Datagrams for another port or
another address, one without data and a frame with a bad FCS must
leave nothing. The run ends on 400 bursts, about 800 datagrams and
250 echo requests, under gaps inside the frames, output backpressure
and a stalled application. Thirteen faults planted in the endpoint's
transport ports and in this wiring are all reported, but one, a
register on ``m_l4_src_mac``, which changes nothing since the socket
reads it later.

::

    cd project
    make check.iverilog
    make check.verilator
    make lint.verilator

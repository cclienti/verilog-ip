AXI Stream Ethernet TCP Endpoint, 64-bit streams
================================================

Description
-----------

`axi_stream_eth_endpoint_64b
<../axi_stream_eth_endpoint_64b/README.rst>`_ with one passive TCP
connection behind it: everything between the two streams of a 10G
Ethernet MAC and an application that reads and writes a byte stream,
in one clock domain. It is the 64-bit counterpart of
`rmii_eth_tcp_endpoint <../rmii_eth_tcp_endpoint/README.rst>`_,
without the MAC.

ARP requests and ICMP echo requests for ``local_ip`` are answered as
the endpoint answers them. TCP segments for ``local_ip`` leave the
endpoint on its transport ports, ``L4_PROTOCOL`` set to 6, and go to
an `axi_stream_tcp_socket_64b
<../axi_stream_tcp_socket/README.rst>`_, whose frames join the two
responders' in the transmit mux. Nothing is added here but the wiring:
the two modules say what each does.

``m_app_*`` carries the received data, a frame a segment, and the
close token, a beat with ``tuser`` set; ``s_app_*`` the data to send,
``tlast`` a push, and the application's own close token. Wiring
``m_app`` to ``s_app`` is the echo server.

Parameters
----------

- ``LOG2_FIFO_DEPTH``, ``LOG2_ICMP_DEPTH``: the endpoint's (defaults
  9 and 8).
- ``LOG2_RX_DEPTH``, ``LOG2_RX_FRAMES``, ``LOG2_TX_DEPTH``,
  ``LOG2_TX_PUSHES``, ``MSS``, ``RTO_CLOCKS``, ``MAX_RETRIES``,
  ``IDLE_CLOCKS``, ``ACK_DELAY_CLOCKS``: the socket's, with its
  defaults.

Signals
-------

- ``clock``, ``sreset``: clock and synchronous reset, active high.
- ``local_mac``, ``local_ip``, ``listen_port``: endpoint identity and
  the TCP port listened on.
- ``s_axi_*``: AXI stream slave, received frames with their FCS;
  ``s_axi_tready`` is constant one.
- ``m_axi_*``: AXI stream master, frames to transmit, padded and with
  their FCS.
- ``m_app_*``: received data; ``m_app_tuser`` is the close token.
- ``s_app_*``: data to send; ``s_app_tuser`` closes.
- ``connected``, ``peer_ip``, ``peer_port``: the connection and its
  peer.
- ``learn_valid``, ``learn_mac``, ``learn_ip``: sender mapping of
  every valid ARP packet, one-cycle pulse.

Testing
-------

``axi_stream_eth_tcp_endpoint_64b_tb`` plays the MAC on both streams
and wires ``m_app`` back to ``s_app``. Three stations connect in turn,
six connections in all; each opens, sends sixty segments of 1 to 300
bytes that the socket echoes, and closes, while the others ping and
knock: an echo request one idle cycle ahead of a segment or behind
it, a SYN from a station that is not the peer. Every frame that leaves
must carry a valid FCS. A TCP frame is parsed by ``tcp_model_pkg``,
checksums included; it must be addressed to the peer — or, for a
reset, to the station that knocked — and carry the bytes owed at its
sequence number. An ICMP frame must be the next echo reply owed. Half
the connections run under output backpressure, half with the
application stalled at random. The `socket's own bench
<../axi_stream_tcp_socket/README.rst>`_ covers the socket; this one
covers what the endpoint adds, the side-bands that tell the socket
who sent what: thirteen faults planted in the endpoint's transport
ports and in this wiring are all reported, but one, a register on
``m_l4_src_mac``, which changes nothing since the sockets read it
four cycles later.

::

    cd project
    make check.iverilog
    make check.verilator
    make lint.verilator

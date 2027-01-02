TCP Transmit Frame Builder
==========================

Description
-----------

The transmit walker of the `TCP socket
<../axi_stream_tcp_socket/README.rst>`_, as a component of its own so
the socket hands it one segment at a time and so it is verified
against the `bench-side model <../tcp_model/README.rst>`_ on its own,
like the `connection machine <../tcp_connection_fsm/README.rst>`_.

Given the header fields the scheduler has chosen and a payload it
reads back from the transmit ring, it emits one complete Ethernet
frame — MAC and IPv4 headers (TTL 64, DF set, a fresh IP checksum),
the TCP header, the MSS option on a SYN-ACK, then the payload — with
both checksums in place, ready for the `packet mux
<../../../lib/axi_stream_packet_mux/README.rst>`_ and the `FCS
generator <../axi_stream_eth_fcs_gen/README.rst>`_. It builds any of
the socket's segment kinds: the flags, ``with_mss``, the payload
length and every header value are inputs, so a SYN-ACK, a data
segment, a pure acknowledgement, a persist probe, a FIN and a reset
are all the same walk with different fields.

The fields are latched on ``start``. A payload of ``pl_len`` bytes is
read back twice through ``pl_addr``/``pl_data`` — once in ``SUM`` to
accumulate the TCP data checksum (the header leaves before the data
and a retransmission re-reads the ring, so the sum cannot be taken at
write time), then again in ``PAYLOAD`` to emit it. ``pl_addr`` is a
0-based offset into the segment; the scheduler maps it onto the ring,
so a retransmission is the same walk with a different base.

The block holds ``m_axi_tready``'s backpressure at every beat and
carries ``m_axi_tuser`` low; the frame it emits never aborts. This
first version sums the fixed header halfwords combinationally, which
is simple and correct; the running-ahead checksum pipeline the socket
README describes is a timing refinement that does not change the
bytes emitted, and is left for when the block is placed in context.

Signals
-------

- ``clock``, ``sreset``: clock and synchronous reset, active high.
- ``start``: one-cycle pulse, begin a frame; all fields below are
  sampled with it.
- ``with_mss``: include the 4-byte MSS option (a SYN-ACK).
- ``pl_len`` (16 bits): payload bytes, 0 for a control segment.
- ``dst_mac``/``src_mac`` (48), ``ip_id`` (16), ``src_ip``/``dst_ip``
  (32), ``src_port``/``dst_port`` (16): the addressing.
- ``seq``/``ack`` (32), ``flags`` (8), ``window`` (16), ``mss`` (16):
  the TCP fields; ``mss`` is used only when ``with_mss``.
- ``pl_addr`` (16, out), ``pl_data`` (8, in): combinational payload
  read-back, the ring byte at the segment offset ``pl_addr``.
- ``m_axi_*``: AXI stream master, one complete Ethernet frame;
  ``m_axi_tuser`` is constant zero.
- ``busy``: high from ``start`` until the last beat.

Parameters
----------

None.

Testing
-------

The bench drives every segment kind and hundreds of random
field/payload combinations, captures the emitted bytes under random
backpressure, and compares them against ``tcp_model_pkg.build_frame``
byte for byte, then parses them back with ``parse_frame`` and checks
every field and the payload. The payload is read for both the sum and
the emit pass, so the two-pass read is exercised, and odd-length
payloads test the checksum's trailing-byte pad. Backpressure is a
ready registered off the clock with a posedge monitor, race-free
across simulators. 1388 checks, ALL TESTS PASSED under
``check.iverilog`` and ``check.verilator``, ``lint.verilator`` clean.
Mutation-tested: a wrong TTL, a dropped payload byte in the sum, a
zeroed MSS value, a TCP length off by one, and the IP checksum bytes
swapped each fail the bench, by 82 to 1041 checks.

64-bit stream
-------------

``tcp_tx_frame_64b`` builds the same frames on a 64-bit stream, for
10G Ethernet: byte ``n`` of a frame in beat ``n / 8``, lane ``n % 8``,
lane 0 in the low bits, ``tkeep`` marking the lanes of the last beat.
It is written for a clock of 156.25 MHz and is not a drop-in
replacement, because the payload is not read twice:

::

    request --> sums, a register   --> descriptor FIFO --+
    fields      per adder              a word a segment   |
                                                          v
    payload --> staging buffer ---------------------> emitter --> frame
    stream      axi_stream_packet_fifo                head_pad

- **The payload comes once, as a stream.** ``start``, taken when
  ``ready`` is high, samples the fields; when ``pl_len`` is not zero
  the payload is then expected on ``s_pl_*``, ``tlast`` on its last
  beat. It goes into a staging buffer while it is summed, so nothing
  is read back and the ring behind it needs no second pass.
- **A segment is staged, then leaves.** A few cycles after the last
  payload beat the fields and the two checksums are pushed as one
  word, ``done`` pulses and ``ready`` comes back: the next segment is
  staged while this one is on the wire. ``done`` says a segment is
  owed to the wire, not that it is on it. Frames leave in the order
  of the requests.
- **Nothing is summed in one cycle**: both checksums run through a
  register per adder, six cycles from the last thing summed.
- **The 54 header bytes fill six beats and six lanes.** The payload
  leaves six lanes up, through an `axi_stream_head_pad
  <../../../lib/axi_stream_head_pad/README.rst>`_, and the end of the
  header takes the six lanes it leaves free.
- **The MSS option goes with a segment without payload only**:
  ``with_mss`` is not read when ``pl_len`` is not zero.

A payload must fit the staging buffer, ``2**LOG2_DEPTH`` beats
(default 8); ``2**LOG2_FRAMES`` segments (default 2) may be staged at
once. A segment costs its beats and about eight cycles: the request,
and the sums settling.

``tcp_tx_frame_64b_tb`` keeps for each request the frame
``build_frame`` builds from the same fields, compares what leaves
byte for byte and parses it back with ``parse_frame``. It walks every
kind, fields and payloads of all ones and all zeros, sixty segments
whose window and identification are chosen so that both folded sums
carry, every payload length from 0 to 42 at three paces of the
output, and 700 random segments back to back, the payload up to the
size of the staging buffer. Requests are made as soon as ``ready``
allows, the request inputs are scrambled once taken, and the first
payload beat is at times presented with the request, as a source may.

Forty mutations each fail the bench. Six passed at first and are what
added the carry cases and the early payload beat: the end-around
carry of either fold, which random fields exercise about once in a
thousand frames, and the gating of the payload stream outside a
request. Two more showed sum registers a bit wider than their largest
value, which were narrowed.

``make check.iverilog`` runs every bench; ``SIBLING=64b`` points every
other target at the 64-bit module.


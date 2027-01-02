TCP Receive Segment Parser
==========================

Description
-----------

The receive walker of the `TCP socket
<../axi_stream_tcp_socket/README.rst>`_, as a component of its own so
it is verified against the `bench-side model <../tcp_model/README.rst>`_
on its own, like the `connection machine
<../tcp_connection_fsm/README.rst>`_ and the `transmit builder
<../tcp_tx_frame/README.rst>`_. It is the streaming twin of the
model's ``parse_tcp``.

It decodes and validates one TCP segment as the `IPv4 parser
<../axi_stream_ipv4_parser/README.rst>`_ and `packet demux
<../../../lib/axi_stream_packet_demux/README.rst>`_ deliver it — the
L4 unit, cut at ``total_length``, with ``s_src_ip``/``s_dst_ip``/
``s_length`` beside its first beat — and streams the payload out. It
knows nothing of the connection: the record match, the in-order and
window decisions, the events and the receive FIFO are the socket's,
wrapped around this. Keeping it connectionless is what lets it be
checked field-for-field against ``parse_tcp`` with no state to set up.

Validation is on the fly: at least 20 bytes, a data offset of at
least 5 that fits ``s_length``, a TCP checksum over the pseudo-header,
header and data that verifies, and no ``tuser`` on any beat. The
header fields are registered as their bytes pass and are stable from
``hdr_valid`` to ``seg_done``. Options are walked and the MSS option
is read; every other option is skipped, and the walk is bounded by
the header length so a malformed option cannot run into the payload.
The payload leaves on ``m_pl_*``, its ``tlast`` the segment's last
byte; ``m_pl_tuser`` is raised on that last beat when the segment
failed — the doom the socket's receive FIFO honours, so a bad segment
written speculatively is rolled back. A structurally bad segment (a
data offset that does not fit) is consumed to its end with no payload
emitted and ``seg_ok`` low.

Clean FSM for the socket's benchmark goal: ``IDLE``, ``HEADER``,
``OPTIONS``, ``PAYLOAD``, ``DROP``, with the option walk a small
second machine; the byte counter, the field registers and the
checksum accumulator are datapath. Header, options and drop bytes are
consumed unconditionally; only the payload waits on ``m_pl_tready``,
which is where a stall propagates back to ``s_axi_tready``.

The checksum accumulator stays folded to 16 bits after every byte
rather than growing to 32 and folding twice at the end — RFC 1071
allows folding at any point in a ones'-complement sum, and two 16-bit
values can only ever carry one bit out, so a single fold always
suffices. Every byte after the first is one 16-bit add (the folded
accumulator plus the byte) and that same shared fold; the first byte
also carries the pseudo-header's six terms into it, rather than
reducing them in a fold of their own first — ``s_src_ip``/``s_dst_ip``
only become valid on the cycle the first byte is accepted, with no
lead time to pre-register anything, so a separate reduction would
only add depth to a cycle every segment is guaranteed to pass
through. That mistake was made once already here: an earlier version
gave the pseudo-header its own two-stage fold on the reasoning that
it runs once per segment rather than once per byte, which static
timing analysis does not credit — measured on the `Zedboard TCP
endpoint <../../../boards/zedboard/tcp_endpoint/README.rst>`_, that
version barely moved the fabric-domain setup slack because the
pseudo-header path had become the new bottleneck. The original,
un-folded 32-bit accumulator measured 0.302 ns of slack and 17 CARRY4
levels; see that README for the figures after this fix.

Signals
-------

- ``clock``, ``sreset``: clock and synchronous reset, active high.
- ``s_axi_*``: AXI stream slave, one TCP segment; ``s_axi_tuser`` on
  any beat fails it.
- ``s_src_ip``, ``s_dst_ip`` (32), ``s_length`` (16): the parser
  side-bands, sampled on the first beat, for the pseudo-header
  checksum and the length checks.
- ``m_pl_*``: AXI stream master, the payload; ``m_pl_tuser`` on the
  last beat is the doom for a failed segment.
- ``src_port``/``dst_port`` (16), ``seq_num``/``ack_num`` (32),
  ``flags`` (8), ``window``/``urgent`` (16), ``mss`` (16, 0 when
  absent), ``payload_len`` (16): the decoded header, stable from
  ``hdr_valid`` to ``seg_done``.
- ``hdr_valid``: pulse, the 20-byte header parsed and structurally
  sound.
- ``seg_done``: pulse, the segment ended.
- ``seg_ok``: with ``seg_done``, the segment fully validated.

Parameters
----------

None.

Testing
-------

The bench drives segments built by ``tcp_model_pkg`` under random
payload backpressure and checks the decoded fields, the pass/fail
verdict and the streamed payload against ``parse_tcp`` and
``tcp_payload`` — an independent decoder. Good segments of every kind
and length, a hand-built option list (two NOPs, MSS, a window-scale
option, EOL, padding) whose MSS must be read from behind the NOPs, a
data offset below 5 that must be dropped, single-byte damages to the
header, a payload byte and the checksum field that must each flip the
verdict and doom the payload, a ``tuser`` mid-segment that must fail
it, and one directed vector, found by search rather than by hand,
whose source, destination and first payload byte make the shared
fold carry out on the first byte — the same class of gap the IPv4
parser's checksum commit found and closed the same way. 1256 checks,
ALL TESTS PASSED under ``check.iverilog`` and ``check.verilator``,
``lint.verilator`` clean. Mutation-tested: a corrupted sequence byte,
the checksum comparison inverted, the data-offset lower-bound check
removed, the MSS high byte zeroed, the payload doom held low, the
carry-back dropped from a byte's fold, a byte placed in the wrong
halfword, and the carry-back dropped from the first byte's fold each
fail the bench, by 1 to 369 checks.

64-bit stream
-------------

``tcp_rx_parser_64b`` is the same walker on a 64-bit stream, for 10G
Ethernet: byte ``n`` of a segment in beat ``n / 8``, lane ``n % 8``,
lane 0 in the low bits. ``tkeep`` is read on the last beat only, where
the lanes held start from lane 0; every other beat is full. It is
written for a clock of 156.25 MHz and is not a drop-in replacement:

- **Nothing stalls.** ``s_axi_tready`` is constant one and the payload
  output has no ``tready``: the consumer takes every beat, and dooms
  what it does not want.
- **Everything leaves four cycles late.** The checksum runs through a
  register per adder, so its verdict follows the last beat by four
  cycles. The header fields, ``hdr_valid``, ``seg_done`` and the
  payload are all delayed to meet it and keep, among themselves, the
  order they have on the input: fields stable from ``hdr_valid`` to
  ``seg_done``, ``hdr_valid`` no later than the first payload beat.
  The last payload beat comes with ``seg_done`` or in the cycle after.
- **The side-bands come out too**, ``m_src_ip``, ``m_dst_ip`` and
  ``m_src_mac``, delayed like the fields: the live ones on the input
  already belong to a later segment.
- **The payload is realigned.** It starts on lane 0 or lane 4 of a
  beat, after a header of 20 to 60 bytes; an `axi_stream_head_trim
  <../../../lib/axi_stream_head_trim/README.rst>`_ brings it down to
  lane 0, ``tkeep`` on its last beat.
- **A segment must end on the byte** ``s_length`` **gives**, to the
  lane, and one under 20 bytes is never valid, whatever it sums to.
- **Only an MSS option that comes first is read.** Walking a list of
  options eight bytes a cycle is deep logic for a value used once per
  connection. Every common stack puts the MSS first in its SYN; when
  it is not, ``mss`` reads zero and the socket falls back on the
  536-byte default, which is slower and never wrong. The byte-wide
  parser walks the whole list.

``tcp_rx_parser_64b_tb`` keeps a scoreboard of what each segment must
produce and sends them with and without gaps, and with and without a
cycle between two. It covers every header length from 20 to 60 bytes
against every payload length from 0 to 20, a damaged byte at every
position, ``tuser`` on each beat, a stream a byte or a beat off
``s_length`` whose checksum still verifies, segments under 20 bytes
with a checksum that verifies, and 1200 random segments. That last
directed case found a fault the random ones had not: a one-beat
segment right behind a valid one replaced the verdict before the
valid payload's last beat had left.
``make check.iverilog`` runs every bench; ``SIBLING=64b`` points every
other target at the 64-bit module.


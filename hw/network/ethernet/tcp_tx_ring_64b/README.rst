TCP Transmit Ring, 64-bit streams
=================================

Description
-----------

The transmit buffer of the `64-bit TCP socket
<../axi_stream_tcp_socket/README.rst>`_: a ring of ``2**LOG2_DEPTH``
bytes addressed to the byte, written and read eight bytes a cycle
wherever they start.

A TCP sequence number counts bytes. What the application writes a
beat at a time is cut into segments at the peer's MSS, at its window
and at every push, and sent again from the first byte not
acknowledged: a write of one to eight bytes lands on any lane, and a
segment starts on any lane. A byte-wide ring does one byte a cycle; a
ring of 64-bit words would need the two words a beat straddles and a
shifter behind them.

This one is eight memories, one a lane, of a byte a word. The byte at
address ``a`` is in lane ``a % 8`` at word ``a / 8``. Eight bytes in a
row from any address are then one word of each lane — the lanes under
``a % 8`` one word further — and a rotation by ``a % 8`` lanes puts
them in order:

::

    address          16 17 18 19 20 21 22 23 | 24 25 26 27 28 29 30 31
    lane              0  1  2  3  4  5  6  7 |  0  1  2  3  4  5  6  7
    word              2  2  2  2  2  2  2  2 |  3  3  3  3  3  3  3  3

    eight bytes from 21:      lanes 5 6 7 of word 2, lanes 0..4 of word 3
    output lane l:            memory lane (l + 5) % 8

Nothing is carried from one cycle to the next, on either side.

- **Write**: ``wr_en`` stores the lanes of ``wr_data`` that
  ``wr_keep`` marks, a run from lane 0, at ``wr_addr`` and the bytes
  that follow.
- **Read**: ``rd_start``, taken when ``rd_busy`` is low, streams the
  ``rd_len`` bytes from ``rd_addr`` on ``m_axi_*``, eight a beat from
  lane 0, ``tkeep`` and ``tlast`` on the last. ``rd_len`` is one at
  least. The first beat is there the cycle after ``rd_start``, and a
  beat follows a beat while the sink is ready. Only bytes written in
  an earlier cycle may be read.

Addresses wrap at the size of the ring. Nothing here knows which
bytes are in use: the socket keeps the pointers.

Parameters
----------

- ``LOG2_DEPTH``: ring size in bytes, log2, 4 at least. Default 11.

Signals
-------

- ``clock``, ``sreset``: ``sreset`` ends a read; the memory is not
  cleared.
- ``wr_en``, ``wr_addr`` (``LOG2_DEPTH``), ``wr_data`` (64),
  ``wr_keep`` (8): the write.
- ``rd_start``, ``rd_addr`` (``LOG2_DEPTH``), ``rd_len`` (16),
  ``rd_busy``: the read request; ``rd_busy`` is ``m_axi_tvalid``.
- ``m_axi_tdata`` (64), ``m_axi_tkeep`` (8), ``m_axi_tvalid``,
  ``m_axi_tlast``, ``m_axi_tready``: the bytes asked for.

Testing
-------

``tcp_tx_ring_64b_tb`` runs two ring sizes, 64 and 2048 bytes, each
against a byte array. A writer stores beats of one to eight bytes at a
pointer that moves on and wraps, all along; a reader asks for runs of
bytes written in an earlier cycle, from the oldest byte of the ring
to the newest, across the wrap, under random backpressure, and checks
every byte, ``tkeep`` and ``tlast``. Every start lane is read with
every length from 1 to 24, then 3000 random runs a size. A second
request made while a read drains must be ignored, and a stalled beat
must not change.

Fourteen mutations of the ring each fail the bench: a write that does
not rotate, that does not step to the next word, that ignores
``wr_keep``; a read that does the same on its side, that advances
while stalled or ends while stalled, that takes a request while busy;
``tkeep`` and ``tlast`` off by one. The one that ignores ``wr_keep``
passed at first: the bench never read the oldest bytes of the ring,
the only ones a write of too many lanes can damage.

::

    cd project
    make check.iverilog
    make check.verilator
    make lint.verilator

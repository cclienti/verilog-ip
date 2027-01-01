AXI Stream Head Trim
====================

Description
-----------

Removes the first ``s_offset`` lanes of every frame and packs what
follows down to lane 0: the frame that leaves is the frame that came in
without its head, on full beats again. This is what takes a header of a
size known only at run time off a wide stream, or realigns data read
from an address that was not a multiple of the word. `axi_stream_head_pad
<../axi_stream_head_pad/README.rst>`_ does the reverse.

With four lanes and an offset of 1, ``--`` a lane not kept::

    lane       3  2  1  0          3  2  1  0
    beat 0    D2 D1 D0 xx         D3 D2 D1 D0
    beat 1    D6 D5 D4 D3   -->   D7 D6 D5 D4
    beat 2    -- -- D8 D7         -- -- -- D8

A lane is ``DATA_WIDTH / KEEP_WIDTH`` bits, lane 0 in the low bits, and
the first lane of a frame is lane 0 of its first beat. ``tkeep`` is read
on the last beat only, where the lanes held start from lane 0; every
other beat is full. ``s_offset`` is read with the first beat of a frame.

One beat is held: an output beat joins the top lanes of the beat held
with the low lanes of the beat at the input, so it waits for that beat
unless the frame is over or the offset is zero. Throughput is a beat
per cycle. The output frame is a beat shorter than the input when the
last input beat fits in the lanes the shift freed. A frame of
``s_offset`` lanes or fewer leaves nothing and is dropped without a
beat.

``m_axi_tuser`` is the OR of the ``tuser`` of the input beats an output
beat takes lanes from. The output follows the input without a register
and ``s_axi_tready`` follows ``m_axi_tready``: put an
`axi_stream_reg_slice <../axi_stream_reg_slice/README.rst>`_ on either
side to cut those paths.

Parameters
----------

- ``DATA_WIDTH``: beat width (default 64).
- ``KEEP_WIDTH``: lanes of a beat, the ``tkeep`` width (default 8, two
  at least). A lane is ``DATA_WIDTH / KEEP_WIDTH`` bits, so lanes need
  not be bytes.
- ``USER_WIDTH``: ``tuser`` width (default 1).

Signals
-------

- ``clock``, ``sreset``: clock and synchronous reset, active high.
- ``s_offset``: lanes to remove from the head of the frame, 0 to
  ``KEEP_WIDTH - 1``, read with its first beat.
- ``s_axi_*``: AXI stream slave.
- ``m_axi_*``: AXI stream master, the frame without its head.

Testing
-------

``axi_stream_head_trim_tb`` checks four shapes of beat against a model
of the frames, a lane at a time: every length up to three beats with
every offset, then random frames under the four mixes of an input with
or without gaps and an output slow or always ready, a frame too short to leave anything
included, and resets that fall in the middle of a frame. At full rate
it counts the cycles the input waits. The run is the same every time;
``+seed=<n>`` on the simulator's command line draws another one::

    make axi_stream_head_trim_tb && vvp ./axi_stream_head_trim_tb +seed=7

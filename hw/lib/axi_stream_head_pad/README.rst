AXI Stream Head Pad
===================

Description
-----------

Inserts ``s_offset`` lanes of zeros at the head of every frame and
moves what follows up by as many lanes. This is what makes room on a
wide stream for a header of a size known only at run time, or lines
data up with an address that is not a multiple of the word before it is
written. `axi_stream_head_trim <../axi_stream_head_trim/README.rst>`_
does the reverse.

With four lanes and an offset of 1, ``--`` a lane not kept::

    lane       3  2  1  0          3  2  1  0
    beat 0    D3 D2 D1 D0         D2 D1 D0 00
    beat 1    D7 D6 D5 D4   -->   D6 D5 D4 D3
    beat 2                        -- -- -- D7

A lane is ``DATA_WIDTH / KEEP_WIDTH`` bits, lane 0 in the low bits, and
the first lane of a frame is lane 0 of its first beat. ``tkeep`` is read
on the last beat only, where the lanes held start from lane 0; every
other beat is full. ``s_offset`` is read with the first beat of a frame.

An output beat joins the top lanes of the previous input beat with the
low lanes of the current one, so nothing waits. When the last input
beat does not fit in what the shift leaves of the output beat, the
frame gets one beat more and the input waits a cycle for it: throughput
is a beat per cycle but for that one.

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
- ``s_offset``: lanes to insert at the head of the frame, 0 to
  ``KEEP_WIDTH - 1``, read with its first beat.
- ``s_axi_*``: AXI stream slave.
- ``m_axi_*``: AXI stream master, the frame with its head padded.

Testing
-------

``axi_stream_head_pad_tb`` checks four shapes of beat against a model
of the frames, a lane at a time: every length up to three beats with
every offset, then random frames under the four mixes of an input with
or without gaps and an output slow or always ready, the extra beat of a frame that outgrows its last one
included, and resets that fall in the middle of a frame. At full rate
it counts the cycles the input waits. The run is the same every time;
``+seed=<n>`` on the simulator's command line draws another one::

    make axi_stream_head_pad_tb && vvp ./axi_stream_head_pad_tb +seed=7

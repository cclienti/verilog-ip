CRC-32 over Byte Lanes
======================

Description
-----------

Combinational CRC-32 step over the bytes of a stream beat:
``crc_out`` is ``crc_in`` advanced by the lanes ``keep`` marks, lane 0
first, for a ``keep`` that is a run of ones from lane 0. A beat with
no lane kept returns ``crc_in``. The client owns the CRC register, as
with `crc32 <../crc32/README.rst>`_.

There is one ``crc32`` step per byte count, each over the low lanes of
``data``, and ``keep`` selects among their results: the XOR trees run
side by side rather than one byte after the other. Used by
``axi_stream_eth_fcs_gen_64b`` and ``axi_stream_eth_fcs_check_64b``,
where the last beat of a frame holds one to eight bytes.

Parameters
----------

- ``POLY``: reflected polynomial (default ``32'hEDB88320``).
- ``LANES``: byte lanes of a beat (default 8).

Signals
-------

- ``crc_in``: CRC register value before the beat.
- ``data``: the beat, lane ``n`` on bits ``8n+7:8n``.
- ``keep``: lanes held, contiguous from lane 0.
- ``crc_out``: CRC register value after the lanes kept.

Verilog IP Core Library
=======================

This directory contains a collection of reusable, well-documented and verified Verilog IP cores for
digital design projects. Each subdirectory provides a specific function or building block, such as
arithmetic, memory, communication, or control. All modules include testbenches and simulation
environments.

Arithmetic
----------

+---------------------------------------------------------------+----------------------------------------------+
| Module                                                        | Description                                  |
+===============================================================+==============================================+
| `adderc <adderc/README.rst>`_                                 | Adder/Subtractor with Carry In/Out           |
+---------------------------------------------------------------+----------------------------------------------+
| `multiplier <multiplier/README.rst>`_                         | Pipelined Signed/Unsigned Multiplier         |
+---------------------------------------------------------------+----------------------------------------------+
| `smalldiv <smalldiv/README.rst>`_                             | Small Constant Divider                       |
+---------------------------------------------------------------+----------------------------------------------+
| `seqdiv <seqdiv/README.rst>`_                                 | Sequential Divider, radix 2^k                |
+---------------------------------------------------------------+----------------------------------------------+
| `cordic <cordic/README.rst>`_                                 | Sequential CORDIC, rotation and vectoring    |
+---------------------------------------------------------------+----------------------------------------------+
| `barrel <barrel/README.rst>`_                                 | Right Barrel Shifter with sign extension     |
+---------------------------------------------------------------+----------------------------------------------+

Memory
------

+---------------------------------------------------------------+----------------------------------------------+
| Module                                                        | Description                                  |
+===============================================================+==============================================+
| `asdpmem <asdpmem/README.rst>`_                               | Asynchronous Read Dual Port Memory (LUT)     |
+---------------------------------------------------------------+----------------------------------------------+
| `dpmemrf <dpmemrf/README.rst>`_                               | Dual Port Read First Memory                  |
+---------------------------------------------------------------+----------------------------------------------+
| `dpmemwf <dpmemwf/README.rst>`_                               | Dual Port Write First Memory                 |
+---------------------------------------------------------------+----------------------------------------------+
| `nrpmem <nrpmem/README.rst>`_                                 | N-Read-Port Memory (1 write, N async reads)  |
+---------------------------------------------------------------+----------------------------------------------+
| `vliwrf <vliwrf/README.rst>`_                                 | VLIW Multi-Port Register File                |
+---------------------------------------------------------------+----------------------------------------------+
| `shmemif <shmemif/README.rst>`_                               | Multiport Shared Memory Interface            |
+---------------------------------------------------------------+----------------------------------------------+

FIFO
----

+---------------------------------------------------------------+----------------------------------------------+
| Module                                                        | Description                                  |
+===============================================================+==============================================+
| `dclkfifolut <dclkfifolut/README.rst>`_                       | Dual Clock FIFO (LUT-based, Gray pointers)   |
+---------------------------------------------------------------+----------------------------------------------+
| `sclkfifolut <sclkfifolut/README.rst>`_                       | Single Clock FIFO (LUT-based)                |
+---------------------------------------------------------------+----------------------------------------------+
| `sclkfiforeg <sclkfiforeg/README.rst>`_                       | Single Register FIFO (depth=1)               |
+---------------------------------------------------------------+----------------------------------------------+

Encoding & Comparison
---------------------

+---------------------------------------------------------------+----------------------------------------------+
| Module                                                        | Description                                  |
+===============================================================+==============================================+
| `bin2gray <bin2gray/README.rst>`_                             | Combinational Binary to Gray Converter       |
+---------------------------------------------------------------+----------------------------------------------+
| `gray2bin <gray2bin/README.rst>`_                             | Combinational Gray to Binary Converter       |
+---------------------------------------------------------------+----------------------------------------------+
| `cmpgt <cmpgt/README.rst>`_                                   | Signed/Unsigned Greater Than Comparator      |
+---------------------------------------------------------------+----------------------------------------------+
| `cmplt <cmplt/README.rst>`_                                   | Signed/Unsigned Less Than Comparator         |
+---------------------------------------------------------------+----------------------------------------------+
| `rdselb <rdselb/README.rst>`_                                 | Byte Read Select with sign/zero extension    |
+---------------------------------------------------------------+----------------------------------------------+
| `rdselh <rdselh/README.rst>`_                                 | Half-Word Read Select with sign/zero extend  |
+---------------------------------------------------------------+----------------------------------------------+

Arbitration
-----------

+---------------------------------------------------------------+----------------------------------------------+
| Module                                                        | Description                                  |
+===============================================================+==============================================+
| `prra <prra/README.rst>`_                                     | Parallel Round-Robin Arbiter                 |
+---------------------------------------------------------------+----------------------------------------------+
| `prra_lut <prra_lut/README.rst>`_                             | Parallel Round-Robin Arbiter (LUT-based)     |
+---------------------------------------------------------------+----------------------------------------------+

Communication
-------------

+---------------------------------------------------------------+----------------------------------------------+
| Module                                                        | Description                                  |
+===============================================================+==============================================+
| `simple_uart <simple_uart/README.rst>`_                       | Simple UART (TX/RX, 8N1, parameterizable)    |
+---------------------------------------------------------------+----------------------------------------------+

AXI Stream
----------

+---------------------------------------------------------------+----------------------------------------------+
| Module                                                        | Description                                  |
+===============================================================+==============================================+
| `axi_stream_upsizer <axi_stream_upsizer/README.rst>`_         | Widen an AXI stream (tkeep on partial beats) |
+---------------------------------------------------------------+----------------------------------------------+
| `axi_stream_downsizer <axi_stream_downsizer/README.rst>`_     | Narrow an AXI stream (tkeep-aware)           |
+---------------------------------------------------------------+----------------------------------------------+
| `axi_stream_packet_fifo <axi_stream_packet_fifo/README.rst>`_ | Packet FIFO with commit/rollback, drops      |
|                                                               | flagged frames, per-frame info and length    |
+---------------------------------------------------------------+----------------------------------------------+
| `axi_stream_reg_slice <axi_stream_reg_slice/README.rst>`_     | Register slice (skid buffer), registered     |
|                                                               | tready, full throughput                      |
+---------------------------------------------------------------+----------------------------------------------+
| `axi_stream_head_trim <axi_stream_head_trim/README.rst>`_     | Remove the first N lanes of a frame, repack  |
+---------------------------------------------------------------+----------------------------------------------+
| `axi_stream_head_pad <axi_stream_head_pad/README.rst>`_       | Insert N lanes at the head of a frame        |
+---------------------------------------------------------------+----------------------------------------------+
| `axi_stream_packet_mux <axi_stream_packet_mux/README.rst>`_   | Frame-atomic round-robin merge of N streams  |
+---------------------------------------------------------------+----------------------------------------------+
| `axi_stream_packet_demux                                      | Frame-atomic route to N streams, side-band   |
| <axi_stream_packet_demux/README.rst>`_                        | select, discard code                         |
+---------------------------------------------------------------+----------------------------------------------+

Utilities
---------

+---------------------------------------------------------------+----------------------------------------------+
| Module                                                        | Description                                  |
+===============================================================+==============================================+
| `crc32 <crc32/README.rst>`_                                   | CRC-32 combinational step (poly/width param) |
+---------------------------------------------------------------+----------------------------------------------+
| `crc32_lanes <crc32_lanes/README.rst>`_                       | CRC-32 step over the kept lanes of a beat    |
+---------------------------------------------------------------+----------------------------------------------+
| `misc <misc/README.rst>`_                                     | Math functions and simulation assertions     |
+---------------------------------------------------------------+----------------------------------------------+
| `report <report/README.rst>`_                                 | Info/Warning/Error Report Module             |
+---------------------------------------------------------------+----------------------------------------------+

How to Use
----------

1. Browse the subdirectories for the IP core you need.
2. Read the corresponding ``README.rst`` for documentation, parameters, signals, and integration instructions.
3. Integrate the Verilog source files into your project as needed.
4. Use the provided Makefiles and testbenches to simulate and verify your design.

Simulation
----------

Each module has a ``project/`` directory with a ``Makefile``. For example, to simulate ``adderc``:

.. code-block:: bash

   cd adderc/project
   make sim.iverilog    # Icarus Verilog simulation
   make trace.gtkwave   # Simulate and open GTKWave
   make lint.verilator  # Lint with Verilator

License
-------

All source files are licensed under the **CERN Open Hardware Licence Version 2 - Permissive (CERN-OHL-P-2.0)**.
See `LICENSE <../LICENSE>`_ for details.

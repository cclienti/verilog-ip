Sequential Divider
==================

Description
-----------

The ``seqdiv`` module divides two unsigned numbers by restoring division, ``RADIX_BITS``
quotient bits per cycle (radix 2\ :sup:`RADIX_BITS`). A ``start`` pulse latches the operands;
``WIDTH / RADIX_BITS`` cycles later ``done`` pulses for one cycle and the quotient and remainder
hold until the next division. A ``start`` while ``busy`` is ignored. A zero divisor gives a
quotient of all ones and the dividend as remainder. More bits per cycle take fewer cycles but a
longer combinational path.

Parameters
----------

==========  ==============  ===============================================
Name        Default value   Description
==========  ==============  ===============================================
WIDTH       16              Width of the operands and results
RADIX_BITS  1               Quotient bits per cycle, a divisor of WIDTH
==========  ==============  ===============================================

Signals
-------

=========  ============  =============  ======================================
Name       I/O type      Range          Description
=========  ============  =============  ======================================
clock      input logic   1              Clock
sreset     input logic   1              Synchronous reset
start      input logic   1              Pulse: divide the operands
dividend   input logic   [WIDTH-1:0]    Dividend
divisor    input logic   [WIDTH-1:0]    Divisor
quotient   output logic  [WIDTH-1:0]    Quotient
remainder  output logic  [WIDTH-1:0]    Remainder
busy       output logic  1              High while a division runs
done       output logic  1              One cycle, the results are in place
=========  ============  =============  ======================================

Example Instantiation
---------------------

.. code-block:: verilog

   seqdiv #(
     .WIDTH(16),
     .RADIX_BITS(2)
   ) u_seqdiv (
     .clock(clock),
     .sreset(sreset),
     .start(start),
     .dividend(dividend),
     .divisor(divisor),
     .quotient(quotient),
     .remainder(remainder),
     .busy(busy),
     .done(done)
   );

Pipelined version
-----------------

The ``seqdiv_pipe`` module is the same division with one stage per cycle of ``seqdiv``:
``WIDTH / RADIX_BITS`` stages of ``RADIX_BITS`` quotient bits each, and a division taken at every
cycle. Operands given with ``in_valid`` come out with ``out_valid``, ``WIDTH / RADIX_BITS`` + 1
cycles later, the cycle ``seqdiv`` pulses ``done`` for the same ``start``. It has the parameters
of ``seqdiv`` and no ``busy``. ``sreset`` clears the valid bits only, which drops the divisions
under way; ``quotient`` and ``remainder`` change at every cycle and mean something with
``out_valid`` only. There is no stall: a result must be taken when it comes out.

=========  ============  =============  ======================================
Name       I/O type      Range          Description
=========  ============  =============  ======================================
clock      input logic   1              Clock
sreset     input logic   1              Synchronous reset
in_valid   input logic   1              Divide the operands
dividend   input logic   [WIDTH-1:0]    Dividend
divisor    input logic   [WIDTH-1:0]    Divisor
out_valid  output logic  1              The results are those of a division
quotient   output logic  [WIDTH-1:0]    Quotient
remainder  output logic  [WIDTH-1:0]    Remainder
=========  ============  =============  ======================================

The ``seqdiv_pipe_srt`` module has the same parameters, the same ports and the same results, by
radix-2 SRT division. The partial remainder is kept as a sum and a carry: a step chooses a
quotient digit of 1, 0 or -1 from four bits of each and adds in one row of carry-save adders, so
its delay does not depend on ``WIDTH``, where a step of ``seqdiv_pipe`` is a subtraction over the
whole width. It needs the divisor shifted left until its upper bit is set, and one addition over
the whole width at the end, which cost four stages: a division comes out ``WIDTH / RADIX_BITS``
+ 5 cycles after ``in_valid``. ``WIDTH`` is 4 or more.

The ``seqdiv_pipe_par`` module has the same ports and the same results again, for a short
latency. It divides in radix 2\ :sup:`RADIX_BITS` and, at each step, subtracts every multiple of
the divisor side by side and keeps the largest that fits: a step of ``RADIX_BITS`` quotient bits
is one subtraction deep, where ``seqdiv_pipe`` chains as many. Its steps are spread over
``STAGES`` stages, and a division comes out ``STAGES`` + 1 cycles after ``in_valid``. A step
subtracts only on the bits its remainder can have, so the first steps are short and the stages
that hold one step more than the others are the first ones.

==========  ==============  ===============================================
Name        Default value   Description
==========  ==============  ===============================================
WIDTH       16              Width of the operands and results
RADIX_BITS  2               Quotient bits per step, 1 to 4
STAGES      5               Stages, 1 to the number of steps
==========  ==============  ===============================================

Which one to take, from runs at 32 bits on a Kintex UltraScale+ (xcku5p, -2), out of context,
placed and routed:

================  ==========  ========  =======  =====  ===========  ===============
Module            RADIX_BITS  Stages    Latency  LUTs   Flip-flops   Clock
================  ==========  ========  =======  =====  ===========  ===============
seqdiv_pipe       8           4         5        1611   379          139 MHz
seqdiv_pipe_par   2           4         5        1748   426          186 MHz
seqdiv_pipe_par   2           5         6        1472   512          250 MHz
seqdiv_pipe       2           16        17       1627   1196         489 MHz
seqdiv_pipe_srt   2           16        21       2430   2189         555 MHz or more
================  ==========  ========  =======  =====  ===========  ===============

``seqdiv_pipe_par`` in 5 stages met a constraint of 4 ns by 6 ps, and gave 248 MHz under one of
3.7 ns; its line in 4 stages was measured on an experimental version of the module with the
same logic. ``seqdiv_pipe_srt`` met its constraint of 2 ns, and an experimental version reached
627 MHz. A radix of 8 or 16 in ``seqdiv_pipe_par`` was slower and larger than a radix of 4, and
so was a radix of 4 in an SRT divider.

Each is a top of its own for the lint and the synthesis:

.. code-block:: bash

   cd project
   make lint.verilator TOP_MODULE=seqdiv_pipe
   make impl.vivado    TOP_MODULE=seqdiv_pipe_srt
   make impl.vivado    TOP_MODULE=seqdiv_pipe_par

Simulation
----------

.. code-block:: bash

   cd project
   make check.iverilog   # Run the bench with Icarus Verilog
   make check.verilator  # Run the bench with Verilator

Testing
-------

The bench runs one lane per ``RADIX_BITS`` of 1, 2, 4 and 8 on shared random stimulus: operands
of any size and small ones, zero divisors, ``start`` pulses while busy and reset pulses
mid-division. Each result is checked against the ``/`` and ``%`` operators.

Each lane also holds the pipelined dividers: ``seqdiv_pipe`` and ``seqdiv_pipe_srt`` at that
``RADIX_BITS``, and ``seqdiv_pipe_par`` at a radix and a number of stages of the lane's own (one
bit per step in 5 stages, two with a register after each step, three in 4 stages, four in one
stage). Every ``start`` pulse is their ``in_valid``, those ``seqdiv`` ignores while busy
included: several divisions are under way at once, a quarter of them right behind another. For
each, a model of the divisions in flight gives ``out_valid`` at every cycle, and each result is
checked against ``/`` and ``%``.

License
-------

This module is licensed under the **CERN Open Hardware Licence Version 2 - Permissive (CERN-OHL-P-2.0)**.
See `LICENSE <../../LICENSE>`_ for details.

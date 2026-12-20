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
mid-division. Each result is checked against the ``/`` and ``%`` operators. Each lane also runs
two behavioural versions of the divider, ``seqdiv_lw_roll`` and ``seqdiv_lw_unr`` (the cycle loop
kept or unrolled), lowered by ``verilower`` at that ``RADIX_BITS``, and compares every output with
``seqdiv`` on every cycle.

License
-------

This module is licensed under the **CERN Open Hardware Licence Version 2 - Permissive (CERN-OHL-P-2.0)**.
See `LICENSE <../../LICENSE>`_ for details.

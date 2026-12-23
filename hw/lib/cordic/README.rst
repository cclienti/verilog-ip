Sequential CORDIC
=================

Description
-----------

The ``cordic`` module rotates a vector by an angle, or finds the magnitude and the angle of a
vector, with shifts and additions only. It runs ``WIDTH`` iterations, ``STEPS`` per cycle. A
``start`` pulse takes the operands; ``WIDTH / STEPS`` cycles later ``done`` pulses for one cycle
and the results hold until the next operation. A ``start`` while ``busy`` is ignored. More
iterations per cycle take fewer cycles but a longer combinational path.

- **Rotation** (``vectoring`` = 0): (``x_out``, ``y_out``) is (``x_in``, ``y_in``) turned by
  ``z_in``, ``z_out`` what is left of the angle.
- **Vectoring** (``vectoring`` = 1): ``x_out`` is the magnitude of (``x_in``, ``y_in``), ``z_out``
  is ``z_in`` plus its angle, ``y_out`` what is left of y.

Angles cover the whole turn, 2\ :sup:`WIDTH` for a turn. ``x_out`` and ``y_out`` carry the gain of
the algorithm, 1.6468, hence their two extra bits. For a sine and a cosine of amplitude A, rotate
(A / 1.6468, 0). The angle of a null vector has no meaning.

Parameters
----------

=====  ==============  ==================================================
Name   Default value   Description
=====  ==============  ==================================================
WIDTH  16              Width of the coordinates and angles, 8 to 24
STEPS  1               Iterations per cycle, a divisor of WIDTH
=====  ==============  ==================================================

Signals
-------

=========  ===================  =============  ======================================
Name       I/O type             Range          Description
=========  ===================  =============  ======================================
clock      input logic          1              Clock
sreset     input logic          1              Synchronous reset
start      input logic          1              Pulse: take the operands
vectoring  input logic          1              Mode: 1 vectoring, 0 rotation
x_in       input logic signed   [WIDTH-1:0]    Vector, x
y_in       input logic signed   [WIDTH-1:0]    Vector, y
z_in       input logic          [WIDTH-1:0]    Angle
x_out      output logic signed  [WIDTH+1:0]    Result, x or magnitude, with the gain
y_out      output logic signed  [WIDTH+1:0]    Result, y, with the gain
z_out      output logic         [WIDTH-1:0]    Result, angle
busy       output logic         1              High while an operation runs
done       output logic         1              One cycle, the results are in place
=========  ===================  =============  ======================================

Example Instantiation
---------------------

.. code-block:: verilog

   cordic #(
     .WIDTH(16),
     .STEPS(2)
   ) u_cordic (
     .clock(clock),
     .sreset(sreset),
     .start(start),
     .vectoring(vectoring),
     .x_in(x_in),
     .y_in(y_in),
     .z_in(z_in),
     .x_out(x_out),
     .y_out(y_out),
     .z_out(z_out),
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

The bench runs one lane per ``STEPS`` of 1, 2 and 4 on shared random stimulus: vectors of any
size, small ones and extremes, angles over the whole turn, ``start`` pulses while busy and reset
pulses mid-operation. Each result is checked against the same operation in real numbers: within 5
units on ``x_out`` and ``y_out``, and 2 on ``z_out`` for a vector of 4096 or longer. Each lane also
runs two behavioural versions, ``cordic_lw_roll`` and ``cordic_lw_unr`` (the cycle loop kept or
unrolled), lowered by ``verilower`` at that ``STEPS``, and compares every output with ``cordic`` on
every cycle.

License
-------

This module is licensed under the **CERN Open Hardware Licence Version 2 - Permissive (CERN-OHL-P-2.0)**.
See `LICENSE <../../LICENSE>`_ for details.

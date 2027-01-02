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

Pipelined version
-----------------

The ``cordic_pipe`` module is the same CORDIC with its ``WIDTH`` iterations spread over
``STAGES`` stages, and an operation taken at every cycle. Operands given with ``in_valid`` come
out with ``out_valid``, ``STAGES`` + 1 cycles later, with the bits ``cordic`` gives. ``STAGES``
need not divide ``WIDTH``: each stage has ``WIDTH / STAGES`` iterations and the first ones one
more. It has no ``busy``. The iteration numbers of a stage are constants, so its shifts are wires
where ``cordic`` has shifters. ``sreset`` clears the valid bits only, which
drops the operations under way; the results change at every cycle and mean something with
``out_valid`` only. There is no stall: a result must be taken when it comes out.

=======  ==============  ===============================================
Name     Default value   Description
=======  ==============  ===============================================
WIDTH    16              Width of the coordinates and angles, 8 to 24
STAGES   5               Stages, 1 to WIDTH
=======  ==============  ===============================================

Runs on a Kintex UltraScale+ (xcku5p, -2), out of context, placed and routed. Each met its
constraint, so the clock is a floor:

=====  ======  =======  =====  ==========  ===========
WIDTH  STAGES  Latency  LUTs   Flip-flops  Clock
=====  ======  =======  =====  ==========  ===========
16     16      17       1077   1056        815 MHz
16     8       9        1084   551         457 MHz
16     4       5        1086   302         266 MHz
24     24      25       2269   2239        712 MHz
24     12      13       2277   1154        407 MHz
24     6       7        2276   622         247 MHz
24     5       6        2291   537         212 MHz
=====  ======  =======  =====  ==========  ===========

The rates of the first line of each width are those of the logic, above what the clock network
of the device allows.

=========  ===================  =============  ======================================
Name       I/O type             Range          Description
=========  ===================  =============  ======================================
clock      input logic          1              Clock
sreset     input logic          1              Synchronous reset
in_valid   input logic          1              Take the operands
vectoring  input logic          1              Mode: 1 vectoring, 0 rotation
x_in       input logic signed   [WIDTH-1:0]    Vector, x
y_in       input logic signed   [WIDTH-1:0]    Vector, y
z_in       input logic          [WIDTH-1:0]    Angle
out_valid  output logic         1              The results are those of an operation
x_out      output logic signed  [WIDTH+1:0]    Result, x or magnitude, with the gain
y_out      output logic signed  [WIDTH+1:0]    Result, y, with the gain
z_out      output logic         [WIDTH-1:0]    Result, angle
=========  ===================  =============  ======================================

It is a top of its own for the lint and the synthesis:

.. code-block:: bash

   cd project
   make lint.verilator TOP_MODULE=cordic_pipe
   make impl.vivado    TOP_MODULE=cordic_pipe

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
units on ``x_out`` and ``y_out``, and 2 on ``z_out`` for a vector of 4096 or longer.

Each lane also holds ``cordic_pipe``, in 16, 6 and 1 stages: one iteration per stage, a number
of stages that does not divide the iterations (3, 3, 3, 3, 2, 2), and all of them in one stage. Every ``start``
pulse is its ``in_valid``, those ``cordic`` ignores while busy included: several operations are under way at
once, a quarter of them right behind another. A model of the operations in flight gives
``out_valid`` at every cycle, each result is checked against real numbers within the same
bounds, and each result of ``cordic`` is compared bit for bit with the one ``cordic_pipe`` gives
for the same ``start``, which the bench delays up to the cycle of ``cordic``.

License
-------

This module is licensed under the **CERN Open Hardware Licence Version 2 - Permissive (CERN-OHL-P-2.0)**.
See `LICENSE <../../LICENSE>`_ for details.

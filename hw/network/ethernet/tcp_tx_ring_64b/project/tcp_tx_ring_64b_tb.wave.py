# -*- python -*-
"""Wavedisp file for module tcp_tx_ring_64b_tb."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator():
    """Generator for module tcp_tx_ring_64b_tb."""
    testbench = Hierarchy("tcp_tx_ring_64b_tb")
    testbench.add(Disp(["errors", "done"]))

    # One instance per ring size, the first with its internals
    for g in range(2):
        inst = testbench.add(Hierarchy(f"gen_cfg[{g}].dut"))
        inst.include("tcp_tx_ring_64b.wave.py", internals=(g == 0))

    return testbench

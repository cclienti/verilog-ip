# -*- python -*-
"""Wavedisp file for module tcp_tx_frame_64b_tb."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator():
    """Generator for module tcp_tx_frame_64b_tb."""
    testbench = Hierarchy("tcp_tx_frame_64b_tb")
    testbench.add(Disp(["errors", "checks", "owed", "frames", "dones", "ready_mode"]))

    inst = testbench.add(Hierarchy("dut"))
    inst.include("tcp_tx_frame_64b.wave.py", internals=True)

    return testbench

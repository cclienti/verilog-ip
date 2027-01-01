# -*- python -*-
"""Wavedisp file for module crc32_lanes_tb."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator():
    """Generator for module crc32_lanes_tb."""
    testbench = Hierarchy("crc32_lanes_tb")
    for g in range(4):
        inst = testbench.add(Hierarchy(f"gen_lanes[{g}].crc32_lanes_inst"))
        inst.include("crc32_lanes.wave.py")
    return testbench

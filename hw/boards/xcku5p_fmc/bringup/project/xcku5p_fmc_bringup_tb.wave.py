# -*- python -*-
"""Wavedisp file for module xcku5p_fmc_bringup_tb."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator():
    """Generator for module xcku5p_fmc_bringup_tb."""
    testbench = Hierarchy("xcku5p_fmc_bringup_tb")

    inst = testbench.add(Hierarchy("xcku5p_fmc_bringup_inst"))
    inst.include("xcku5p_fmc_bringup.wave.py", internals=True)

    return testbench

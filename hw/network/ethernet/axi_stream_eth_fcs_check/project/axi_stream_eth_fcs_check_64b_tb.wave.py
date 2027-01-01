# -*- python -*-
"""Wavedisp file for module axi_stream_eth_fcs_check_64b_tb."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator():
    """Generator for module axi_stream_eth_fcs_check_64b_tb."""
    testbench = Hierarchy("axi_stream_eth_fcs_check_64b_tb")

    inst = testbench.add(Hierarchy("axi_stream_eth_fcs_check_64b_inst"))
    inst.include("axi_stream_eth_fcs_check_64b.wave.py", internals=True)

    return testbench

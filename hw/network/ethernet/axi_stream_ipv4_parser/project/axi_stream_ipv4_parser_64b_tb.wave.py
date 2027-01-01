# -*- python -*-
"""Wavedisp file for module axi_stream_ipv4_parser_64b_tb."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator():
    """Generator for module axi_stream_ipv4_parser_64b_tb."""
    testbench = Hierarchy("axi_stream_ipv4_parser_64b_tb")

    # One instance per configuration, the first with its internals
    for g in range(2):
        inst = testbench.add(Hierarchy(f"gen_cfg[{g}].dut"))
        inst.include("axi_stream_ipv4_parser_64b.wave.py", internals=(g == 0))

    return testbench

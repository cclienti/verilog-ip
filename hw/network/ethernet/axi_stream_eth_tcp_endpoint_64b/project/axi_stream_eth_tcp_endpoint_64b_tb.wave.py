# -*- python -*-
"""Wavedisp file for module axi_stream_eth_tcp_endpoint_64b_tb."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator():
    """Generator for module axi_stream_eth_tcp_endpoint_64b_tb."""
    testbench = Hierarchy("axi_stream_eth_tcp_endpoint_64b_tb")
    testbench.add(Disp(["errors", "checks", "fcount", "n_tcp", "n_icmp", "n_rst", "peer", "knock",
                        "sent_n", "echo_hi", "acked", "loop_en"]))

    inst = testbench.add(Hierarchy("dut"))
    inst.include("axi_stream_eth_tcp_endpoint_64b.wave.py", internals=True)

    return testbench

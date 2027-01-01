# -*- python -*-
"""Wavedisp file for module rgmii_mac_rx_tb."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator():
    """Generator for module rgmii_mac_rx_tb."""
    testbench = Hierarchy("rgmii_mac_rx_tb")
    inst = testbench.add(Hierarchy("rgmii_mac_rx_inst"))
    inst.include("rgmii_mac_rx.wave.py")
    return testbench

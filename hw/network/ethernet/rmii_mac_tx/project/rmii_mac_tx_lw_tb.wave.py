# -*- python -*-
"""Wavedisp file for module rmii_mac_tx_lw_tb."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Disp


def generator():
    """Generator for module rmii_mac_tx_lw_tb: the hand-written reference in
    full, the two lowered variants by their outputs only."""
    testbench = Hierarchy("rmii_mac_tx_lw_tb")
    ref = testbench.add(Hierarchy("ref_inst"))
    ref.include("rmii_mac_tx.wave.py")

    for inst in ("dec_inst", "reg_inst"):
        lowered = testbench.add(Hierarchy(inst))
        lowered.add(Disp(["axi_tready", "txd", "txen"]))

    return testbench

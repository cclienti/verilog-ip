# -*- python -*-
"""Wavedisp file for module tcp_rx_parser_lw_tb."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Disp


def generator():
    """Generator for module tcp_rx_parser_lw_tb: the hand-written reference
    by its ports, each lowered variant by its state and the flags it hands
    to the logic around the process."""
    testbench = Hierarchy("tcp_rx_parser_lw_tb")
    testbench.add(Disp(["errors", "cycle", "seg_len", "pos"]))

    ref = testbench.add(Hierarchy("ref_inst"))
    ref.include("tcp_rx_parser.wave.py")
    ref.add(Disp(["state", "cnt", "opt_state"]))

    for inst in ("dec_inst", "reg_inst"):
        lowered = testbench.add(Hierarchy(inst))
        lowered.add(Disp(["s_axi_tready", "m_pl_tvalid", "hdr_valid", "seg_done", "seg_ok", "mss",
                          "__fsm_state", "in_idle", "in_payload", "at_byte19", "opt_left"]))

    return testbench

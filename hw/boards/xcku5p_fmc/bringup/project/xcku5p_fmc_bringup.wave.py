# -*- python -*-
"""Wavedisp file for module xcku5p_fmc_bringup."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator(internals=False):
    """Generator for module xcku5p_fmc_bringup."""
    blk = Block()
    blk.add(Disp("sys_clk_p"))
    blk.add(Disp("sys_clk_n"))
    blk.add(Disp("key_n"))
    blk.add(Disp("uart_rx"))
    blk.add(Disp("uart_tx"))
    blk.add(Disp("led"))

    if internals:
        internal = blk.add(Group("Internal"))
        internal.add(Disp(["clock", "rst_shift", "sreset"]))
        internal.add(Disp(["key_sync", "rx_sync"]))
        internal.add(Disp(["rx_value", "rx_ready"]))
        internal.add(Disp(["hold", "hold_valid", "tx_busy"]))
        internal.add(Disp(["tx_value", "tx_write", "tx_done"]))
        internal.add(Disp(["beat_cnt", "rx_stretch", "tx_stretch"]))

    return blk

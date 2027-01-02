# -*- python -*-
"""Wavedisp file for module tcp_tx_ring_64b."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator(internals=False):
    """Generator for module tcp_tx_ring_64b."""
    blk = Block()
    blk.add(Disp("clock"))
    blk.add(Disp("sreset"))
    blk.add(Disp(["wr_en", "wr_addr", "wr_data", "wr_keep"]))
    blk.add(Disp(["rd_start", "rd_addr", "rd_len", "rd_busy"]))
    blk.add(Disp(["m_axi_tvalid", "m_axi_tlast", "m_axi_tdata", "m_axi_tkeep", "m_axi_tready"]))

    if internals:
        internal = blk.add(Group("Internal"))
        internal.add(Disp(["valid_q", "off_q", "word_q", "rem_q", "take", "advance"]))

    return blk

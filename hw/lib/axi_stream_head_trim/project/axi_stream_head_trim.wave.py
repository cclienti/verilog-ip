# -*- python -*-
"""Wavedisp file for module axi_stream_head_trim."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator(internals=False):
    """Generator for module axi_stream_head_trim."""
    blk = Block()
    blk.add(Disp("clock"))
    blk.add(Disp("sreset"))
    blk.add(Disp("s_offset"))
    blk.add(Disp("s_axi_tvalid"))
    blk.add(Disp("s_axi_tlast"))
    blk.add(Disp("s_axi_tdata"))
    blk.add(Disp("s_axi_tkeep"))
    blk.add(Disp("s_axi_tuser"))
    blk.add(Disp("s_axi_tready"))
    blk.add(Disp("m_axi_tvalid"))
    blk.add(Disp("m_axi_tlast"))
    blk.add(Disp("m_axi_tdata"))
    blk.add(Disp("m_axi_tkeep"))
    blk.add(Disp("m_axi_tuser"))
    blk.add(Disp("m_axi_tready"))

    if internals:
        internal = blk.add(Group("Internal"))
        internal.add(Disp("first"))
        internal.add(Disp("q_valid"))
        internal.add(Disp("q_last"))
        internal.add(Disp("q_lanes"))
        internal.add(Disp("offset_q"))
        internal.add(Disp("joined"))
        internal.add(Disp("absorbed"))
        internal.add(Disp("runt"))

    return blk

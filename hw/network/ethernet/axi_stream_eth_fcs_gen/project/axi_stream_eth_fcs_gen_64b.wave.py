# -*- python -*-
"""Wavedisp file for module axi_stream_eth_fcs_gen_64b."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator(internals=False):
    """Generator for module axi_stream_eth_fcs_gen_64b."""
    blk = Block()
    blk.add(Disp("clock"))
    blk.add(Disp("sreset"))
    blk.add(Disp("s_axi_tdata"))
    blk.add(Disp("s_axi_tkeep"))
    blk.add(Disp("s_axi_tuser"))
    blk.add(Disp("s_axi_tvalid"))
    blk.add(Disp("s_axi_tlast"))
    blk.add(Disp("s_axi_tready"))
    blk.add(Disp("m_axi_tdata"))
    blk.add(Disp("m_axi_tkeep"))
    blk.add(Disp("m_axi_tuser"))
    blk.add(Disp("m_axi_tvalid"))
    blk.add(Disp("m_axi_tlast"))
    blk.add(Disp("m_axi_tready"))

    if internals:
        internal = blk.add(Group("Internal"))
        internal.add(Disp("q_valid"))
        internal.add(Disp("q_kind"))
        internal.add(Disp("q_keep"))
        internal.add(Disp("beat_idx"))
        internal.add(Disp("aborted"))
        internal.add(Disp("pad_pending"))
        internal.add(Disp("crc"))

    return blk

# -*- python -*-
"""Wavedisp file for module rgmii_mac_rx."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator():
    """Generator for module rgmii_mac_rx."""
    blk = Block()
    blk.add(Disp("clock"))
    blk.add(Disp("srst"))
    blk.add(Disp("rxd"))
    blk.add(Disp("rx_dv"))
    blk.add(Disp("rx_er"))
    blk.add(Disp("axi_tvalid"))
    blk.add(Disp("axi_tlast"))
    blk.add(Disp("axi_tdata"))
    blk.add(Disp("axi_tuser"))
    blk.add(Disp("axi_tready"))

    internal = blk.add(Group("Internal"))
    internal.add(Disp("in_rxd"))
    internal.add(Disp("in_dv"))
    internal.add(Disp("in_er"))
    internal.add(Disp("in_dv_q"))
    internal.add(Disp("state"))
    internal.add(Disp("hold"))
    internal.add(Disp("hold_valid"))
    internal.add(Disp("frame_er"))

    return blk

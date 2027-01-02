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
    blk.add(Disp(["phy_rxc", "phy_rx_ctl", "phy_rxd"]))
    blk.add(Disp(["phy_txc", "phy_tx_ctl", "phy_txd"]))
    blk.add(Disp("led"))

    if internals:
        internal = blk.add(Group("Internal"))
        internal.add(Disp(["clock", "rst_shift", "sreset"]))
        internal.add(Disp(["key_sync", "rx_sync"]))
        internal.add(Disp(["rx_value", "rx_ready"]))
        internal.add(Disp(["hold", "hold_valid", "tx_busy"]))
        internal.add(Disp(["tx_value", "tx_write", "tx_done"]))
        internal.add(Disp(["beat_cnt", "rx_stretch", "tx_stretch"]))

        # The Ethernet seams only: the endpoint has its own wave file
        eth = blk.add(Group("Ethernet"))
        eth.add(Disp(["eth_clock", "eth_locked", "eth_mmcm_rst", "eth_sreset"]))
        eth.add(Disp(["rx_ctl_rise", "rx_ctl_fall", "rxd_rise", "rxd_fall"]))
        eth.add(Disp(["mrx_tvalid", "mrx_tlast", "mrx_tdata", "mrx_tuser"]))
        eth.add(Disp(["ups_tvalid", "ups_tlast", "ups_tdata", "ups_tkeep", "ups_tuser"]))
        eth.add(Disp(["app_tvalid", "app_tlast", "app_tdata", "app_tkeep", "app_tready"]))
        eth.add(Disp(["app_peer_mac", "app_peer_ip", "app_peer_port"]))
        eth.add(Disp(["ep_tvalid", "ep_tlast", "ep_tdata", "ep_tkeep", "ep_tuser", "ep_tready"]))
        eth.add(Disp(["mtx_tvalid", "mtx_tlast", "mtx_tdata", "mtx_tuser", "mtx_tready"]))
        eth.add(Disp(["gmii_tx_en", "gmii_tx_er", "gmii_txd"]))
        eth.add(Disp(["eth_beat_cnt", "eth_rx_stretch", "eth_tx_stretch"]))

    return blk

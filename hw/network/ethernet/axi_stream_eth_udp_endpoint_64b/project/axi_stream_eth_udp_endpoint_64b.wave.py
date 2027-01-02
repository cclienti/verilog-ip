# -*- python -*-
"""Wavedisp file for module axi_stream_eth_udp_endpoint_64b."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator(internals=False):
    """Generator for module axi_stream_eth_udp_endpoint_64b."""
    blk = Block()
    blk.add(Disp("clock"))
    blk.add(Disp("sreset"))
    blk.add(Disp(["local_mac", "local_ip", "listen_port"]))

    net = blk.add(Group("Network"))
    net.add(Disp(["s_axi_tvalid", "s_axi_tlast", "s_axi_tdata", "s_axi_tkeep", "s_axi_tuser", "s_axi_tready"]))
    net.add(Disp(["m_axi_tvalid", "m_axi_tlast", "m_axi_tdata", "m_axi_tkeep", "m_axi_tready"]))

    app = blk.add(Group("Application"))
    app.add(Disp(["m_app_tvalid", "m_app_tlast", "m_app_tdata", "m_app_tkeep", "m_app_tready"]))
    app.add(Disp(["m_app_peer_mac", "m_app_peer_ip", "m_app_peer_port"]))
    app.add(Disp(["s_app_tvalid", "s_app_tlast", "s_app_tdata", "s_app_tkeep", "s_app_tready"]))
    app.add(Disp(["s_app_dst_mac", "s_app_dst_ip", "s_app_dst_port"]))

    if internals:
        seam = blk.add(Group("Socket seam"))
        seam.add(Disp(["l4r_tvalid", "l4r_tlast", "l4r_tdata", "l4r_tkeep", "l4r_tuser"]))
        seam.add(Disp(["l4r_src_ip", "l4r_dst_ip", "l4r_length", "l4r_src_mac"]))
        seam.add(Disp(["l4t_tvalid", "l4t_tlast", "l4t_tdata", "l4t_tkeep", "l4t_tready"]))

    return blk

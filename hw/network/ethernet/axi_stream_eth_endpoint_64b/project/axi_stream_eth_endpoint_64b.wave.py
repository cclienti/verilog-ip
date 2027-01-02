# -*- python -*-
"""Wavedisp file for module axi_stream_eth_endpoint_64b."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator(internals=False):
    """Generator for module axi_stream_eth_endpoint_64b."""
    blk = Block()
    blk.add(Disp("clock"))
    blk.add(Disp("sreset"))
    blk.add(Disp("local_mac"))
    blk.add(Disp("local_ip"))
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
    blk.add(Disp("learn_valid"))
    blk.add(Disp("learn_mac"))
    blk.add(Disp("learn_ip"))

    # The transport ports, in use when L4_PROTOCOL is set
    l4 = blk.add(Group("Transport"))
    l4.add(Disp(["m_l4_tvalid", "m_l4_tlast", "m_l4_tdata", "m_l4_tkeep", "m_l4_tuser", "m_l4_tready"]))
    l4.add(Disp(["m_l4_src_ip", "m_l4_dst_ip", "m_l4_length", "m_l4_src_mac"]))
    l4.add(Disp(["s_l4_tvalid", "s_l4_tlast", "s_l4_tdata", "s_l4_tkeep", "s_l4_tuser", "s_l4_tready"]))

    if internals:
        seams = blk.add(Group("Seams"))
        seams.add(Disp(["chk_tvalid", "chk_tlast", "chk_tkeep", "chk_tuser"]))
        seams.add(Disp(["pf_tvalid", "pf_tlast", "pf_tdata", "pf_tkeep", "pf_tready", "pf_length"]))
        seams.add(Disp(["ethp_sel", "ethp_src_mac"]))
        seams.add(Disp(["ethd_tvalid", "ethd_tlast", "ethd_tready"]))
        seams.add(Disp(["ipp_sel", "ipp_src_ip", "ipp_dst_ip", "ipp_length"]))
        seams.add(Disp(["arp_tvalid", "arp_tlast", "arp_tready"]))
        seams.add(Disp(["icmp_tvalid", "icmp_tlast", "icmp_tready"]))
        seams.add(Disp(["mux_tvalid", "mux_tlast", "mux_tdata", "mux_tkeep", "mux_tready"]))

    return blk

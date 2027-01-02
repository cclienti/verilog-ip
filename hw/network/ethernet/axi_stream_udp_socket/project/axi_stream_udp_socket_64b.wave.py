# -*- python -*-
"""Wavedisp file for module axi_stream_udp_socket_64b."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator(internals=False):
    """Generator for module axi_stream_udp_socket_64b."""
    blk = Block()
    blk.add(Disp("clock"))
    blk.add(Disp("sreset"))
    blk.add(Disp(["local_mac", "local_ip", "listen_port"]))

    net = blk.add(Group("Network"))
    net.add(Disp(["s_axi_tvalid", "s_axi_tlast", "s_axi_tdata", "s_axi_tkeep", "s_axi_tuser",
                  "s_axi_tready"]))
    net.add(Disp(["s_src_ip", "s_dst_ip", "s_length", "s_src_mac"]))
    net.add(Disp(["m_axi_tvalid", "m_axi_tlast", "m_axi_tdata", "m_axi_tkeep", "m_axi_tuser",
                  "m_axi_tready"]))

    app = blk.add(Group("Application"))
    app.add(Disp(["m_app_tvalid", "m_app_tlast", "m_app_tdata", "m_app_tkeep", "m_app_tready"]))
    app.add(Disp(["m_app_peer_mac", "m_app_peer_ip", "m_app_peer_port"]))
    app.add(Disp(["s_app_tvalid", "s_app_tlast", "s_app_tdata", "s_app_tkeep", "s_app_tready"]))
    app.add(Disp(["s_app_dst_mac", "s_app_dst_ip", "s_app_dst_port"]))

    if internals:
        rx = blk.add(Group("Receive"))
        rx.add(Disp(["rx_beat", "rx_first_drop", "rx_len_ok", "rx_kill", "rx_drop_q", "rx_czero_q"]))
        rx.add(Disp(["rx_acc_q", "rx_f1_q", "rx_v", "rx_l", "rx_x"]))
        tx = blk.add(Group("Transmit"))
        tx.add(Disp(["tx_first_q", "tx_beats_q", "tx_acc_q", "tx_tot_q", "tx_cl6", "tx_csum"]))
        tx.add(Disp(["txc_rempty", "txc_ren", "txf_m_tvalid", "txf_m_tready", "txf_m_length"]))
        tx.add(Disp(["tx_state", "tx_hcnt", "tx_pfirst_q", "tx_csum_q", "ip_csum_q"]))
        tx.add(Disp(["pad_tvalid", "pad_tlast", "pad_tkeep", "pad_tready"]))

    return blk

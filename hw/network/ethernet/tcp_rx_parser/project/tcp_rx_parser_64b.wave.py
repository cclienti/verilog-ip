# -*- python -*-
"""Wavedisp file for module tcp_rx_parser_64b."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator(internals=False):
    """Generator for module tcp_rx_parser_64b."""
    blk = Block()
    blk.add(Disp("clock"))
    blk.add(Disp("sreset"))

    seg = blk.add(Group("Segment"))
    seg.add(Disp(["s_axi_tvalid", "s_axi_tlast", "s_axi_tdata", "s_axi_tkeep", "s_axi_tuser",
                  "s_axi_tready"]))
    seg.add(Disp(["s_src_ip", "s_dst_ip", "s_length", "s_src_mac"]))

    pl = blk.add(Group("Payload"))
    pl.add(Disp(["m_pl_tvalid", "m_pl_tlast", "m_pl_tdata", "m_pl_tkeep", "m_pl_tuser"]))

    hdr = blk.add(Group("Header"))
    hdr.add(Disp(["hdr_valid", "seg_done", "seg_ok"]))
    hdr.add(Disp(["src_port", "dst_port", "seq_num", "ack_num", "flags", "window", "urgent",
                  "mss", "payload_len"]))
    hdr.add(Disp(["m_src_ip", "m_dst_ip", "m_src_mac"]))

    if internals:
        internal = blk.add(Group("Internal"))
        internal.add(Disp(["beat", "hl_i", "bad_i", "tuser_i", "hv_i", "done_i", "fail_i"]))
        internal.add(Disp(["len_ok", "hdr_short", "fwd", "t_tvalid", "t_tlast", "t_tkeep", "t_late"]))
        internal.add(Disp(["acc_q", "f1_q", "ok_q", "ok_prev_q"]))

    return blk

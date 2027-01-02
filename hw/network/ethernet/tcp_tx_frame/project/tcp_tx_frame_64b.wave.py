# -*- python -*-
"""Wavedisp file for module tcp_tx_frame_64b."""

from wavedisp.ast import Hierarchy
from wavedisp.ast import Group
from wavedisp.ast import Block
from wavedisp.ast import Disp
from wavedisp.ast import Divider


def generator(internals=False):
    """Generator for module tcp_tx_frame_64b."""
    blk = Block()
    blk.add(Disp("clock"))
    blk.add(Disp("sreset"))

    request = blk.add(Group("Request"))
    request.add(Disp(["start", "ready", "done", "with_mss", "pl_len"]))
    request.add(Disp(["seq", "ack", "flags", "window", "mss"]))
    request.add(Disp(["src_port", "dst_port", "src_ip", "dst_ip", "ip_id", "src_mac", "dst_mac"]))

    payload = blk.add(Group("Payload"))
    payload.add(Disp(["s_pl_tvalid", "s_pl_tlast", "s_pl_tdata", "s_pl_tkeep", "s_pl_tready"]))

    frame = blk.add(Group("Frame"))
    frame.add(Disp(["m_axi_tvalid", "m_axi_tlast", "m_axi_tdata", "m_axi_tkeep", "m_axi_tready"]))

    if internals:
        staging = blk.add(Group("Staging"))
        staging.add(Disp(["st", "settle_cnt", "take", "pl_accept", "push", "desc_full"]))
        staging.add(Disp(["acc_q", "hsum_q", "tot_q", "tcp_csum_q", "isum_q", "ip_csum_q"]))

        emitter = blk.add(Group("Emitter"))
        emitter.add(Disp(["em", "hcnt", "tail2", "pfirst_q", "desc_empty", "desc_pop"]))
        emitter.add(Disp(["pad_tvalid", "pad_tlast", "pad_tdata", "pad_tkeep", "pad_tready"]))

    return blk

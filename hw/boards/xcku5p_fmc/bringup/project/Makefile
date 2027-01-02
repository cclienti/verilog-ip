# Copyright (C) 2026 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= xcku5p_fmc_bringup
TOP_FILE          ?= ../src/xcku5p_fmc_bringup.sv
TOP_DEPS          ?= ../../../../lib/simple_uart \
			../../../../lib/axi_stream_upsizer \
			../../../../lib/axi_stream_downsizer \
			../../../../network/ethernet/rgmii_mac_rx \
			../../../../network/ethernet/rgmii_mac_tx \
			../../../../network/ethernet/axi_stream_eth_udp_endpoint_64b \
			../../../../network/ethernet/axi_stream_eth_tcp_endpoint_64b \
			../../../../network/ethernet/axi_stream_eth_endpoint_64b \
			../../../../network/ethernet/axi_stream_udp_socket/src/axi_stream_udp_socket_64b.sv \
			../../../../lib/axi_stream_head_pad

TESTBENCH_MODULE  ?= xcku5p_fmc_bringup_tb
TESTBENCH_FILE    ?= ../src/xcku5p_fmc_bringup_tb.sv
TESTBENCH_DEPS    ?= ../../../../network/ethernet/tcp_model

# A board project, not an OOC block: full pin constraints, and
# impl.vivado writes xcku5p_fmc_bringup.bit next to its reports.
# The repo-wide VIVADO_SYNTH_OPTIONS default is out-of-context, for the
# module runs; a bitstream needs real IO buffers, so drop the mode here
VIVADO_BOARDFILE     ?= xcku5p_fmc_bringup.xdc
VIVADO_PROJECT_OOC   ?= 0
VIVADO_BITSTREAM     ?= 1
VIVADO_PART          ?= xcku5p-ffvb676-2-i
VIVADO_JTAG_DEVICE   ?= xcku5p_0
VIVADO_SYNTH_OPTIONS ?= -flatten_hierarchy full

include ../../../../Makefiles/common.mk
include ../../../../Makefiles/wavedisp.mk
include ../../../../Makefiles/iverilog.mk
include ../../../../Makefiles/verilator.mk
include ../../../../Makefiles/vivado.mk
include ../../../../Makefiles/veriparse.mk

# The bench once per transport, UDP then TCP. The iverilog binary does
# not depend on TESTBENCH_PARAMS: left in place, the second run would
# be the first one again, and so would the next plain check.iverilog,
# so it is removed before each run and after the last.
.PHONY: check-all.iverilog check-all.verilator
HELP_ENTRIES += 'check-all.iverilog|check.iverilog for the UDP echo, then for the TCP one'
HELP_ENTRIES += 'check-all.verilator|check.verilator for the UDP echo, then for the TCP one'
check-all.iverilog check-all.verilator: check-all.%:
	rm -f $(TESTBENCH_MODULE)
	$(MAKE) check.$*
	rm -f $(TESTBENCH_MODULE)
	$(MAKE) check.$* TESTBENCH_PARAMS=ETH_TRANSPORT=6
	rm -f $(TESTBENCH_MODULE)

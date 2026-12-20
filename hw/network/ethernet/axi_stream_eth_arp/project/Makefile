# Copyright (C) 2013-2019 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= axi_stream_eth_arp
TOP_FILE          ?= ../src/axi_stream_eth_arp.sv
TOP_DEPS          ?=

TESTBENCH_MODULE  ?= axi_stream_eth_arp_tb
TESTBENCH_FILE    ?= ../src/$(TESTBENCH_MODULE).sv
TESTBENCH_DEPS    ?= ../../axi_stream_eth_parser \
			../../../../lib/axi_stream_packet_demux \
			$(VERILOWER_OUTPUTS)

# The same responder written behaviourally and lowered by verilower, in
# two variants: its byte loops kept as loops (lw_roll) and unrolled, a
# state per byte (lw_unr). The hand-written axi_stream_eth_arp stays the
# design; axi_stream_eth_arp_lw_tb runs both variants in lockstep against
# it.
VERILOWER_OUTPUTS  = ../src/axi_stream_eth_arp_lw_roll.sv ../src/axi_stream_eth_arp_lw_unr.sv

VIVADO_BOARDFILE  ?= axi_stream_eth_arp.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../../Makefiles/common.mk
include ../../../../Makefiles/wavedisp.mk
include ../../../../Makefiles/iverilog.mk
include ../../../../Makefiles/verilator.mk
include ../../../../Makefiles/vivado.mk
include ../../../../Makefiles/veriparse.mk

# check.iverilog and check.verilator also run the lockstep bench, unless
# TESTBENCH_MODULE was given on the command line.
OTHER_TESTBENCHES = axi_stream_eth_arp_lw_tb

ifeq ($(origin TESTBENCH_MODULE),file)
check.iverilog: $(addprefix check.iverilog@,$(OTHER_TESTBENCHES))
check.verilator: $(addprefix check.verilator@,$(OTHER_TESTBENCHES))
endif

check.iverilog@%:
	@$(MAKE) --no-print-directory check.iverilog TESTBENCH_MODULE=$*

check.verilator@%:
	@$(MAKE) --no-print-directory check.verilator TESTBENCH_MODULE=$*

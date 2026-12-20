# Copyright (C) 2013-2019 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= tcp_tx_frame
TOP_FILE          ?= ../src/tcp_tx_frame.sv
TOP_DEPS          ?=

TESTBENCH_MODULE  ?= tcp_tx_frame_tb
TESTBENCH_FILE    ?= ../src/$(TESTBENCH_MODULE).sv
TESTBENCH_DEPS    ?= ../../tcp_model $(VERILOWER_OUTPUTS)

# The same frame builder written behaviourally and lowered by verilower, in three
# variants: its flags decoded from the state (lw_dec) and registered
# (lw_reg), both counting header bytes, and its header unrolled, a state per
# byte (lw_unr). The hand-written tcp_tx_frame stays the design;
# tcp_tx_frame_lw_tb runs the variants in lockstep against it.
VERILOWER_OUTPUTS  = ../src/tcp_tx_frame_lw_dec.sv ../src/tcp_tx_frame_lw_reg.sv \
                     ../src/tcp_tx_frame_lw_unr.sv

VIVADO_BOARDFILE  ?= tcp_tx_frame.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../../Makefiles/common.mk
include ../../../../Makefiles/wavedisp.mk
include ../../../../Makefiles/iverilog.mk
include ../../../../Makefiles/verilator.mk
include ../../../../Makefiles/vivado.mk
include ../../../../Makefiles/veriparse.mk

# check.iverilog and check.verilator also run the lockstep bench, unless
# TESTBENCH_MODULE was given on the command line.
OTHER_TESTBENCHES = tcp_tx_frame_lw_tb

ifeq ($(origin TESTBENCH_MODULE),file)
check.iverilog: $(addprefix check.iverilog@,$(OTHER_TESTBENCHES))
check.verilator: $(addprefix check.verilator@,$(OTHER_TESTBENCHES))
endif

check.iverilog@%:
	@$(MAKE) --no-print-directory check.iverilog TESTBENCH_MODULE=$*

check.verilator@%:
	@$(MAKE) --no-print-directory check.verilator TESTBENCH_MODULE=$*

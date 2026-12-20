# Copyright (C) 2013-2019 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= tcp_connection_fsm
TOP_FILE          ?= ../src/tcp_connection_fsm.sv
TOP_DEPS          ?=

TESTBENCH_MODULE  ?= tcp_connection_fsm_tb
TESTBENCH_FILE    ?= ../src/$(TESTBENCH_MODULE).sv
TESTBENCH_DEPS    ?= $(VERILOWER_OUTPUTS)

# The same machine written behaviourally and lowered by verilower
# (lw). The hand-written tcp_connection_fsm stays the design;
# tcp_connection_fsm_lw_tb runs the variant in lockstep against it.
VERILOWER_OUTPUTS  = ../src/tcp_connection_fsm_lw.sv

VIVADO_BOARDFILE  ?= tcp_connection_fsm.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../../Makefiles/common.mk
include ../../../../Makefiles/wavedisp.mk
include ../../../../Makefiles/iverilog.mk
include ../../../../Makefiles/verilator.mk
include ../../../../Makefiles/vivado.mk
include ../../../../Makefiles/veriparse.mk

# check.iverilog and check.verilator also run the lockstep bench, unless
# TESTBENCH_MODULE was given on the command line.
OTHER_TESTBENCHES = tcp_connection_fsm_lw_tb

ifeq ($(origin TESTBENCH_MODULE),file)
check.iverilog: $(addprefix check.iverilog@,$(OTHER_TESTBENCHES))
check.verilator: $(addprefix check.verilator@,$(OTHER_TESTBENCHES))
endif

check.iverilog@%:
	@$(MAKE) --no-print-directory check.iverilog TESTBENCH_MODULE=$*

check.verilator@%:
	@$(MAKE) --no-print-directory check.verilator TESTBENCH_MODULE=$*

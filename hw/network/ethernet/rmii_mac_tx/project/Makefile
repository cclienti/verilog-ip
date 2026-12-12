# Copyright (C) 2013-2019 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= rmii_mac_tx
TOP_FILE          ?= ../src/rmii_mac_tx.sv
TOP_DEPS          ?=

TESTBENCH_MODULE  ?= rmii_mac_tx_tb
TESTBENCH_FILE    ?= ../src/$(TESTBENCH_MODULE).sv
TESTBENCH_DEPS    ?= ../../rmii_mac_rx/src/rmii_mac_rx.sv $(VERILOWER_OUTPUTS)

# The same transmitter written behaviourally and lowered by verilower, in
# two variants: axi_tready decoded (lw_dec) and registered (lw_reg). The
# hand-written rmii_mac_tx stays the design; rmii_mac_tx_lw_tb runs both
# variants in lockstep against it.
VERILOWER_OUTPUTS  = ../src/rmii_mac_tx_lw_dec.sv ../src/rmii_mac_tx_lw_reg.sv

VIVADO_BOARDFILE  ?= rmii_mac_tx.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../../Makefiles/common.mk
include ../../../../Makefiles/wavedisp.mk
include ../../../../Makefiles/iverilog.mk
include ../../../../Makefiles/verilator.mk
include ../../../../Makefiles/vivado.mk
include ../../../../Makefiles/veriparse.mk

# check.iverilog and check.verilator also run the lockstep bench, unless
# TESTBENCH_MODULE was given on the command line.
OTHER_TESTBENCHES = rmii_mac_tx_lw_tb

ifeq ($(origin TESTBENCH_MODULE),file)
check.iverilog: $(addprefix check.iverilog@,$(OTHER_TESTBENCHES))
check.verilator: $(addprefix check.verilator@,$(OTHER_TESTBENCHES))
endif

check.iverilog@%:
	@$(MAKE) --no-print-directory check.iverilog TESTBENCH_MODULE=$*

check.verilator@%:
	@$(MAKE) --no-print-directory check.verilator TESTBENCH_MODULE=$*

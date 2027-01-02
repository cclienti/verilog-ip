# Copyright (C) 2013-2019 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= tcp_tx_ring_64b
TOP_FILE          ?= ../src/tcp_tx_ring_64b.sv
TOP_DEPS          ?=

TESTBENCH_MODULE  ?= tcp_tx_ring_64b_tb
TESTBENCH_FILE    ?= ../src/$(TESTBENCH_MODULE).sv
TESTBENCH_DEPS    ?=

VIVADO_BOARDFILE  ?= tcp_tx_ring_64b.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../../Makefiles/common.mk
include ../../../../Makefiles/wavedisp.mk
include ../../../../Makefiles/iverilog.mk
include ../../../../Makefiles/verilator.mk
include ../../../../Makefiles/vivado.mk

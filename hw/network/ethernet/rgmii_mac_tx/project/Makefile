# Copyright (C) 2013-2027 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= rgmii_mac_tx
TOP_FILE          ?= ../src/rgmii_mac_tx.sv
TOP_DEPS          ?=

TESTBENCH_MODULE  ?= rgmii_mac_tx_tb
TESTBENCH_FILE    ?= ../src/rgmii_mac_tx_tb.sv
TESTBENCH_DEPS    ?= ../../rgmii_mac_rx/src/rgmii_mac_rx.sv

VIVADO_BOARDFILE  ?= rgmii_mac_tx.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../../Makefiles/common.mk
include ../../../../Makefiles/wavedisp.mk
include ../../../../Makefiles/iverilog.mk
include ../../../../Makefiles/verilator.mk
include ../../../../Makefiles/vivado.mk

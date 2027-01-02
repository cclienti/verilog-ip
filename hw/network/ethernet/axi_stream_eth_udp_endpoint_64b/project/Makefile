# Copyright (C) 2013-2019 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= axi_stream_eth_udp_endpoint_64b
TOP_FILE          ?= ../src/axi_stream_eth_udp_endpoint_64b.sv
TOP_DEPS          ?= ../../axi_stream_eth_endpoint_64b \
			../../axi_stream_udp_socket/src/axi_stream_udp_socket_64b.sv \
			../../axi_stream_eth_fcs_gen/src/axi_stream_eth_fcs_gen_64b.sv \
			../../axi_stream_eth_fcs_check/src/axi_stream_eth_fcs_check_64b.sv \
			../../axi_stream_eth_parser/src/axi_stream_eth_parser_64b.sv \
			../../axi_stream_eth_arp/src/axi_stream_eth_arp_64b.sv \
			../../axi_stream_ipv4_parser/src/axi_stream_ipv4_parser_64b.sv \
			../../axi_stream_icmp_echo/src/axi_stream_icmp_echo_64b.sv \
			../../../../lib/crc32_lanes \
			../../../../lib/axi_stream_packet_fifo \
			../../../../lib/axi_stream_packet_demux \
			../../../../lib/axi_stream_packet_mux \
			../../../../lib/axi_stream_head_pad

TESTBENCH_MODULE  ?= axi_stream_eth_udp_endpoint_64b_tb
TESTBENCH_FILE    ?= ../src/axi_stream_eth_udp_endpoint_64b_tb.sv
TESTBENCH_DEPS    ?= ../../udp_model

VIVADO_BOARDFILE  ?= axi_stream_eth_udp_endpoint_64b.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../../Makefiles/common.mk
include ../../../../Makefiles/wavedisp.mk
include ../../../../Makefiles/iverilog.mk
include ../../../../Makefiles/verilator.mk
include ../../../../Makefiles/vivado.mk

# axi_stream_eth_endpoint_64b out-of-context timing constraints for fmax
# analysis. Single clock domain, 5.000 ns target, the period the other
# stream blocks are measured against.
#
# Zero-value input/output delays charge the full internal path against
# the period, as if driven by zero-delay upstream/downstream registers.

create_clock -name clock -period 5.000 [get_ports clock]

set_input_delay  -clock clock 0.000 [get_ports {sreset s_axi_tvalid s_axi_tlast s_axi_tuser m_axi_tready}]
set_input_delay  -clock clock 0.000 [get_ports {local_mac[*] local_ip[*] s_axi_tdata[*] s_axi_tkeep[*]}]
set_output_delay -clock clock 0.000 [get_ports {s_axi_tready m_axi_tvalid m_axi_tlast m_axi_tuser}]
set_output_delay -clock clock 0.000 [get_ports {m_axi_tdata[*] m_axi_tkeep[*] learn_valid learn_mac[*] learn_ip[*]}]

set_false_path -hold -from [get_ports -filter {DIRECTION == IN && NAME != clock}]

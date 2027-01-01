# rgmii_mac_tx out-of-context timing constraints for fmax analysis.
# Single clock domain, 5.000 ns target; the design clock is 8 ns.
#
# Zero-value input/output delays charge the full internal path against
# the period, as if driven by zero-delay upstream/downstream registers.
# Achievable fmax = 1 / (period - WNS).

create_clock -name clock -period 5.000 [get_ports clock]

set_input_delay  -clock clock 0.000 [get_ports {srst axi_tvalid axi_tlast axi_tdata[*] axi_tuser}]
set_output_delay -clock clock 0.000 [get_ports {axi_tready txd[*] tx_en tx_er}]

# OOC hold artifact: input ports have no clock tree, so zero-value input
# delays produce spurious hold violations on every port-launched path.
# Hold is re-timed for real when the block is integrated in context.
# The clock port itself is excluded: as the create_clock source it
# would expand the waiver to every register-launched path.
set_false_path -hold -from [get_ports -filter {DIRECTION == IN && NAME != clock}]

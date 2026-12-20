# uart_reg_if out-of-context timing constraints for fmax analysis.
# Single clock domain, 5.000 ns target.
#
# Zero-value input/output delays charge the full internal path against
# the period, as if driven by zero-delay upstream/downstream registers.
# Achievable fmax = 1 / (period - WNS).

create_clock -name clock -period 5.000 [get_ports clock]

set_input_delay  -clock clock 0.000 [get_ports {srst uart_rx_value_ready uart_tx_value_done}]
set_input_delay  -clock clock 0.000 [get_ports {uart_rx_value[*] value_in[*]}]
set_output_delay -clock clock 0.000 [get_ports {uart_tx_value_write}]
set_output_delay -clock clock 0.000 [get_ports {uart_tx_value[*] value_out[*]}]

# OOC hold artifact: input ports have no clock tree, so zero-value input
# delays produce spurious hold violations on every port-launched path.
# Hold is re-timed for real when the block is integrated in context.
# The clock port is excluded: a clock-source startpoint expands the
# waiver to every register-launched path, silencing real hold analysis.
set_false_path -hold -from [get_ports -filter {DIRECTION == IN && NAME != clock}]

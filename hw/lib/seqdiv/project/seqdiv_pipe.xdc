# seqdiv_pipe, seqdiv_pipe_srt and seqdiv_pipe_par out-of-context timing
# constraints for fmax analysis: the three have the same ports.
# Single clock domain, 5.000 ns target.
#
# Zero-value input/output delays charge the full internal path against
# the period, as if driven by zero-delay upstream/downstream registers.
# Achievable fmax = 1 / (period - WNS).

create_clock -name clock -period 5.000 [get_ports clock]

set_input_delay  -clock clock 0.000 [get_ports {sreset in_valid}]
set_input_delay  -clock clock 0.000 [get_ports {dividend[*] divisor[*]}]
set_output_delay -clock clock 0.000 [get_ports {out_valid}]
set_output_delay -clock clock 0.000 [get_ports {quotient[*] remainder[*]}]

# OOC hold artifact: input ports have no clock tree, so zero-value input
# delays produce spurious hold violations on every port-launched path.
# Hold is re-timed for real when the block is integrated in context.
# The clock port is excluded: a clock-source startpoint expands the
# waiver to every register-launched path, silencing real hold analysis.
set_false_path -hold -from [get_ports -filter {DIRECTION == IN && NAME != clock}]

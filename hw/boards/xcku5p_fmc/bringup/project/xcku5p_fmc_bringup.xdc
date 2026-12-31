# XCKU5P-FMC pin and timing constraints for the bring-up design.
#
# Everything here is on the board: the oscillator, the LEDs, the keys
# and the UART of the USB debug port. Pins and I/O standards are the
# vendor's, from docs/Pinout.md and the example constraints; see
# ../../xcku5p_fmc.xdc for the whole map.

# The board's 200 MHz differential oscillator, the only clock entering
# the design. It sits in bank 65, a 1.2 V bank shared with the DDR4
# address pins, hence the SSTL12 input.
create_clock -name sys_clk -period 5.000 [get_ports sys_clk_p]
set_property PACKAGE_PIN T24 [get_ports sys_clk_p]
set_property PACKAGE_PIN U24 [get_ports sys_clk_n]
set_property IOSTANDARD DIFF_SSTL12 [get_ports {sys_clk_p sys_clk_n}]

# KEY1..KEY4, bank 86
set_property PACKAGE_PIN K9  [get_ports {key_n[0]}]
set_property PACKAGE_PIN K10 [get_ports {key_n[1]}]
set_property PACKAGE_PIN J10 [get_ports {key_n[2]}]
set_property PACKAGE_PIN J11 [get_ports {key_n[3]}]

# LED1..LED4, bank 86
set_property PACKAGE_PIN H9  [get_ports {led[0]}]
set_property PACKAGE_PIN J9  [get_ports {led[1]}]
set_property PACKAGE_PIN G11 [get_ports {led[2]}]
set_property PACKAGE_PIN H11 [get_ports {led[3]}]

# UART to the FT2232HQ, bank 84. Named from the FPGA's side: uart_rx
# is the FPGA's input
set_property PACKAGE_PIN AD13 [get_ports uart_rx]
set_property PACKAGE_PIN AC14 [get_ports uart_tx]

set_property IOSTANDARD LVCMOS33 [get_ports {key_n[*] led[*] uart_rx uart_tx}]

# Asynchronous by design: the keys and the receive line go through
# synchronizers, the transmit line is sampled by a UART at a bit time
# of 8.68 us, and the LEDs are for eyes only
set_false_path -from [get_ports {key_n[*] uart_rx}]
set_false_path -to   [get_ports {led[*] uart_tx}]

# The vendor's bitstream settings: a compressed bitstream. Their
# CONFIGRATE line only matters when the FPGA loads itself from the
# flash, which this flow does not program, so it is left out
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]

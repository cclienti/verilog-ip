# XCKU5P-FMC pin and timing constraints for the bring-up design.
#
# Everything here is on the board: the oscillator, the LEDs, the keys,
# the UART of the USB debug port and the Ethernet PHY. Pins and I/O
# standards are the vendor's, from docs/Pinout.md and the example
# constraints; see ../../xcku5p_fmc.xdc for the whole map. The vendor
# has no Ethernet example: the RGMII section is from the schematic.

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

# ----------------------------------------------------------------------------
# Ethernet: RTL8211F on RGMII, bank 66
# ----------------------------------------------------------------------------
# The PHY's I/O supply is VCC_ADJ1, the FMC's VADJ: 1.8 V unless the
# board's RA resistor was changed. MDC and MDIO (L19, M19) are not in
# the design: the PHY runs on its straps.
set_property PACKAGE_PIN K22 [get_ports phy_rxc]
set_property PACKAGE_PIN K23 [get_ports phy_rx_ctl]
set_property PACKAGE_PIN L24 [get_ports {phy_rxd[0]}]
set_property PACKAGE_PIN L25 [get_ports {phy_rxd[1]}]
set_property PACKAGE_PIN K25 [get_ports {phy_rxd[2]}]
set_property PACKAGE_PIN K26 [get_ports {phy_rxd[3]}]
set_property PACKAGE_PIN M25 [get_ports phy_txc]
set_property PACKAGE_PIN M26 [get_ports phy_tx_ctl]
set_property PACKAGE_PIN L23 [get_ports {phy_txd[0]}]
set_property PACKAGE_PIN L22 [get_ports {phy_txd[1]}]
set_property PACKAGE_PIN L20 [get_ports {phy_txd[2]}]
set_property PACKAGE_PIN K20 [get_ports {phy_txd[3]}]

set_property IOSTANDARD LVCMOS18 [get_ports {phy_rxc phy_rx_ctl phy_rxd[*]}]
set_property IOSTANDARD LVCMOS18 [get_ports {phy_txc phy_tx_ctl phy_txd[*]}]
set_property SLEW FAST [get_ports {phy_txc phy_tx_ctl phy_txd[*]}]

# The receive clock, 125 MHz on a gigabit link, the only speed the MACs
# handle. The Ethernet clock is derived from it by the MMCM, 1 ns late,
# and Vivado names it after its net, eth_clock_mmcm. The MMCM's reset
# and lock cross to and from sys_clk through synchronizers.
create_clock -name rgmii_rxc -period 8.000 [get_ports phy_rxc]

# Receive. The PHY's RXDLY strap is pulled up (R84): it sends RXC 2 ns
# after the data, so each edge sits in the middle of a nibble, with at
# least 1.2 ns of setup and of hold at its pins (TsetupT and TholdT,
# RTL8211F-CG datasheet rev. 1.4, table 60). Seen from the edge that
# launches a nibble, 4 ns before the one that captures it, the data
# moves between 1.2 and 2.8 ns.
set rgmii_rx_pins [get_ports {phy_rx_ctl phy_rxd[*]}]
set_input_delay -clock rgmii_rxc -max 2.800 $rgmii_rx_pins
set_input_delay -clock rgmii_rxc -min 1.200 $rgmii_rx_pins
set_input_delay -clock rgmii_rxc -max 2.800 -clock_fall -add_delay $rgmii_rx_pins
set_input_delay -clock rgmii_rxc -min 1.200 -clock_fall -add_delay $rgmii_rx_pins

# The Ethernet clock is 1 ns late on RXC, and that needs no exception:
# Vivado keeps the generated clock's edges at 0 and 4 ns and counts the
# MMCM phase as clock path delay, so a nibble is still checked against
# the opposite edge for setup and against its own for hold. A setup
# multicycle on the same-edge paths was tried on the belief that the
# edges had moved, and put the hold check a period late, at -7.4 ns.

# Transmit. The PHY's TXDLY strap is pulled up (R86): it delays TXC
# itself and wants it on the edges of the data, within 0.5 ns either
# way (TskewT, same table). TXC leaves through an output
# register like the data; against the edge that launches a nibble the
# pins may move from 0.5 ns before to 0.5 ns after, which the two
# checks below express: setup against the opposite edge 4 ns later,
# hold against the same edge.
create_generated_clock -name rgmii_txc -source [get_pins phy_txc_oddr/C] \
    -divide_by 1 [get_ports phy_txc]

set rgmii_tx_pins [get_ports {phy_tx_ctl phy_txd[*]}]
set_output_delay -clock rgmii_txc -max 3.500 $rgmii_tx_pins
set_output_delay -clock rgmii_txc -min 0.500 $rgmii_tx_pins
set_output_delay -clock rgmii_txc -max 3.500 -clock_fall -add_delay $rgmii_tx_pins
set_output_delay -clock rgmii_txc -min 0.500 -clock_fall -add_delay $rgmii_tx_pins

# Two unrelated clocks. What crosses is the reset, through a
# synchronizer, and levels that meet at the LED pins.
set_clock_groups -asynchronous \
    -group [get_clocks -include_generated_clocks sys_clk] \
    -group [get_clocks -include_generated_clocks rgmii_rxc]

# The vendor's bitstream settings: a compressed bitstream. Their
# CONFIGRATE line only matters when the FPGA loads itself from the
# flash, which this flow does not program, so it is left out
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]

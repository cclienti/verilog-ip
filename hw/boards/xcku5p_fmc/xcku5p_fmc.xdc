# OpenSourceSDRLab XCKU5P-FMC (xcku5p-ffvb676-2-i, board revision V1.2):
# the whole pin map, as a reference to copy from. Every line is
# commented out, so the file constrains nothing by itself; a board
# project keeps its own .xdc with the pins it uses.
#
# Taken from the vendor's docs/Pinout.md, one line per row, the vendor
# net name as the port and the package pin function as the trailing
# comment. Not checked against the schematic, except the 40-pin
# header section.
#
# I/O standards, from the vendor example constraints -- the banks'
# VCCO was not measured:
#   banks 84, 86, 87   LVCMOS33
#   banks 64, 65       1.2 V: DDR4, LVCMOS12 for PCIE_RESET_FPGA, and
#                      DIFF_SSTL12 for the 200 MHz SYS_CLK
#   banks 66, 67       LVCMOS18 on the camera pins; the FMC LA pins
#                      follow VADJ, 1.8 V by default
#
# The QSPI flash (MX25U51245G) is on the dedicated configuration pins
# and has no line here. The vendor warns that Vivado 2023.2 and later
# can leave it write-protected: load bitstreams over JTAG, and do not
# program the flash from a recent Vivado.

# ----------------------------------------------------------------------------
# DDR4 ADDR - Bank 65
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN Y22  [get_ports {DDR4_A0}];       # IO_L7P_T1L_N0_QBC_AD13P_A18_65
#set_property PACKAGE_PIN Y25  [get_ports {DDR4_A1}];       # IO_L8P_T1L_N2_AD5P_A16_65
#set_property PACKAGE_PIN W23  [get_ports {DDR4_A2}];       # IO_L11N_T1U_N9_GC_A11_D27_65
#set_property PACKAGE_PIN V26  [get_ports {DDR4_A3}];       # IO_L16N_T2U_N7_QBC_AD3N_A01_D17_65
#set_property PACKAGE_PIN R26  [get_ports {DDR4_A4}];       # IO_L18N_T2U_N11_AD2N_D13_65
#set_property PACKAGE_PIN U26  [get_ports {DDR4_A5}];       # IO_L16P_T2U_N6_QBC_AD3P_A00_D16_65
#set_property PACKAGE_PIN R21  [get_ports {DDR4_A6}];       # IO_L21N_T3L_N5_AD8N_D07_65
#set_property PACKAGE_PIN W25  [get_ports {DDR4_A7}];       # IO_L10P_T1U_N6_QBC_AD4P_A12_D28_65
#set_property PACKAGE_PIN R20  [get_ports {DDR4_A8}];       # IO_L21P_T3L_N4_AD8P_D06_65
#set_property PACKAGE_PIN Y26  [get_ports {DDR4_A9}];       # IO_L8N_T1L_N3_AD5N_A17_65
#set_property PACKAGE_PIN R25  [get_ports {DDR4_A10}];      # IO_L18P_T2U_N10_AD2P_D12_65
#set_property PACKAGE_PIN V23  [get_ports {DDR4_A11}];      # IO_L11P_T1U_N8_GC_A10_D26_65
#set_property PACKAGE_PIN AA24 [get_ports {DDR4_A12}];      # IO_L9P_T1L_N4_AD12P_A14_D30_65
#set_property PACKAGE_PIN W26  [get_ports {DDR4_A13}];      # IO_L10N_T1U_N7_QBC_AD4N_A13_D29_65
#set_property PACKAGE_PIN P24  [get_ports {DDR4_ACT_B}];    # IO_L15N_T2L_N5_AD11N_A03_D19_65
#set_property PACKAGE_PIN U25  [get_ports {DDR4_ALERT_B}];  # IO_L14N_T2L_N3_GC_A05_D21_65
#set_property PACKAGE_PIN P21  [get_ports {DDR4_BA0}];      # IO_L20N_T3L_N3_AD1N_D09_65
#set_property PACKAGE_PIN P26  [get_ports {DDR4_BA1}];      # IO_L17N_T2U_N9_AD10N_D15_65
#set_property PACKAGE_PIN R22  [get_ports {DDR4_BG0}];      # IO_L19P_T3L_N0_DBC_AD9P_D10_65
#set_property PACKAGE_PIN AA25 [get_ports {DDR4_CAS_B}];    # IO_L9N_T1L_N5_AD12N_A15_D31_65
#set_property PACKAGE_PIN P20  [get_ports {DDR4_CKE}];      # IO_L20P_T3L_N2_AD1P_D08_65
#set_property PACKAGE_PIN W24  [get_ports {DDR4_CLK_N}];    # IO_L12N_T1U_N11_GC_A09_D25_65
#set_property PACKAGE_PIN V24  [get_ports {DDR4_CLK_P}];    # IO_L12P_T1U_N10_GC_A08_D24_65
#set_property PACKAGE_PIN P25  [get_ports {DDR4_CS_B}];     # IO_L17P_T2U_N8_AD10P_D14_65
#set_property PACKAGE_PIN R23  [get_ports {DDR4_ODT}];      # IO_L19N_T3L_N1_DBC_AD9N_D11_65
#set_property PACKAGE_PIN Y23  [get_ports {DDR4_PARITY}];   # IO_L7N_T1L_N1_QBC_AD13N_A19_65
#set_property PACKAGE_PIN T25  [get_ports {DDR4_RAS_B}];    # IO_L14P_T2L_N2_GC_A04_D20_65
#set_property PACKAGE_PIN P19  [get_ports {DDR4_RST}];      # IO_L23N_T3U_N9_PERSTN1_I2C_SDA_65
#set_property PACKAGE_PIN P23  [get_ports {DDR4_WE_B}];     # IO_L22N_T3U_N7_DBC_AD0N_D05_65

# ----------------------------------------------------------------------------
# DDR4 DATA - Bank 64
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN AE25 [get_ports {DDR4_DM0}];     # IO_L1P_T0L_N0_DBC_64
#set_property PACKAGE_PIN AE22 [get_ports {DDR4_DM1}];     # IO_L7P_T1L_N0_QBC_AD13P_64
#set_property PACKAGE_PIN AD20 [get_ports {DDR4_DM2}];     # IO_L13P_T2L_N0_GC_QBC_64
#set_property PACKAGE_PIN Y20  [get_ports {DDR4_DM3}];     # IO_L19P_T3L_N0_DBC_AD9P_64
#set_property PACKAGE_PIN AF24 [get_ports {DDR4_DQ0}];     # IO_L3P_T0L_N4_AD15P_64
#set_property PACKAGE_PIN AF25 [get_ports {DDR4_DQ1}];     # IO_L3N_T0L_N5_AD15N_64
#set_property PACKAGE_PIN AD24 [get_ports {DDR4_DQ2}];     # IO_L5P_T0U_N8_AD14P_64
#set_property PACKAGE_PIN AB26 [get_ports {DDR4_DQ3}];     # IO_L2N_T0L_N3_64
#set_property PACKAGE_PIN AC24 [get_ports {DDR4_DQ4}];     # IO_L6N_T0U_N11_AD6N_64
#set_property PACKAGE_PIN AB25 [get_ports {DDR4_DQ5}];     # IO_L2P_T0L_N2_64
#set_property PACKAGE_PIN AD25 [get_ports {DDR4_DQ6}];     # IO_L5N_T0U_N9_AD14N_64
#set_property PACKAGE_PIN AB24 [get_ports {DDR4_DQ7}];     # IO_L6P_T0U_N10_AD6P_64
#set_property PACKAGE_PIN AC21 [get_ports {DDR4_DQ8}];     # IO_L12N_T1U_N11_GC_64
#set_property PACKAGE_PIN AD23 [get_ports {DDR4_DQ9}];     # IO_L8P_T1L_N2_AD5P_64
#set_property PACKAGE_PIN AD21 [get_ports {DDR4_DQ10}];    # IO_L11P_T1U_N8_GC_64
#set_property PACKAGE_PIN AC22 [get_ports {DDR4_DQ11}];    # IO_L9P_T1L_N4_AD12P_64
#set_property PACKAGE_PIN AB21 [get_ports {DDR4_DQ12}];    # IO_L12P_T1U_N10_GC_64
#set_property PACKAGE_PIN AE23 [get_ports {DDR4_DQ13}];    # IO_L8N_T1L_N3_AD5N_64
#set_property PACKAGE_PIN AE21 [get_ports {DDR4_DQ14}];    # IO_L11N_T1U_N9_GC_64
#set_property PACKAGE_PIN AC23 [get_ports {DDR4_DQ15}];    # IO_L9N_T1L_N5_AD12N_64
#set_property PACKAGE_PIN AE16 [get_ports {DDR4_DQ16}];    # IO_L18N_T2U_N11_AD2N_64
#set_property PACKAGE_PIN AD19 [get_ports {DDR4_DQ17}];    # IO_L14N_T2L_N3_GC_64
#set_property PACKAGE_PIN AD16 [get_ports {DDR4_DQ18}];    # IO_L18P_T2U_N10_AD2P_64
#set_property PACKAGE_PIN AF17 [get_ports {DDR4_DQ19}];    # IO_L17N_T2U_N9_AD10N_64
#set_property PACKAGE_PIN AC19 [get_ports {DDR4_DQ20}];    # IO_L14P_T2L_N2_GC_64
#set_property PACKAGE_PIN AF19 [get_ports {DDR4_DQ21}];    # IO_L15N_T2L_N5_AD11N_64
#set_property PACKAGE_PIN AF18 [get_ports {DDR4_DQ22}];    # IO_L15P_T2L_N4_AD11P_64
#set_property PACKAGE_PIN AE17 [get_ports {DDR4_DQ23}];    # IO_L17P_T2U_N8_AD10P_64
#set_property PACKAGE_PIN AA20 [get_ports {DDR4_DQ24}];    # IO_L21P_T3L_N4_AD8P_64
#set_property PACKAGE_PIN AA18 [get_ports {DDR4_DQ25}];    # IO_L24N_T3U_N11_64
#set_property PACKAGE_PIN AA19 [get_ports {DDR4_DQ26}];    # IO_L20P_T3L_N2_AD1P_64
#set_property PACKAGE_PIN Y18  [get_ports {DDR4_DQ27}];    # IO_L24P_T3U_N10_64
#set_property PACKAGE_PIN AB20 [get_ports {DDR4_DQ28}];    # IO_L21N_T3L_N5_AD8N_64
#set_property PACKAGE_PIN Y17  [get_ports {DDR4_DQ29}];    # IO_L23P_T3U_N8_64
#set_property PACKAGE_PIN AB19 [get_ports {DDR4_DQ30}];    # IO_L20N_T3L_N3_AD1N_64
#set_property PACKAGE_PIN AA17 [get_ports {DDR4_DQ31}];    # IO_L23N_T3U_N9_64
#set_property PACKAGE_PIN AD26 [get_ports {DDR4_DQS0_N}];  # IO_L4N_T0U_N7_DBC_AD7N_64
#set_property PACKAGE_PIN AC26 [get_ports {DDR4_DQS0_P}];  # IO_L4P_T0U_N6_DBC_AD7P_64
#set_property PACKAGE_PIN AB22 [get_ports {DDR4_DQS1_N}];  # IO_L10N_T1U_N7_QBC_AD4N_64
#set_property PACKAGE_PIN AA22 [get_ports {DDR4_DQS1_P}];  # IO_L10P_T1U_N6_QBC_AD4P_64
#set_property PACKAGE_PIN AD18 [get_ports {DDR4_DQS2_N}];  # IO_L16N_T2U_N7_QBC_AD3N_64
#set_property PACKAGE_PIN AC18 [get_ports {DDR4_DQS2_P}];  # IO_L16P_T2U_N6_QBC_AD3P_64
#set_property PACKAGE_PIN AC17 [get_ports {DDR4_DQS3_N}];  # IO_L22N_T3U_N7_DBC_AD0N_64
#set_property PACKAGE_PIN AB17 [get_ports {DDR4_DQS3_P}];  # IO_L22P_T3U_N6_DBC_AD0P_64

# ----------------------------------------------------------------------------
# MIPI - Banks 65, 66
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN V19 [get_ports {MIPI_CLK_N}];   # IO_L1N_T0L_N1_DBC_RS1_65
#set_property PACKAGE_PIN U19 [get_ports {MIPI_CLK_P}];   # IO_L1P_T0L_N0_DBC_RS0_65
#set_property PACKAGE_PIN T23 [get_ports {MIPI_LAN0_N}];  # IO_L5N_T0U_N9_AD14N_A23_65
#set_property PACKAGE_PIN T22 [get_ports {MIPI_LAN0_P}];  # IO_L5P_T0U_N8_AD14P_A22_65
#set_property PACKAGE_PIN U22 [get_ports {MIPI_LAN1_N}];  # IO_L2N_T0L_N3_FWE_FCS2_B_65
#set_property PACKAGE_PIN U21 [get_ports {MIPI_LAN1_P}];  # IO_L2P_T0L_N2_FOE_B_65
#set_property PACKAGE_PIN U20 [get_ports {MIPI_LAN2_N}];  # IO_L3N_T0L_N5_AD15N_A27_65
#set_property PACKAGE_PIN T20 [get_ports {MIPI_LAN2_P}];  # IO_L3P_T0L_N4_AD15P_A26_65
#set_property PACKAGE_PIN V22 [get_ports {MIPI_LAN3_N}];  # IO_L4N_T0U_N7_DBC_AD7N_A25_65
#set_property PACKAGE_PIN V21 [get_ports {MIPI_LAN3_P}];  # IO_L4P_T0U_N6_DBC_AD7P_A24_65
#set_property PACKAGE_PIN K21 [get_ports {CAM_CLK}];      # IO_L5P_T0U_N8_AD14P_66
#set_property PACKAGE_PIN M21 [get_ports {CAM_PWDN}];     # IO_L2N_T0L_N3_66
#set_property PACKAGE_PIN J21 [get_ports {CAM_RST}];      # IO_L5N_T0U_N9_AD14N_66
#set_property PACKAGE_PIN J25 [get_ports {CAM_SCL}];      # IO_L15P_T2L_N4_AD11P_66
#set_property PACKAGE_PIN J26 [get_ports {CAM_SDA}];      # IO_L15N_T2L_N5_AD11N_66

# ----------------------------------------------------------------------------
# PCIE - Banks 65, 224
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN AB1 [get_ports {PCIE_RX0_N}];       # MGTYRXN3_224
#set_property PACKAGE_PIN AB2 [get_ports {PCIE_RX0_P}];       # MGTYRXP3_224
#set_property PACKAGE_PIN AD1 [get_ports {PCIE_RX1_N}];       # MGTYRXN2_224
#set_property PACKAGE_PIN AD2 [get_ports {PCIE_RX1_P}];       # MGTYRXP2_224
#set_property PACKAGE_PIN AE3 [get_ports {PCIE_RX2_N}];       # MGTYRXN1_224
#set_property PACKAGE_PIN AE4 [get_ports {PCIE_RX2_P}];       # MGTYRXP1_224
#set_property PACKAGE_PIN AF1 [get_ports {PCIE_RX3_N}];       # MGTYRXN0_224
#set_property PACKAGE_PIN AF2 [get_ports {PCIE_RX3_P}];       # MGTYRXP0_224
#set_property PACKAGE_PIN AC4 [get_ports {PCIE_TX0_N}];       # MGTYTXN3_224
#set_property PACKAGE_PIN AC5 [get_ports {PCIE_TX0_P}];       # MGTYTXP3_224
#set_property PACKAGE_PIN AD6 [get_ports {PCIE_TX1_N}];       # MGTYTXN2_224
#set_property PACKAGE_PIN AD7 [get_ports {PCIE_TX1_P}];       # MGTYTXP2_224
#set_property PACKAGE_PIN AE8 [get_ports {PCIE_TX2_N}];       # MGTYTXN1_224
#set_property PACKAGE_PIN AE9 [get_ports {PCIE_TX2_P}];       # MGTYTXP1_224
#set_property PACKAGE_PIN AF6 [get_ports {PCIE_TX3_N}];       # MGTYTXN0_224
#set_property PACKAGE_PIN AF7 [get_ports {PCIE_TX3_P}];       # MGTYTXP0_224
#set_property PACKAGE_PIN AB6 [get_ports {PCIE_CLK_N}];       # MGTREFCLK0N_224
#set_property PACKAGE_PIN AB7 [get_ports {PCIE_CLK_P}];       # MGTREFCLK0P_224
#set_property PACKAGE_PIN T19 [get_ports {PCIE_RESET_FPGA}];  # IO_T3U_N12_PERSTN0_65

# ----------------------------------------------------------------------------
# QSFP28 - Banks 84, 225
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN Y1   [get_ports {QSFP1_RX_N}];      # MGTYRXN0_225
#set_property PACKAGE_PIN Y2   [get_ports {QSFP1_RX_P}];      # MGTYRXP0_225
#set_property PACKAGE_PIN AA4  [get_ports {QSFP1_TX_N}];      # MGTYTXN0_225
#set_property PACKAGE_PIN AA5  [get_ports {QSFP1_TX_P}];      # MGTYTXP0_225
#set_property PACKAGE_PIN V1   [get_ports {QSFP2_RX_N}];      # MGTYRXN1_225
#set_property PACKAGE_PIN V2   [get_ports {QSFP2_RX_P}];      # MGTYRXP1_225
#set_property PACKAGE_PIN W4   [get_ports {QSFP2_TX_N}];      # MGTYTXN1_225
#set_property PACKAGE_PIN W5   [get_ports {QSFP2_TX_P}];      # MGTYTXP1_225
#set_property PACKAGE_PIN T1   [get_ports {QSFP3_RX_N}];      # MGTYRXN2_225
#set_property PACKAGE_PIN T2   [get_ports {QSFP3_RX_P}];      # MGTYRXP2_225
#set_property PACKAGE_PIN U4   [get_ports {QSFP3_TX_N}];      # MGTYTXN2_225
#set_property PACKAGE_PIN U5   [get_ports {QSFP3_TX_P}];      # MGTYTXP2_225
#set_property PACKAGE_PIN P1   [get_ports {QSFP4_RX_N}];      # MGTYRXN3_225
#set_property PACKAGE_PIN P2   [get_ports {QSFP4_RX_P}];      # MGTYRXP3_225
#set_property PACKAGE_PIN R4   [get_ports {QSFP4_TX_N}];      # MGTYTXN3_225
#set_property PACKAGE_PIN R5   [get_ports {QSFP4_TX_P}];      # MGTYTXP3_225
#set_property PACKAGE_PIN V6   [get_ports {GT_CLK156P25_N}];  # MGTREFCLK0N_225
#set_property PACKAGE_PIN V7   [get_ports {GT_CLK156P25_P}];  # MGTREFCLK0P_225
#set_property PACKAGE_PIN Y13  [get_ports {QSFP_INTL}];       # IO_L11P_AD1P_84
#set_property PACKAGE_PIN W14  [get_ports {QSFP_LPMODE}];     # IO_L10P_AD2P_84
#set_property PACKAGE_PIN AA13 [get_ports {QSFP_MODPRSL}];    # IO_L11N_AD1N_84
#set_property PACKAGE_PIN W13  [get_ports {QSFP_MODSELL}];    # IO_L12N_AD0N_84
#set_property PACKAGE_PIN W12  [get_ports {QSFP_RESETL}];     # IO_L12P_AD0P_84
#set_property PACKAGE_PIN AE15 [get_ports {QSFP_SCL}];        # IO_L3N_AD9N_84
#set_property PACKAGE_PIN AE13 [get_ports {QSFP_SDA}];        # IO_L2P_AD10P_84

# ----------------------------------------------------------------------------
# 40 PIN - Banks 86, 87
# ----------------------------------------------------------------------------
# J1, the 2x20 header at 2.54 mm pitch: 17 pairs, LVCMOS33 only. The
# header pin of each net is read from the schematic (page 17), as are
# the supply pins:
#   J1-1   GND       J1-2   +5V
#   J1-37  GND       J1-38  GND
#   J1-39  +3.3V     J1-40  +3.3V
# Odd pins 3 to 35 carry the _N nets, even pins 4 to 36 the _P nets.
# Pin 1 is at the end nearest the power switch and the 12 V jack, in
# the row on the FPGA side; the even pins are the row on the board-edge
# side. From the vendor's placement drawing, confirmed against the
# silkscreen on the back of the board.
#set_property PACKAGE_PIN D10 [get_ports {IO1_N}]; # J1-3   IO_L8N_HDGC_AD4N_86
#set_property PACKAGE_PIN D11 [get_ports {IO1_P}]; # J1-4   IO_L8P_HDGC_AD4P_86
#set_property PACKAGE_PIN E10 [get_ports {IO2_N}]; # J1-5   IO_L7N_HDGC_AD5N_86
#set_property PACKAGE_PIN E11 [get_ports {IO2_P}]; # J1-6   IO_L7P_HDGC_AD5P_86
#set_property PACKAGE_PIN B11 [get_ports {IO3_N}]; # J1-7   IO_L12N_AD0N_86
#set_property PACKAGE_PIN C11 [get_ports {IO3_P}]; # J1-8   IO_L12P_AD0P_86
#set_property PACKAGE_PIN C9  [get_ports {IO4_N}]; # J1-9   IO_L9N_AD3N_86
#set_property PACKAGE_PIN D9  [get_ports {IO4_P}]; # J1-10  IO_L9P_AD3P_86
#set_property PACKAGE_PIN A9  [get_ports {IO5_N}]; # J1-11  IO_L10N_AD2N_86
#set_property PACKAGE_PIN B9  [get_ports {IO5_P}]; # J1-12  IO_L10P_AD2P_86
#set_property PACKAGE_PIN A10 [get_ports {IO6_N}]; # J1-13  IO_L11N_AD1N_86
#set_property PACKAGE_PIN B10 [get_ports {IO6_P}]; # J1-14  IO_L11P_AD1P_86
#set_property PACKAGE_PIN A12 [get_ports {IO7_N}]; # J1-15  IO_L11N_AD9N_87
#set_property PACKAGE_PIN A13 [get_ports {IO7_P}]; # J1-16  IO_L11P_AD9P_87
#set_property PACKAGE_PIN A14 [get_ports {IO8_N}]; # J1-17  IO_L12N_AD8N_87
#set_property PACKAGE_PIN B14 [get_ports {IO8_P}]; # J1-18  IO_L12P_AD8P_87
#set_property PACKAGE_PIN C13 [get_ports {IO9_N}]; # J1-19  IO_L9N_AD11N_87
#set_property PACKAGE_PIN C14 [get_ports {IO9_P}]; # J1-20  IO_L9P_AD11P_87
#set_property PACKAGE_PIN B12 [get_ports {IO10_N}]; # J1-21  IO_L10N_AD10N_87
#set_property PACKAGE_PIN C12 [get_ports {IO10_P}]; # J1-22  IO_L10P_AD10P_87
#set_property PACKAGE_PIN D13 [get_ports {IO11_N}]; # J1-23  IO_L8N_HDGC_87
#set_property PACKAGE_PIN D14 [get_ports {IO11_P}]; # J1-24  IO_L8P_HDGC_87
#set_property PACKAGE_PIN E12 [get_ports {IO12_N}]; # J1-25  IO_L7N_HDGC_87
#set_property PACKAGE_PIN E13 [get_ports {IO12_P}]; # J1-26  IO_L7P_HDGC_87
#set_property PACKAGE_PIN F13 [get_ports {IO13_N}]; # J1-27  IO_L6N_HDGC_87
#set_property PACKAGE_PIN F14 [get_ports {IO13_P}]; # J1-28  IO_L6P_HDGC_87
#set_property PACKAGE_PIN F12 [get_ports {IO14_N}]; # J1-29  IO_L5N_HDGC_87
#set_property PACKAGE_PIN G12 [get_ports {IO14_P}]; # J1-30  IO_L5P_HDGC_87
#set_property PACKAGE_PIN G14 [get_ports {IO15_N}]; # J1-31  IO_L3N_AD13N_87
#set_property PACKAGE_PIN H14 [get_ports {IO15_P}]; # J1-32  IO_L3P_AD13P_87
#set_property PACKAGE_PIN J14 [get_ports {IO16_N}]; # J1-33  IO_L4N_AD12N_87
#set_property PACKAGE_PIN J15 [get_ports {IO16_P}]; # J1-34  IO_L4P_AD12P_87
#set_property PACKAGE_PIN H13 [get_ports {IO17_N}]; # J1-35  IO_L2N_AD14N_87
#set_property PACKAGE_PIN J13 [get_ports {IO17_P}]; # J1-36  IO_L2P_AD14P_87

# ----------------------------------------------------------------------------
# FMC LA - Banks 66, 67
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN H24 [get_ports {FMC_CLK0_N}];     # IO_L14N_T2L_N3_GC_66
#set_property PACKAGE_PIN H23 [get_ports {FMC_CLK0_P}];     # IO_L14P_T2L_N2_GC_66
#set_property PACKAGE_PIN B20 [get_ports {FMC_CLK1_N}];     # IO_L14N_T2L_N3_GC_67
#set_property PACKAGE_PIN B19 [get_ports {FMC_CLK1_P}];     # IO_L14P_T2L_N2_GC_67
#set_property PACKAGE_PIN G25 [get_ports {FMC_LA00_CC_N}];  # IO_L13N_T2L_N1_GC_QBC_66
#set_property PACKAGE_PIN G24 [get_ports {FMC_LA00_CC_P}];  # IO_L13P_T2L_N0_GC_QBC_66
#set_property PACKAGE_PIN J24 [get_ports {FMC_LA01_CC_N}];  # IO_L12N_T1U_N11_GC_66
#set_property PACKAGE_PIN J23 [get_ports {FMC_LA01_CC_P}];  # IO_L12P_T1U_N10_GC_66
#set_property PACKAGE_PIN H22 [get_ports {FMC_LA02_N}];     # IO_L18N_T2U_N11_AD2N_66
#set_property PACKAGE_PIN H21 [get_ports {FMC_LA02_P}];     # IO_L18P_T2U_N10_AD2P_66
#set_property PACKAGE_PIN J20 [get_ports {FMC_LA03_N}];     # IO_L3N_T0L_N5_AD15N_66
#set_property PACKAGE_PIN J19 [get_ports {FMC_LA03_P}];     # IO_L3P_T0L_N4_AD15P_66
#set_property PACKAGE_PIN G26 [get_ports {FMC_LA04_N}];     # IO_L17N_T2U_N9_AD10N_66
#set_property PACKAGE_PIN H26 [get_ports {FMC_LA04_P}];     # IO_L17P_T2U_N8_AD10P_66
#set_property PACKAGE_PIN F25 [get_ports {FMC_LA05_N}];     # IO_L16N_T2U_N7_QBC_AD3N_66
#set_property PACKAGE_PIN F24 [get_ports {FMC_LA05_P}];     # IO_L16P_T2U_N6_QBC_AD3P_66
#set_property PACKAGE_PIN G21 [get_ports {FMC_LA06_N}];     # IO_L9N_T1L_N5_AD12N_67
#set_property PACKAGE_PIN G20 [get_ports {FMC_LA06_P}];     # IO_L9P_T1L_N4_AD12P_67
#set_property PACKAGE_PIN D25 [get_ports {FMC_LA07_N}];     # IO_L21N_T3L_N5_AD8N_66
#set_property PACKAGE_PIN D24 [get_ports {FMC_LA07_P}];     # IO_L21P_T3L_N4_AD8P_66
#set_property PACKAGE_PIN C26 [get_ports {FMC_LA08_N}];     # IO_L23N_T3U_N9_66
#set_property PACKAGE_PIN D26 [get_ports {FMC_LA08_P}];     # IO_L23P_T3U_N8_66
#set_property PACKAGE_PIN E26 [get_ports {FMC_LA09_N}];     # IO_L19N_T3L_N1_DBC_AD9N_66
#set_property PACKAGE_PIN E25 [get_ports {FMC_LA09_P}];     # IO_L19P_T3L_N0_DBC_AD9P_66
#set_property PACKAGE_PIN B26 [get_ports {FMC_LA10_N}];     # IO_L24N_T3U_N11_66
#set_property PACKAGE_PIN B25 [get_ports {FMC_LA10_P}];     # IO_L24P_T3U_N10_66
#set_property PACKAGE_PIN A25 [get_ports {FMC_LA11_N}];     # IO_L23N_T3U_N9_67
#set_property PACKAGE_PIN A24 [get_ports {FMC_LA11_P}];     # IO_L23P_T3U_N8_67
#set_property PACKAGE_PIN C24 [get_ports {FMC_LA12_N}];     # IO_L22N_T3U_N7_DBC_AD0N_66
#set_property PACKAGE_PIN D23 [get_ports {FMC_LA12_P}];     # IO_L22P_T3U_N6_DBC_AD0P_66
#set_property PACKAGE_PIN E23 [get_ports {FMC_LA13_N}];     # IO_L20N_T3L_N3_AD1N_66
#set_property PACKAGE_PIN F23 [get_ports {FMC_LA13_P}];     # IO_L20P_T3L_N2_AD1P_66
#set_property PACKAGE_PIN B24 [get_ports {FMC_LA14_N}];     # IO_L21N_T3L_N5_AD8N_67
#set_property PACKAGE_PIN C23 [get_ports {FMC_LA14_P}];     # IO_L21P_T3L_N4_AD8P_67
#set_property PACKAGE_PIN H19 [get_ports {FMC_LA15_N}];     # IO_L7N_T1L_N1_QBC_AD13N_67
#set_property PACKAGE_PIN H18 [get_ports {FMC_LA15_P}];     # IO_L7P_T1L_N0_QBC_AD13P_67
#set_property PACKAGE_PIN D21 [get_ports {FMC_LA16_N}];     # IO_L20N_T3L_N3_AD1N_67
#set_property PACKAGE_PIN E21 [get_ports {FMC_LA16_P}];     # IO_L20P_T3L_N2_AD1P_67
#set_property PACKAGE_PIN C19 [get_ports {FMC_LA17_CC_N}];  # IO_L13N_T2L_N1_GC_QBC_67
#set_property PACKAGE_PIN C18 [get_ports {FMC_LA17_CC_P}];  # IO_L13P_T2L_N0_GC_QBC_67
#set_property PACKAGE_PIN D20 [get_ports {FMC_LA18_CC_N}];  # IO_L12N_T1U_N11_GC_67
#set_property PACKAGE_PIN D19 [get_ports {FMC_LA18_CC_P}];  # IO_L12P_T1U_N10_GC_67
#set_property PACKAGE_PIN A23 [get_ports {FMC_LA19_N}];     # IO_L19N_T3L_N1_DBC_AD9N_67
#set_property PACKAGE_PIN A22 [get_ports {FMC_LA19_P}];     # IO_L19P_T3L_N0_DBC_AD9P_67
#set_property PACKAGE_PIN E20 [get_ports {FMC_LA20_N}];     # IO_L10N_T1U_N7_QBC_AD4N_67
#set_property PACKAGE_PIN F20 [get_ports {FMC_LA20_P}];     # IO_L10P_T1U_N6_QBC_AD4P_67
#set_property PACKAGE_PIN B21 [get_ports {FMC_LA21_N}];     # IO_L22N_T3U_N7_DBC_AD0N_67
#set_property PACKAGE_PIN C21 [get_ports {FMC_LA21_P}];     # IO_L22P_T3U_N6_DBC_AD0P_67
#set_property PACKAGE_PIN G16 [get_ports {FMC_LA22_N}];     # IO_L5N_T0U_N9_AD14N_67
#set_property PACKAGE_PIN H16 [get_ports {FMC_LA22_P}];     # IO_L5P_T0U_N8_AD14P_67
#set_property PACKAGE_PIN B22 [get_ports {FMC_LA23_N}];     # IO_L24N_T3U_N11_67
#set_property PACKAGE_PIN C22 [get_ports {FMC_LA23_P}];     # IO_L24P_T3U_N10_67
#set_property PACKAGE_PIN A18 [get_ports {FMC_LA24_N}];     # IO_L16N_T2U_N7_QBC_AD3N_67
#set_property PACKAGE_PIN A17 [get_ports {FMC_LA24_P}];     # IO_L16P_T2U_N6_QBC_AD3P_67
#set_property PACKAGE_PIN D18 [get_ports {FMC_LA25_N}];     # IO_L11N_T1U_N9_GC_67
#set_property PACKAGE_PIN E18 [get_ports {FMC_LA25_P}];     # IO_L11P_T1U_N8_GC_67
#set_property PACKAGE_PIN A20 [get_ports {FMC_LA26_N}];     # IO_L18N_T2U_N11_AD2N_67
#set_property PACKAGE_PIN A19 [get_ports {FMC_LA26_P}];     # IO_L18P_T2U_N10_AD2P_67
#set_property PACKAGE_PIN F19 [get_ports {FMC_LA27_N}];     # IO_L8N_T1L_N3_AD5N_67
#set_property PACKAGE_PIN F18 [get_ports {FMC_LA27_P}];     # IO_L8P_T1L_N2_AD5P_67
#set_property PACKAGE_PIN B17 [get_ports {FMC_LA28_N}];     # IO_L15N_T2L_N5_AD11N_67
#set_property PACKAGE_PIN C17 [get_ports {FMC_LA28_P}];     # IO_L15P_T2L_N4_AD11P_67
#set_property PACKAGE_PIN E17 [get_ports {FMC_LA29_N}];     # IO_L4N_T0U_N7_DBC_AD7N_67
#set_property PACKAGE_PIN E16 [get_ports {FMC_LA29_P}];     # IO_L4P_T0U_N6_DBC_AD7P_67
#set_property PACKAGE_PIN C16 [get_ports {FMC_LA30_N}];     # IO_L6N_T0U_N11_AD6N_67
#set_property PACKAGE_PIN D16 [get_ports {FMC_LA30_P}];     # IO_L6P_T0U_N10_AD6P_67
#set_property PACKAGE_PIN F15 [get_ports {FMC_LA31_N}];     # IO_L1N_T0L_N1_DBC_67
#set_property PACKAGE_PIN G15 [get_ports {FMC_LA31_P}];     # IO_L1P_T0L_N0_DBC_67
#set_property PACKAGE_PIN A15 [get_ports {FMC_LA32_N}];     # IO_L17N_T2U_N9_AD10N_67
#set_property PACKAGE_PIN B15 [get_ports {FMC_LA32_P}];     # IO_L17P_T2U_N8_AD10P_67
#set_property PACKAGE_PIN D15 [get_ports {FMC_LA33_N}];     # IO_L3N_T0L_N5_AD15N_67
#set_property PACKAGE_PIN E15 [get_ports {FMC_LA33_P}];     # IO_L3P_T0L_N4_AD15P_67

# ----------------------------------------------------------------------------
# FMC DP - Banks 226, 227
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN N4 [get_ports {FMC_DP0_C2M_N}];      # MGTYTXN0_226
#set_property PACKAGE_PIN N5 [get_ports {FMC_DP0_C2M_P}];      # MGTYTXP0_226
#set_property PACKAGE_PIN M1 [get_ports {FMC_DP0_M2C_N}];      # MGTYRXN0_226
#set_property PACKAGE_PIN M2 [get_ports {FMC_DP0_M2C_P}];      # MGTYRXP0_226
#set_property PACKAGE_PIN L4 [get_ports {FMC_DP1_C2M_N}];      # MGTYTXN1_226
#set_property PACKAGE_PIN L5 [get_ports {FMC_DP1_C2M_P}];      # MGTYTXP1_226
#set_property PACKAGE_PIN K1 [get_ports {FMC_DP1_M2C_N}];      # MGTYRXN1_226
#set_property PACKAGE_PIN K2 [get_ports {FMC_DP1_M2C_P}];      # MGTYRXP1_226
#set_property PACKAGE_PIN J4 [get_ports {FMC_DP2_C2M_N}];      # MGTYTXN2_226
#set_property PACKAGE_PIN J5 [get_ports {FMC_DP2_C2M_P}];      # MGTYTXP2_226
#set_property PACKAGE_PIN H1 [get_ports {FMC_DP2_M2C_N}];      # MGTYRXN2_226
#set_property PACKAGE_PIN H2 [get_ports {FMC_DP2_M2C_P}];      # MGTYRXP2_226
#set_property PACKAGE_PIN G4 [get_ports {FMC_DP3_C2M_N}];      # MGTYTXN3_226
#set_property PACKAGE_PIN G5 [get_ports {FMC_DP3_C2M_P}];      # MGTYTXP3_226
#set_property PACKAGE_PIN F1 [get_ports {FMC_DP3_M2C_N}];      # MGTYRXN3_226
#set_property PACKAGE_PIN F2 [get_ports {FMC_DP3_M2C_P}];      # MGTYRXP3_226
#set_property PACKAGE_PIN F6 [get_ports {FMC_DP4_C2M_N}];      # MGTYTXN0_227
#set_property PACKAGE_PIN F7 [get_ports {FMC_DP4_C2M_P}];      # MGTYTXP0_227
#set_property PACKAGE_PIN D1 [get_ports {FMC_DP4_M2C_N}];      # MGTYRXN0_227
#set_property PACKAGE_PIN D2 [get_ports {FMC_DP4_M2C_P}];      # MGTYRXP0_227
#set_property PACKAGE_PIN E4 [get_ports {FMC_DP5_C2M_N}];      # MGTYTXN1_227
#set_property PACKAGE_PIN E5 [get_ports {FMC_DP5_C2M_P}];      # MGTYTXP1_227
#set_property PACKAGE_PIN C3 [get_ports {FMC_DP5_M2C_N}];      # MGTYRXN1_227
#set_property PACKAGE_PIN C4 [get_ports {FMC_DP5_M2C_P}];      # MGTYRXP1_227
#set_property PACKAGE_PIN D6 [get_ports {FMC_DP6_C2M_N}];      # MGTYTXN2_227
#set_property PACKAGE_PIN D7 [get_ports {FMC_DP6_C2M_P}];      # MGTYTXP2_227
#set_property PACKAGE_PIN B1 [get_ports {FMC_DP6_M2C_N}];      # MGTYRXN2_227
#set_property PACKAGE_PIN B2 [get_ports {FMC_DP6_M2C_P}];      # MGTYRXP2_227
#set_property PACKAGE_PIN B6 [get_ports {FMC_DP7_C2M_N}];      # MGTYTXN3_227
#set_property PACKAGE_PIN B7 [get_ports {FMC_DP7_C2M_P}];      # MGTYTXP3_227
#set_property PACKAGE_PIN A3 [get_ports {FMC_DP7_M2C_N}];      # MGTYRXN3_227
#set_property PACKAGE_PIN A4 [get_ports {FMC_DP7_M2C_P}];      # MGTYRXP3_227
#set_property PACKAGE_PIN P6 [get_ports {FMC_GBTCLK0_M2C_N}];  # MGTREFCLK0N_226
#set_property PACKAGE_PIN P7 [get_ports {FMC_GBTCLK0_M2C_P}];  # MGTREFCLK0P_226
#set_property PACKAGE_PIN K6 [get_ports {FMC_GBTCLK1_M2C_N}];  # MGTREFCLK0N_227
#set_property PACKAGE_PIN K7 [get_ports {FMC_GBTCLK1_M2C_P}];  # MGTREFCLK0P_227

# ----------------------------------------------------------------------------
# FMC COM - Bank 86
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN F10 [get_ports {FMC_SCL}];  # IO_L6P_HDGC_AD6P_86
#set_property PACKAGE_PIN F9  [get_ports {FMC_SDA}];  # IO_L6N_HDGC_AD6N_86
#set_property PACKAGE_PIN G10 [get_ports {PWRGD}];    # IO_L5P_HDGC_AD7P_86

# ----------------------------------------------------------------------------
# LED - Bank 86
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN H9  [get_ports {LED1}];  # IO_L3N_AD9N_86
#set_property PACKAGE_PIN J9  [get_ports {LED2}];  # IO_L3P_AD9P_86
#set_property PACKAGE_PIN G11 [get_ports {LED3}];  # IO_L4N_AD8N_86
#set_property PACKAGE_PIN H11 [get_ports {LED4}];  # IO_L4P_AD8P_86

# ----------------------------------------------------------------------------
# CLK - Bank 65
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN U24 [get_ports {SYS_CLK_N}];  # IO_L13N_T2L_N1_GC_QBC_A07_D23_65
#set_property PACKAGE_PIN T24 [get_ports {SYS_CLK_P}];  # IO_L13P_T2L_N0_GC_QBC_A06_D22_65

# ----------------------------------------------------------------------------
# SD CARD - Bank 84
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN Y16  [get_ports {SD_CD}];   # IO_L9N_AD3N_84
#set_property PACKAGE_PIN Y15  [get_ports {SD_CLK}];  # IO_L7P_HDGC_AD5P_84
#set_property PACKAGE_PIN AA15 [get_ports {SD_CMD}];  # IO_L7N_HDGC_AD5N_84
#set_property PACKAGE_PIN AB14 [get_ports {SD_D0}];   # IO_L8N_HDGC_AD4N_84
#set_property PACKAGE_PIN AA14 [get_ports {SD_D1}];   # IO_L8P_HDGC_AD4P_84
#set_property PACKAGE_PIN AB16 [get_ports {SD_D2}];   # IO_L6N_HDGC_AD6N_84
#set_property PACKAGE_PIN AB15 [get_ports {SD_D3}];   # IO_L6P_HDGC_AD6P_84

# ----------------------------------------------------------------------------
# KEY - Bank 86
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN K9  [get_ports {KEY1}];  # IO_L1N_AD11N_86
#set_property PACKAGE_PIN K10 [get_ports {KEY2}];  # IO_L1P_AD11P_86
#set_property PACKAGE_PIN J10 [get_ports {KEY3}];  # IO_L2N_AD10N_86
#set_property PACKAGE_PIN J11 [get_ports {KEY4}];  # IO_L2P_AD10P_86

# ----------------------------------------------------------------------------
# UART - Bank 84
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN AD13 [get_ports {FPGA_UART_RX}];  # IO_L4P_AD8P_84
#set_property PACKAGE_PIN AC14 [get_ports {FPGA_UART_TX}];  # IO_L5N_HDGC_AD7N_84

# ----------------------------------------------------------------------------
# ETH - Bank 66
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN L19 [get_ports {PHY1_MDC}];    # IO_L4N_T0U_N7_DBC_AD7N_66
#set_property PACKAGE_PIN M19 [get_ports {PHY1_MDIO}];   # IO_L4P_T0U_N6_DBC_AD7P_66
#set_property PACKAGE_PIN K22 [get_ports {PHY1_RXCK}];   # IO_L11P_T1U_N8_GC_66
#set_property PACKAGE_PIN K23 [get_ports {PHY1_RXCTL}];  # IO_L11N_T1U_N9_GC_66
#set_property PACKAGE_PIN L24 [get_ports {PHY1_RXD0}];   # IO_L10P_T1U_N6_QBC_AD4P_66
#set_property PACKAGE_PIN L25 [get_ports {PHY1_RXD1}];   # IO_L10N_T1U_N7_QBC_AD4N_66
#set_property PACKAGE_PIN K25 [get_ports {PHY1_RXD2}];   # IO_L9P_T1L_N4_AD12P_66
#set_property PACKAGE_PIN K26 [get_ports {PHY1_RXD3}];   # IO_L9N_T1L_N5_AD12N_66
#set_property PACKAGE_PIN M25 [get_ports {PHY1_TXCK}];   # IO_L8P_T1L_N2_AD5P_66
#set_property PACKAGE_PIN M26 [get_ports {PHY1_TXCTL}];  # IO_L8N_T1L_N3_AD5N_66
#set_property PACKAGE_PIN L23 [get_ports {PHY1_TXD0}];   # IO_L7N_T1L_N1_QBC_AD13N_66
#set_property PACKAGE_PIN L22 [get_ports {PHY1_TXD1}];   # IO_L7P_T1L_N0_QBC_AD13P_66
#set_property PACKAGE_PIN L20 [get_ports {PHY1_TXD2}];   # IO_L6P_T0U_N10_AD6P_66
#set_property PACKAGE_PIN K20 [get_ports {PHY1_TXD3}];   # IO_L6N_T0U_N11_AD6N_66

# ----------------------------------------------------------------------------
# FAN - Bank 86
# ----------------------------------------------------------------------------
#set_property PACKAGE_PIN G9 [get_ports {FAN}];  # IO_L5N_HDGC_AD7N_86

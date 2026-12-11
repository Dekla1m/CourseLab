# Тактовый вход 100 МГц
set_property -dict {PACKAGE_PIN E3 IOSTANDARD LVCMOS33} [get_ports CLK]
create_clock -name sys_clk_pin -period 10.000 [get_ports CLK]

# Аппаратный сброс, активный ноль
set_property -dict {PACKAGE_PIN C12 IOSTANDARD LVCMOS33} [get_ports SYS_NRST]

# UART
set_property -dict {PACKAGE_PIN C4 IOSTANDARD LVCMOS33} [get_ports UART_RXD]
set_property -dict {PACKAGE_PIN D4 IOSTANDARD LVCMOS33} [get_ports UART_TXD]

# Кнопки
set_property -dict {PACKAGE_PIN N17 IOSTANDARD LVCMOS33} [get_ports BTN_PROG]
set_property -dict {PACKAGE_PIN M18 IOSTANDARD LVCMOS33} [get_ports BTN_MODE]
# Левая кнопка платы: запрос нового ключа через CPU.
set_property -dict {PACKAGE_PIN P17 IOSTANDARD LVCMOS33} [get_ports BTN_KEY]

# clk_sdram's rate in the core, 57.27 MHz
create_clock -name clk -period 17.460 [get_ports clk]
derive_clock_uncertainty
set_false_path -from [get_ports {rst_n we waddr[*] wdata[*] rd_evt raddr_evt[*] raddr[*]}]
set_false_path -to [get_ports {rdata[*]}]

# 70 MHz asked, to see how far it goes (the slack, and the Fmax summary)
create_clock -name clk -period 14.286 [get_ports clk]
derive_clock_uncertainty
set_false_path -from [get_ports rst_n]
set_false_path -to [get_ports {mark[*] illegal}]

# Worst setup and hold paths of each operating condition, for a build whose
# timing is not met (.github/workflows/build.yml runs it then):
#   quartus_sta -t ../../tools/sta_worst.tcl ap_core     (from src/fpga)
# Writes output_files/sta_worst.txt.
# SPDX-License-Identifier: MIT
set project [lindex $quartus(args) 0]
project_open $project
create_timing_netlist
read_sdc
update_timing_netlist
set out output_files/sta_worst.txt
file delete -force $out
foreach_in_collection op [get_available_operating_conditions] {
	set_operating_conditions $op
	update_timing_netlist
	set name [get_operating_conditions_info $op -display_name]
	foreach kind {hold setup} {
		set f [open $out a]
		puts $f "==== $name: worst $kind paths"
		close $f
		report_timing -$kind -npaths 8 -nworst 1 -detail summary -append -file $out
	}
}
delete_timing_netlist
project_close

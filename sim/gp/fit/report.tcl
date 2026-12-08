# The fit's worst setup paths in every timing corner (quartus_sta -t report.tcl): output_files/worst_*.txt
project_open gp_fit
create_timing_netlist
read_sdc
update_timing_netlist
set i 0
foreach corner [get_available_operating_conditions] {
    set_operating_conditions $corner
    update_timing_netlist
    report_timing -setup -npaths 12 -detail summary -file output_files/worst_paths_$i.txt
    report_timing -setup -npaths 1 -detail full_path -file output_files/worst_path_full_$i.txt
    incr i
}
delete_timing_netlist
project_close

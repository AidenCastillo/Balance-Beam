# Build BBa for the original Nexys 4 (xc7a100tcsg324-1).
# Run from the project folder:  vivado -mode batch -source scripts/build_nexys4.tcl
set proj_dir [file normalize [file dirname [info script]]/..]
open_project "$proj_dir/Balance Beam.xpr"

set_property part xc7a100tcsg324-1 [current_project]

# Constraints: Nexys 4 pins on, A7 pins off, keep the VGA CDC constraints.
set n4 "$proj_dir/Balance Beam.srcs/constrs_1/new/BBa_Nexys4.xdc"
if {[llength [get_files -quiet -of_objects [get_filesets constrs_1] [list $n4]]] == 0} {
    add_files -fileset constrs_1 -norecurse [list $n4]
}
set_property is_enabled true  [get_files [list $n4]]
set_property is_enabled false [get_files -of_objects [get_filesets constrs_1] *Lab7_A7.xdc]
set_property is_enabled true  [get_files -of_objects [get_filesets constrs_1] *vga_cdc.xdc]
set_property target_constrs_file $n4 [get_filesets constrs_1]

set_property top BBa [get_filesets sources_1]
update_compile_order -fileset sources_1

# Upgrade the clock wizard IP if it was made with an older Vivado.
set ips [get_ips clk_wiz_0]
report_ip_status
upgrade_ip $ips
generate_target all $ips

reset_run synth_1
launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} { error "Synthesis failed" }

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "Implementation failed" }

open_run impl_1
report_timing_summary -file "$proj_dir/timing_summary.txt"
puts "BITSTREAM: [get_property DIRECTORY [get_runs impl_1]]/BBa.bit"
close_project

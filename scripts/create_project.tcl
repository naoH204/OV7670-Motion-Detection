# Vivado 2022.2. Run from the Tcl Console with no project open.
# Example: source {D:/FPGA/OV7670-Motion-Detection/scripts/create_project.tcl}
set root [file dirname [file dirname [file normalize [info script]]]]
set destination [file join $root build]
set project_name OV7670_Motion_Detection
set project_file [file join $destination ${project_name}.xpr]
if {[file exists $project_file]} {
    error "Project already exists. Open $project_file instead."
}
set rtl [lsort [glob -directory [file join $root rtl] *.vhd]]
set tests [lsort [glob -directory [file join $root sim] *.vhd]]
set constraint [file join $root constrs Arty-A7-35T-Live.xdc]
set cores [list]
foreach core {clk_generator vga_clk_gen blk_mem_gen_1} {
    lappend cores [file join $root ip ${core}.xci]
}
foreach path [concat $cores [list $constraint]] {
    if {![file isfile $path]} {error "Missing source: $path"}
}
create_project $project_name $destination -part xc7a35ticsg324-1L
set_property target_language VHDL [current_project]
set_property simulator_language Mixed [current_project]
set_property target_simulator XSim [current_project]
set board [get_board_parts -quiet digilentinc.com:arty-a7-35:part0:1.1]
if {[llength $board] == 1} {
    set_property board_part [lindex $board 0] [current_project]
}
add_files -norecurse -fileset sources_1 $rtl
add_files -norecurse -fileset constrs_1 [list $constraint]
foreach xci $cores {
    import_ip [list $xci]
}
add_files -norecurse -fileset sim_1 $tests
set_property file_type {VHDL 2008} [get_files -of_objects [get_filesets sim_1] -filter {NAME =~ *.vhd}]
set_property top top [get_filesets sources_1]
set_property top motion_overlay_tb [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
generate_target all [get_ips]
puts "Project: $project_file"
puts "Design top: top. Simulation top: motion_overlay_tb."

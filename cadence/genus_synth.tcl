# ------------------------------------------------------------------
# Cadence Genus synthesis script for axi_pwm_timer
# Run from inside the cadence/ folder:   genus -f genus_synth.tcl
# EDIT the two library lines below to match your college's PDK
# (ask the lab instructor for the path, e.g. 90nm / 45nm slow.lib)
# ------------------------------------------------------------------
set_db init_lib_search_path /path/to/your/library/
set_db library              slow.lib

read_hdl ../rtl/axi_lite_slave_if.v ../rtl/timer.v ../rtl/pwm.v ../rtl/axi_pwm_timer.v
elaborate axi_pwm_timer

# 100 MHz clock constraint
create_clock -name ACLK -period 10 [get_ports ACLK]
set_input_delay  1 -clock ACLK [remove_from_collection [all_inputs] [get_ports ACLK]]
set_output_delay 1 -clock ACLK [all_outputs]

set_db syn_generic_effort medium
set_db syn_map_effort     medium
set_db syn_opt_effort     medium
syn_generic
syn_map
syn_opt

file mkdir reports
report_area   > reports/area.rpt
report_timing > reports/timing.rpt
report_power  > reports/power.rpt
report_gates  > reports/gates.rpt
write_hdl     > reports/axi_pwm_timer_netlist.v
write_sdc     > reports/axi_pwm_timer.sdc

gui_show

create_clock -name sys_clk -period 20.000 [get_ports {clock_50}]
derive_clock_uncertainty

# These inputs are asynchronous. The synchronizer stages are clocked by sys_clk.
set_false_path -from [get_ports {key_n sw[*] fin_r fin_c fin_l}]

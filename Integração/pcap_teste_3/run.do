vlib work
vlog -work work -sv packet_parser.sv
vlog -work work -sv flow_identification_unit.sv
vlog -work work -sv hash_unit.sv
vlog -work work -sv fiu_hash_top.sv
vlog -work work -sv controller_base.sv
vlog -work work -sv flow_table.sv
vlog -work work -sv flow_finalizer.sv
vlog -work work -sv top_extracao_features_com_parser.sv
vlog -work work -sv tb_pcap_grande_completo_gap40.sv
vsim -onfinish stop -voptargs=+acc work.tb_pcap_grande_completo_gap40
run -all

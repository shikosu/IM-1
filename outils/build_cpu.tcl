# build_cpu.tcl : synthèse de la CARTE CPU (sommet im1r_top) en ligne de commande (rapport 16 §13.1, §16)
# Ne se lance pas seul : sh outils/gw_build_cpu.sh <1|0> <dossier de travail>   (1 = CPU_VIDEO = 1, 0 = CPU_VIDEO = 0)
# Le script shell prépare IM1_SRC (copie des sources) et IM1_NAME (nom de base des rapports), puis lance gw_sh sur ce fichier.
# Résultats dans <dossier>/impl : gwsynthesis/<nom>_syn.rpt.html, pnr/<nom>.rpt.txt (ressources), pnr/<nom>.tr (timing), pnr/<nom>.fs
set D $::env(IM1_SRC)
set N $::env(IM1_NAME)
set_device -device_version C GW2AR-LV18QN88C8/I7
add_file $D/im1_ref.v
add_file $D/im1_ref.cst
add_file $D/im1_ref.sdc
set_option -top_module im1r_top
set_option -verilog_std v2001
set_option -output_base_name $N
set_option -gen_text_timing_rpt 1
# Les broches 54, 55, 56 du son (hp_din, hp_ws, hp_bck) sont des broches SSPI à double usage : sans cette option le placement
# s'arrête sur PR2017 « dedicated pin (SSPI) ». C'est la case « Dual-Purpose Pin » de l'IDE (commentaire de im1_ref.cst).
set_option -use_sspi_as_gpio 1
run all

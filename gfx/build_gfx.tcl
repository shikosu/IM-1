# build_gfx.tcl : synthèse de la carte graphique 720p en ligne de commande (rapport 16 §13.1)
# Usage (depuis la racine du dépôt) :  sh gfx/gw_build.sh gfx/build_gfx.tcl <dossier de travail>
# gw_sh écrit le dossier impl/ dans le dossier de travail. Les sources sont prises À CÔTÉ de ce script.
# Police : Gowin lit le $readmemh à partir du dossier de video_gfx.v : im1gfx_top lui donne "../font_ref.hex"
# (racine du dépôt). Si le journal contient « EX3988 : Cannot open file », la police est vide : vérifier le chemin.
# Résultats : impl/gwsynthesis/gfx_720_syn.rpt.html, impl/pnr/gfx_720.rpt.txt (ressources),
#             impl/pnr/gfx_720.tr (timing en texte), impl/pnr/gfx_720.fs (bitstream).
set D [file dirname [file normalize [info script]]]
set_device -device_version C GW2AR-LV18QN88C8/I7
add_file $D/gfx_ref.v
add_file $D/video_gfx.v
add_file $D/tmds_gfx.v
add_file $D/sdram_gfx.v
add_file $D/moteur_gfx.v
add_file $D/tri_gfx.v
add_file $D/geo_gfx.v
add_file $D/gfx_ref.cst
add_file $D/gfx_ref.sdc
set_option -top_module im1gfx_top
set_option -verilog_std v2001
set_option -output_base_name gfx_720
# Étape 6 : placement piloté par le temps (le moteur de triangles a rempli 51 % de la puce : sans cette option le placement par défaut
# donne +0,3 à +1,0 ns de marge selon les essais, avec elle +2 ns). Option du placeur de gw_sh (-place_option) ; [À VÉRIFIER] son nom dans l'IDE.
set_option -place_option 1
# route_option 1 (routage orienté timing) : à l'étape 10, avec 9e + étape 11, la marge de clk_core en 720p passe de +0,213 ns
# (route_option 0) à +0,837 ns ; place_option 0 / 2 ne changent rien d'utile (rapport 16 §28)
set_option -route_option 1
set_option -gen_text_timing_rpt 1
run all

#!/bin/sh
# Banc de mise au point du branchement de la géométrie dans le moteur (étape 7). Depuis n'importe où :
#   sh gfx/verif/geo_misepoint/run_sys.sh <mode> [graine] [n]      mode : mix | cube0 | cubeA | cubeB | cubeC  (voir gen_sys.py)
#   BUS=1 sh gfx/verif/geo_misepoint/run_sys.sh mix 3 6             même chose PAR LE BUS (pont du CPU + carte complète), tb_g7bus.v
# numpy est nécessaire (le python3 du PATH doit l'avoir). Tout est écrit dans build/geo7/<mode>_<graine>/.
cd "$(dirname "$0")/../../.." || exit 1
R=$(pwd); mode=${1:-mix}; seed=${2:-1}; n=${3:-6}
D=$R/build/geo7/${mode}_${seed}; mkdir -p "$D"
python3 gfx/verif/geo_misepoint/gen_sys.py "$D" "$mode" "$seed" "$n" || exit 1
if [ -n "$BUS" ]; then
    iverilog -g2005 -DIM1_SIM -DG7_720=1 -DG7_PETIT=1 -DG7DIR=\"$D\" -s tb_g7bus -o "$D/tb" gfx/verif/geo_misepoint/tb_g7bus.v im1_ref.v \
        gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v gfx/moteur_gfx.v gfx/tri_gfx.v gfx/geo_gfx.v gfx/verif/sdram_rafale_model.v || exit 1
    vvp -n "$D/tb" > "$D/log.txt" 2>&1
else
    iverilog -g2005 -DIM1_SIM -s tb_g7 -o "$D/tb" gfx/verif/geo_misepoint/tb_g7.v gfx/sdram_gfx.v gfx/moteur_gfx.v gfx/tri_gfx.v gfx/geo_gfx.v \
        gfx/verif/sdram_rafale_model.v || exit 1
    vvp -n "$D/tb" +dir="$D" > "$D/log.txt" 2>&1
fi
tail -${TAILN:-8} "$D/log.txt"

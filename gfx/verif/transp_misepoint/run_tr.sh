#!/bin/sh
# Banc de mise au point étape 9e (transparence 50 %, §15.3) : sh gfx/verif/transp_misepoint/run_tr.sh [gen|perf]   (depuis n'importe où ; numpy requis)
#   (sans argument) : gen_tr.py (32 cas : triangles plats/Gouraud/Z, TRI_TEX, TRI 3D, BLIT p[1] sur 2 surfaces et recouvrants, gros BLIT, listes du modèle) puis tb_tr.v
#   perf            : gen_perf.py puis tb_perf.v (lignes PERF : cycles par triangle et par BLIT)
cd "$(dirname "$0")/../../.." || exit 1
mkdir -p build
GFX="gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v gfx/moteur_gfx.v gfx/tri_gfx.v gfx/geo_gfx.v"
D=gfx/verif/transp_misepoint
if [ "$1" = perf ]; then
    python3 $D/gen_perf.py > /dev/null || exit 1
    iverilog -g2005 -DIM1_SIM -s tb_gtri -o build/tb_trperf $D/tb_perf.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX || exit 1
    vvp -n build/tb_trperf | grep -E '^(PERF|OK|ECHEC)'
else
    python3 $D/gen_tr.py > build/gen_tr.log || exit 1
    iverilog -g2005 -DIM1_SIM -s tb_gtri -o build/tb_tr $D/tb_tr.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX || exit 1
    vvp -n build/tb_tr | tail -15
fi

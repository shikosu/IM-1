#!/bin/sh
# Banc de mise au point étape 9 : sh gfx/verif/tex_misepoint/run_mp.sh [tb_gtri|tb_gtri_z ...]   (depuis la racine du dépôt)
cd "$(dirname "$0")/../../.." || exit 1
GFX="gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v gfx/moteur_gfx.v gfx/tri_gfx.v gfx/geo_gfx.v $(ls gfx/tex_gfx.v 2>/dev/null)"
iverilog -g2005 -DIM1_SIM -s tb_gtri -o build/tb_mp gfx/verif/tex_misepoint/tb_mp.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX 2> build/tb_mp.log || { cat build/tb_mp.log | head; exit 1; }
vvp -n build/tb_mp "$@" | tail -${TAILN:-12}

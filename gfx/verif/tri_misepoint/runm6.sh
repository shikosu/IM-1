#!/bin/sh
# usage: runm6.sh dir [defs...]  (banc bus tb_m6, 720p)
SC=/private/tmp/claude-501/s/215974115691/scratchpad/rtl6
D=$1; shift
cd /Users/shikosu/Documents/IM-1-gfx6
iverilog -g2005 -DIM1_SIM -DM6_720=1 -DM6_PETIT=${PETIT:-1} -DM6_TMAX=${TMAX:-400_000_000} -DM6DIR=\"$D\" "$@" -s ${TB:-tb_m6} -o $D/tb_m6 $SC/${TBF:-tb_m6}.v im1_ref.v gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v gfx/moteur_gfx.v gfx/tri_gfx.v gfx/verif/sdram_rafale_model.v 2>&1 | head -20
vvp -n $D/tb_m6 > $D/log.txt 2>&1; tail -${TAILN:-14} $D/log.txt

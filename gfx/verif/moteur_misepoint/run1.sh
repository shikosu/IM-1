#!/bin/sh
# usage: run1.sh dir [defs...]
SC=/private/tmp/claude-501/s/215974115691/scratchpad/rtl5
D=$1; shift
cd /Users/shikosu/Documents/IM-1-gfx5
iverilog -g2005 -DIM1_SIM -DM5_720=1 -DM5_PETIT=${PETIT:-1} -DM5_TMAX=${TMAX:-400_000_000} -DM5DIR=\"$D\" "$@" -s ${TB:-tb_m5} -o $D/tb_m5 $SC/${TBF:-tb_m5}.v im1_ref.v gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v gfx/moteur_gfx.v gfx/verif/sdram_rafale_model.v 2>&1 | head -20
vvp -n $D/tb_m5 > $D/log.txt 2>&1; tail -30 $D/log.txt

#!/bin/sh
# usage: run6.sh dir [defs...]   (tb_t6, compile + run)
SC=/private/tmp/claude-501/s/215974115691/scratchpad/rtl6
D=$1; shift
cd /Users/shikosu/Documents/IM-1-gfx6
iverilog -g2005 -DIM1_SIM -DT6_BURST=64 -DT6_TMAX=${TMAX:-100_000_000} "$@" -s tb_t6 -o $D/tb_t6 $SC/tb_t6.v gfx/sdram_gfx.v gfx/moteur_gfx.v gfx/tri_gfx.v gfx/verif/sdram_rafale_model.v 2>&1 | head -30
vvp -n $D/tb_t6 +dir=$D $VV > $D/log.txt 2>&1; tail -${TAILN:-14} $D/log.txt

#!/bin/sh
# usage : run.sh kind seed size dump pin pout
# numpy est nécessaire (gen.py, cmp.py) : le python3 du PATH doit l'avoir (sinon : export PATH=<venv>/bin:$PATH avant)
cd "$(dirname "$0")"
R=$(cd ../../.. && pwd)          # racine du dépôt
D=${TMPD:-.}
kind=$1; seed=$2; size=$3; dump=${4:-0}; pin=${5:-0}; pout=${6:-100}
python3 gen.py $kind $seed $size $dump || exit 1
N=$(wc -l < cmds.hex | tr -d ' ')
iverilog -g2005 -DIM1_SIM -s tb_geo -o tb_geo.vvp tb_geo.v $R/gfx/geo_gfx.v || exit 1
vvp -n tb_geo.vvp +n=$N +dump=$dump +pin=$pin +pout=$pout +seed=$seed +log=out.log | tail -2
python3 cmp.py out.log

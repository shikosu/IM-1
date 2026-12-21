#!/bin/zsh
# numpy est nécessaire (gen.py, cmp.py) : le python3 du PATH doit l'avoir (sinon : export PATH=<venv>/bin:$PATH avant)
cd "$(dirname "$0")"
R=$(cd ../../.. && pwd)          # racine du dépôt
SRC=$R/gfx/geo_gfx.v
typeset -a M
M=("sw == 8'd255@@sw == 8'd254" "34'sd8192@@34'sd8191" "ze17 <= near17@@ze17 < near17" "!= {16{xyf[15]}}@@!= {16{xyf[14]}}" "dcnt <= 5'd15@@dcnt <= 5'd14" "if (ck == 2'd1)  @@if (1'b0)  " "((hx | hy) ? 2'b10@@((hx) ? 2'b10" "rovf ? {rsum[20], {15{~rsum[20]}}}@@rovf ? {1'b0, {15{1'b1}}}" "xysub = (dw == 2'd0) ? sx : ~sy@@xysub = (dw == 2'd0) ? sx : sy" "{(ph == P_FIN) ? ay : ax, 4'b0000} + {15'd0, ze[14:1]}@@{(ph == P_FIN) ? ay : ax, 4'b0000} + {15'd0, ze[14:0]}" "ra = adv ? {ti_ik, ik[1:0]} : ra_q@@ra = {ti_ik, ik[1:0]}")
python3 gen.py scene 31 10 1 >/dev/null; cp cmds.hex c_scene.hex; cp exp.pkl e_scene.pkl
python3 gen.py hors 32 12 1 >/dev/null; cp cmds.hex c_hors.hex; cp exp.pkl e_hors.pkl
python3 gen.py dirige 33 24 1 >/dev/null; cp cmds.hex c_dir.hex; cp exp.pkl e_dir.pkl
python3 gen.py inval 34 2 1 >/dev/null; cp cmds.hex c_inv.hex; cp exp.pkl e_inv.pkl
for m in $M; do
  a=${m%%@@*}; b=${m##*@@}
  python3 - "$a" "$b" "$SRC" <<'PY'
import sys
s=open(sys.argv[3]).read()
assert s.count(sys.argv[1])==1, sys.argv[1]
open('mut.v','w').write(s.replace(sys.argv[1],sys.argv[2]))
PY
  iverilog -g2005 -DIM1_SIM -s tb_geo -o mut.vvp tb_geo.v mut.v || continue
  res=OK
  for k in inv hors dir scene; do
    cp c_$k.hex cmds.hex; cp e_$k.pkl exp.pkl
    N=$(wc -l < cmds.hex | tr -d ' ')
    vvp -n mut.vvp +n=$N +dump=1 +pin=10 +pout=60 +log=out.log >/dev/null
    python3 cmp.py out.log >/dev/null 2>&1 || { res="DETECTE ($k)"; break; }
  done
  echo "$res : $a"
done

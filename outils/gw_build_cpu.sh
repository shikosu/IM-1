#!/bin/sh
# Synthèse Gowin de la carte CPU en ligne de commande (rapport 16 §13.1, §16).
# Usage (depuis n'importe où) : sh outils/gw_build_cpu.sh <1|0> <dossier de travail>
#   1 : CPU_VIDEO = 1, la carte CPU d'avant (HDMI sur les broches 33-40, im1_ref.cst tel quel)
#   0 : CPU_VIDEO = 0, carte CPU allégée : sans police, tampon de ligne, attributs, TMDS, OSER10, TLVDS ; les broches 33-40 sont libres
# Pour 0, la copie de im1_ref.v commence par « `define IM1R_NO_HDMI » (les ports tmds_* n'existent plus dans im1r_top et
# CPU_VIDEO y vaut 0 par défaut) et la copie de im1_ref.cst n'a plus les 8 lignes HDMI (IO_LOC / IO_PORT de tmds_*).
# im1_ref.v est copié avec ses .hex dans <dossier>/src : Gowin lit les $readmemh à côté du .v. Le moniteur est monitor_uart.hex
# (celui de la carte, voir rapport 16 §3), copié sous le nom monitor_ref.hex que im1r_top attend par défaut.
V=${1:?usage : gw_build_cpu.sh <1|0> <dossier>}
W=${2:?usage : gw_build_cpu.sh <1|0> <dossier>}
R=$(cd "$(dirname "$0")/.." && pwd)
G=/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA/IDE
L=$G/lib
[ -x "$G/bin/gw_sh" ] || { echo "gw_sh introuvable ($G/bin/gw_sh)"; exit 2; }
mkdir -p "$W/src" || exit 2
W=$(cd "$W" && pwd)
S=$W/src
cp "$R/monitor_ext.hex" "$R/font_ref.hex" "$S/" || exit 2
cp "$R/monitor_uart.hex" "$S/monitor_ref.hex" || exit 2
case "$V" in
  1) cp "$R/im1_ref.v" "$R/im1_ref.cst" "$R/im1_ref.sdc" "$S/"; N=cpu_vid1 ;;
  0) { echo '`define IM1R_NO_HDMI'; cat "$R/im1_ref.v"; } > "$S/im1_ref.v"
     grep -v 'tmds_' "$R/im1_ref.cst" > "$S/im1_ref.cst"
     cp "$R/im1_ref.sdc" "$S/"; N=cpu_vid0 ;;
  *) echo "premier argument : 1 ou 0"; exit 2 ;;
esac
cd "$W" || exit 2
IM1_SRC=$S IM1_NAME=$N DYLD_FRAMEWORK_PATH=$L DYLD_LIBRARY_PATH=$L "$G/bin/gw_sh" "$R/outils/build_cpu.tcl"

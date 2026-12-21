#!/bin/sh
# Synthèse Gowin de la CARTE E/S en ligne de commande (sommet im1es_top), sans ouvrir l'IDE (rapport 16 §13.1).
# Usage (depuis n'importe où) :  sh es/gw_build.sh <dossier de travail> [révision git]
#   sans révision : les fichiers es/ du dépôt tels qu'ils sont ;  avec (HEAD, un commit…) : ceux de cette révision, pour comparer.
#   PLACE et ROUTE dans l'environnement : options du placeur et du routeur. 1 et 1 par défaut (orientés timing) : 4,2 ns de marge à 48 MHz,
#   contre 2,0 ns avec 0 et 0, les réglages de l'IDE pour ce projet (Project → Configuration → Place & Route).
# Les sources sont COPIÉES dans <dossier>/src : rien n'est écrit dans es/impl/. Résultats dans <dossier>/impl :
#   gwsynthesis/im1_es_syn.rpt.html, pnr/im1_es.rpt.txt (ressources), pnr/im1_es.tr (timing), pnr/im1_es.fs (bitstream).
# Affiche à la fin l'essentiel ; code de sortie ≠ 0 si la synthèse échoue ou si une contrainte de temps est violée.
W=${1:?usage : gw_build.sh <dossier de travail> [révision git]}
REV=$2
R=$(cd "$(dirname "$0")/.." && pwd)
G=/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA/IDE
L=$G/lib
[ -x "$G/bin/gw_sh" ] || { echo "gw_sh introuvable ($G/bin/gw_sh)"; exit 2; }
mkdir -p "$W/src" || exit 2
W=$(cd "$W" && pwd)
S=$W/src
case "$W/" in "$R/es/"*) echo "dossier de travail dans es/ : refusé (es/impl/ appartient à l'IDE)"; exit 2 ;; esac
for f in es_ref.v usb_host_es.v audio_es.v es_ref.cst es_ref.sdc; do
    if [ -n "$REV" ]; then git -C "$R" show "$REV:es/$f" > "$S/$f" || exit 2
    else cp "$R/es/$f" "$S/$f" || exit 2; fi
done
rm -rf "$W/impl"
cat > "$W/build_es.tcl" <<TCL
set_device -device_version C GW2AR-LV18QN88C8/I7
add_file $S/es_ref.v
add_file $S/usb_host_es.v
add_file $S/audio_es.v
add_file $S/es_ref.cst
add_file $S/es_ref.sdc
set_option -top_module im1es_top
set_option -verilog_std v2001
set_option -output_base_name im1_es
set_option -place_option ${PLACE:-1}
set_option -route_option ${ROUTE:-1}
set_option -gen_text_timing_rpt 1
# hp_din, hp_ws, hp_bck (54, 55, 56) sont des broches SSPI à double usage : case « Dual-Purpose Pin » de l'IDE
set_option -use_sspi_as_gpio 1
run all
TCL
cd "$W" || exit 2
DYLD_FRAMEWORK_PATH=$L DYLD_LIBRARY_PATH=$L "$G/bin/gw_sh" "$W/build_es.tcl" > "$W/gw.log" 2>&1
T=$W/impl/pnr/im1_es.tr
P=$W/impl/pnr/im1_es.rpt.txt
if [ ! -s "$W/impl/pnr/im1_es.fs" ] || [ ! -s "$T" ]; then
    echo "ECHEC de la synthèse (voir $W/gw.log)"; grep -i 'error' "$W/gw.log" | head -5; exit 1
fi
grep -E '^ +(Logic|--LUT|--SSRAM|Register|CLS|BSRAM) ' "$P"
grep -E 'Violated Endpoints' "$T"
# fréquence maximale par horloge, puis plus petite marge de setup par horloge (période demandée - période atteinte)
awk '/2.3 Max Frequency/{f=1} /2.4 Total/{f=0} f && /MHz\)/{gsub(/\(MHz\)/,""); printf "  %-32s demande %7.3f MHz, atteint %7.3f MHz, marge %.3f ns\n", $2, $3, $4, 1000/$3-1000/$4}' "$T"
if grep -E 'Violated Endpoints' "$T" | grep -vq ':0'; then echo "ECHEC : contrainte de temps violée"; exit 1; fi
echo "OK synthese carte E/S ($W)"

#!/bin/sh
# Bancs de la carte graphique (rapport 16). Appelé par run_tests.sh (une ligne) ; peut aussi se lancer seul :
#   sh gfx/run_gfx_tests.sh        (depuis n'importe où)
# Code de sortie 0 si tout passe. Chaque ligne : nom du test puis « OK … » ou « ECHEC … ».
# Les mutants (chaque banc doit détecter au moins un défaut injecté) se lancent à part : python3 gfx/mutants.py
cd "$(dirname "$0")/.." || exit 1
mkdir -p build
status=0
# grun <module de tête> <options iverilog> <fichiers…> : compile puis simule, garde la dernière ligne OK/ECHEC
grun() {
    tb=$1; opts=$2; shift 2
    printf '%-21s ' "$tb"
    if ! iverilog -g2005 -DIM1_SIM $opts -s "$tb" -o "build/$tb" "$@" 2> "build/$tb.log"; then
        echo "ECHEC de compilation (voir build/$tb.log)"; status=1; return
    fi
    out=$(vvp -n "build/$tb" | tee -a "build/$tb.log" | grep -E '^(OK|ECHEC)' | tail -1)
    [ -n "$out" ] || out="ECHEC : pas de ligne OK/ECHEC (voir build/$tb.log)"
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
}
GFX="gfx/gfx_ref.v"
ES="es/es_ref.v es/usb_host_es.v es/audio_es.v"

# --- Étape 1 : la liaison (rapport 16 §5, §20) ---
# tb_glink : pont du CPU (im1r_gbridge) + carte graphique (im1gfx_core), fils avec retards, 6 réglages d'horloges et de
#            retards + 1 réglage piégé (AD[3] coupé) ; tb_glink_absent : carte absente ; tb_glink_timeout : carte muette.
for tb in tb_glink tb_glink_absent tb_glink_timeout; do
    grun $tb "" tb_glink.v im1_ref.v $GFX
done
# tb_glink_sys : IM-1 complet + carte E/S + carte graphique sur le bus partagé, programme exemples/gfx_link_sim.asm
python3 outils/im1asm.py exemples/gfx_link_sim.asm build/gfx_link_prog.hex > /dev/null
for tb in tb_glink_sys tb_glink_sys_absent; do
    grun $tb "-DGLINK_PROG=\"build/gfx_link_prog.hex\"" tb_glink.v im1_ref.v $ES $GFX gfx/verif/gowin_prims_sim.v
done
# tb_top_sansusb : vue de synthèse de la carte CPU (sans hôte USB local ni pll_usb) : moniteur + clavier de la carte E/S
grun tb_top_sansusb "-DIM1_NO_LOCAL_USB" tb_top_sansusb.v tb_system_ref.v $ES im1_ref.v
# émulateur : gfx_link_test.asm (carte présente, absente, muette, fils collés, paquets mal formés)
printf '%-21s ' test_gfx_link_emu
out=$(python3 outils/test_gfx_link_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac

exit $status

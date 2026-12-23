#!/bin/bash
# run_sdram_tests.sh : toutes les vérifications du contrôleur SDRAM (jalon M3), en simulation.
#   ./run_sdram_tests.sh          tout (environ 5 minutes)
#   ./run_sdram_tests.sh rapide   sans le long banc complet (64 ms) ni les mutants (environ 1 minute)
# Prérequis : Icarus Verilog (brew install icarus-verilog).  Python 3 pour les mutants.
cd "$(dirname "$0")" || exit 1
mkdir -p build
RAPIDE=0; [ "$1" = "rapide" ] && RAPIDE=1
FAIL=0
SRC="sdram_model.v sdram_ctrl.v"

ok()  { echo "  [OK]    $1"; }
ko()  { echo "  [ECHEC] $1"; FAIL=1; }

# lance une simulation et vérifie qu'elle affiche une ligne "OK" et aucune ligne "ECHEC"
run() {  # run <nom> <fichier_sortie> <iverilog args...>
    local nom="$1" out="$2"; shift 2
    iverilog -g2005 -o "build/$out" "$@" 2>build/$out.err || { ko "$nom (compilation)"; cat build/$out.err; return; }
    timeout 900 vvp -n "build/$out" > "build/$out.log" 2>&1
    if grep -q "^ECHEC" "build/$out.log" || ! grep -q "^OK" "build/$out.log"; then ko "$nom"; tail -5 "build/$out.log"; else ok "$nom"; fi
}

echo "1) Contrôleur contre le modèle de la puce"
if [ $RAPIDE = 1 ]; then
    run "25,2 MHz, CL2, horloge puce inversée (rapide)" tb_q  -DTB_QUICK=1 -s tb_sdram_ref $SRC tb_sdram_ref.v
else
    run "25,2 MHz, CL2, horloge puce inversée (complet, 64 ms)" tb_full -s tb_sdram_ref $SRC tb_sdram_ref.v
fi
run "25,2 MHz, CL2, modèle d'avant le 22/12/2026 (FICHE = 0, TENUE = 0, rapide)" tb_q_anc -DTB_QUICK=1 -DTB_MODELE_ANCIEN -s tb_sdram_ref $SRC tb_sdram_ref.v

echo "2) Matrice de fréquences / CL / sens de l'horloge (version rapide)"
for cfg in "12000000 2 1" "25200000 2 0" "25200000 3 1" "40000000 2 1" "50000000 2 1" "50000000 3 1"; do
    set -- $cfg
    run "f=$1 Hz, CL=$2, horloge puce inversée=$3" tb_cfg -DTB_QUICK=1 -DTB_CLK_HZ=$1 -DTB_CL=$2 -DTB_SDCLK_INV=$3 -s tb_sdram_ref $SRC tb_sdram_ref.v
done

echo "3) Auto-test de la carte (calibration, balayages, UART)"
run "auto-test : 2 passages sans erreur"            tb_sdt   -s tb_sdt_ref $SRC sdt_selftest.v tb_sdt_ref.v
run "auto-test, modèle d'avant (rd_extra choisi 0)"  tb_sdt_a -DTB_MODELE_ANCIEN -s tb_sdt_ref $SRC sdt_selftest.v tb_sdt_ref.v
run "auto-test : faute injectée bien détectée"       tb_sdt_f -DTB_FAULT -s tb_sdt_ref $SRC sdt_selftest.v tb_sdt_ref.v
run "sommet sdt_top complet (PLL simulées)"          tb_sdt_t -DTB_TOP -s tb_sdt_ref sim_stubs.v $SRC sdt_selftest.v sdt_top.v tb_sdt_ref.v

if [ $RAPIDE = 0 ]; then
    echo "4) Mutants (fautes volontaires dans une copie du contrôleur : le banc doit les détecter ; modèle d'avant le 22/12/2026)"
    python3 mutants.py > build/mutants.log 2>&1
    tail -3 build/mutants.log
    grep -q "MUTANTS NON DETECTES : 0" build/mutants.log && ok "tous les mutants sont détectés" || { ko "au moins un mutant survit"; grep "PASSE" build/mutants.log | head; }
fi

echo
[ $FAIL = 0 ] && echo "TOUT EST OK" || echo "IL Y A DES ECHECS"
exit $FAIL

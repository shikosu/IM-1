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
GFX="gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v gfx/moteur_gfx.v gfx/tri_gfx.v gfx/geo_gfx.v"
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
    grun $tb "-DGLINK_PROG=\"build/gfx_link_prog.hex\"" tb_glink.v im1_ref.v $ES $GFX gfx/verif/sdram_rafale_model.v gfx/verif/gowin_prims_sim.v
done
# tb_top_sansusb : vue de synthèse de la carte CPU (sans hôte USB local ni pll_usb) : moniteur + clavier de la carte E/S
grun tb_top_sansusb "-DIM1_NO_LOCAL_USB" tb_top_sansusb.v tb_system_ref.v $ES im1_ref.v
# --- Étape 2 : la vidéo (rapport 16 §4, §8, §21) ---
# tmds_gfx.v est une copie générée de im1r_tmds_encoder (im1_ref.v) : elle doit être à jour
printf '%-21s ' mk_gfx_copies
out=$(python3 outils/mk_gfx_copies.py --check 2>&1 | tail -1); echo "$out"
case "$out" in OK*) ;; *) status=1 ;; esac
# tb_gmire(720) : mire (bus en reset, bus_clk arrêtée, GFX_DISP = 2) ; tb_gtexte : texte 480p = carte CPU pixel pour
# pixel (dbg et TMDS décodé) ; tb_gtexte720 : texte 720p = modèle Python (lancé d'abord, écrit build/verif/*.hex)
python3 gfx/verif/modele_texte720.py > build/modele_texte720.log 2>&1 || { echo "modele_texte720 ECHEC"; status=1; }
for tb in tb_gmire tb_gmire720 tb_gtexte tb_gtexte720; do
    grun $tb "" tb_gvid.v im1_ref.v $GFX
done
# émulateur : gfx_texte.asm (mire, noir, texte, retour au texte)
printf '%-21s ' test_gfx_texte_emu
out=$(python3 outils/test_gfx_texte_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
# --- Étape 3 : la SDRAM de la carte (rapport 16 §9, §22) ---
# tb_gmodel : le modèle de puce à rafales seul ; tb_gsdram / tb_gsdram54 : pont + cœur + modèle, clk_core 74,25 / 54 MHz
# (matrice des réglages de capture, resets, fenêtre 0xE000, rafraîchissement, latence, réglages piégés)
for tb in tb_gmodel tb_gsdram tb_gsdram54; do
    grun $tb "" tb_gsdram.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX
done
# émulateur : gfx_sdram.asm (carte saine, mauvais réglage de capture, fil DQ collé, ligne d'adresse coupée, carte absente)
printf '%-21s ' test_gfx_sdram_emu
out=$(python3 outils/test_gfx_sdram_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
# --- Étape 4 : l'image F16 (rapport 16 §8.2-8.4, §23) ---
# tb_gimg : 20 cas (×1/×2, centrage, pages, texte par-dessus, reset du bus) ; tb_gdbuf : double tampon sans mélange ;
# tb_gimg480 / tb_gimg720 : vrais formats (720p ×1 pendant que le CPU martèle la fenêtre). Image = modèle, dbg et TMDS.
for tb in tb_gimg tb_gdbuf tb_gimg480 tb_gimg720; do
    grun $tb "" tb_gimg.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX
done
# émulateur : gfx_img.asm (deux images, ×1/×2, échange à chaque image, texte par-dessus, chargement d'un .F16)
printf '%-21s ' test_gfx_img_emu
out=$(python3 outils/test_gfx_img_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
# --- Étape 5 : FIFO de commandes et moteur 2D (rapport 16 §10, §24) ---
# gen_2d.py : 50 listes (cas écrits à la main, aléatoires, liste_aleatoire du modèle) + résultat attendu par deux modèles
# indépendants (gfx_model.Moteur et le modèle du vérificateur) dans build/verif/g2d_* ; numpy obligatoire.
# tb_g2d : listes poussées par le bus avec contrôle de flux GFX_FREE, SDRAM = modèle mot pour mot, GFX_CERR, GFX_PIX ;
# tb_g2dfifo : FIFO pleine (GFX_LOST, GFX_STAT[10]), reset du bus ; tb_g2dswap : SWAP, WAIT_VBL, double tampon ;
# tb_g2d720 / tb_g2d54 : 720p ×1 pendant que le moteur dessine et que le CPU martèle la fenêtre (74,25 / 54 MHz, ≈ 10 min)
python3 gfx/verif/gen_2d.py > build/gen_2d.log 2>&1 || { echo "gen_2d ECHEC (voir build/gen_2d.log)"; status=1; }
for tb in tb_g2d tb_g2dfifo tb_g2dswap tb_g2d720 tb_g2d54; do
    grun $tb "" tb_g2d.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX
done
# exemples/gfx_2d.asm est généré par outils/mk_gfx_2d.py (gabarit outils/gfx_2d.tpl + tables du modèle) : il doit être à jour
printf '%-21s ' mk_gfx_2d
out=$(python3 outils/mk_gfx_2d.py --check 2>&1 | tail -1); echo "$out"
case "$out" in OK*) ;; *) status=1 ;; esac
# émulateur : modèle 2D (cas à la main, listes aléatoires) et gfx_2d.asm en 720p et 480p, carte absente ou en panne
printf '%-21s ' test_gfx_2d_emu
out=$(python3 outils/test_gfx_2d_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
# --- Étape 6 : TRI_2D, Z séparé, plat et Gouraud, rejets (rapport 16 §11, §25) ---
# gen_tri.py écrit les listes et la mémoire attendue (build/verif/gtri_*.hex) ; numpy requis
python3 gfx/verif/gen_tri.py > build/gen_tri.log 2>&1 || { echo "gen_tri ECHEC (voir build/gen_tri.log)"; status=1; }
for tb in tb_gtri_rej tb_gtri_z tb_gtri_maille tb_gtri tb_gtri720 tb_gtri54; do
    grun $tb "" tb_gtri.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX
done
# émulateur : TRI_2D dans le modèle et dans la carte émulée (rejets, voisins sans trou ni doublon, Z, Gouraud, coût)
printf '%-21s ' test_gfx_tri_emu
out=$(python3 outils/test_gfx_tri_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac

# --- Étape 7 : la géométrie 3D, SET_MATRIX / SET_VIEW / VERTEX / TRI (rapport 16 §10.3, §11.1-§11.2, §26) ---
# gen_geo.py écrit les listes et la mémoire attendue (deux calculs indépendants) dans build/verif/ ; numpy requis
python3 gfx/verif/gen_geo.py > build/gen_geo.log 2>&1 || { echo "gen_geo ECHEC (voir build/gen_geo.log)"; status=1; }
for tb in tb_ggeo tb_ggeo_ale tb_ggeo_rst tb_ggeo54; do
    grun $tb "" tb_ggeo.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX
done
printf '%-21s ' mk_gfx_cube
out=$(python3 outils/mk_gfx_cube.py --check 2>&1 | tail -1); echo "$out"
case "$out" in OK*) ;; *) status=1 ;; esac
# émulateur : géométrie (modèle, carte émulée) et démo du cube (gfx_cube.asm)
for t in test_gfx_geo_emu test_gfx_cube_emu; do
    printf '%-21s ' $t
    out=$(python3 outils/$t.py 2>&1 | tail -1); echo "$out"
    case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
done

# --- Étape 8 : modes graphiques hérités, miroir complet, GFX_STAT[7] (rapport 16 §5.4, §8, §27) ---
# gen_her.py assemble la petite machine du CPU (gfx/verif/her_vm.asm) et écrit build/gher/*.hex (programmes, images attendues) ;
# chaque banc = CPU réel + sa puce SDRAM + carte graphique + sa puce : 480p = carte CPU = modèle, 720p = modèle, GFX_STAT[7], miroir, carte absente
python3 gfx/verif/gen_her.py > build/gen_her.log 2>&1 || { echo "gen_her ECHEC (voir build/gen_her.log)"; status=1; }
for p in tb_gherabs:x tb_gherstat:s tb_gher720b:b720 tb_gher720a:a720 tb_gher480a:a480 tb_gher480b:b480; do
    tb=${p%%:*}; tag=${p##*:}
    grun $tb "-DGHER_PROG=\"build/gher/prog_$tag.hex\"" tb_gher.v tb_gvid.v sdram/sdram_model.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX
done
# émulateur : miroir complet, 480p = carte CPU, 720p = modèle, GFX_STAT[7], PLAY et GIF avec la carte, anciens programmes (ffmpeg, mtools, numpy)
printf '%-21s ' test_gfx_herite_emu
out=$(python3 outils/test_gfx_herite_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac

# --- Étape 9 : tramage de Bayer (9a) et textures (9b) (rapport 16 §15) ---
# gen_tex.py : listes, textures et mémoire attendue (calcul indépendant « Mini », comparé au modèle) dans build/verif/gtex_* ; numpy requis
python3 gfx/verif/gen_tex.py > build/gen_tex.log 2>&1 || { echo "gen_tex ECHEC (voir build/gen_tex.log)"; status=1; }
for tb in tb_gtex_bayer tb_gtex_ale tb_gtex tb_gtex720; do
    grun $tb "" tb_gtex.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX
done
printf '%-21s ' mk_gfx_tex
out=$(python3 outils/mk_gfx_tex.py --check 2>&1 | tail -1); echo "$out"
case "$out" in OK*) ;; *) status=1 ;; esac
# émulateur : tramage et textures (modèle, carte émulée), démo du cube texturé (gfx_tex.asm)
for t in test_gfx_tex_emu test_gfx_tex_demo_emu; do
    printf '%-21s ' $t
    out=$(python3 outils/$t.py 2>&1 | tail -1); echo "$out"
    case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
done
# animations .IMA en 65 536 couleurs : gif.asm + anim.asm, images exactes, cadence, double tampon, erreurs (rapport 14 §7 ; ≈ 4 min)
printf '%-21s ' test_anim_emu
out=$(python3 outils/test_anim_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
# --- Étape 11 : carte CPU allégée, CPU_VIDEO = 0 (rapport 16 §16) ---
# chaque banc met côte à côte une carte CPU CPU_VIDEO = 1 (référence) et une CPU_VIDEO = 0 : mêmes VID_FRAME / balayage (et une référence
# indépendante), show_l au même instant, TMDS = 0, lecture d'un attribut = 0 sans blocage (carte absente) ou relue par la carte (card)
python3 outils/im1asm.py gfx/verif/cv0_prog.asm build/cv0_prog.hex > /dev/null
grun tb_cpuvid0_prog "" tb_cpuvid0.v sdram/sdram_model.v im1_ref.v
grun tb_cpuvid0_mon "" tb_cpuvid0.v sdram/sdram_model.v im1_ref.v
grun tb_cpuvid0_card "" tb_cpuvid0.v sdram/sdram_model.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX

# --- Étape 9e : transparence 50 % (SET_STATE[5] des triangles, BLIT p[1]) (rapport 16 §15.4) ---
# gen_transp.py : listes, mémoire initiale et mémoire attendue (calcul indépendant « MiniT », comparé au modèle Moteur(transp=True)) dans build/verif/gtr_* ; numpy requis
# tb_gtransp_ale (listes aléatoires) / tb_gtransp_blit (BLIT p[1]) / tb_gtransp_tri (triangles) ≈ 1 à 3 min chacun ; tb_gtransp720 (720p réel, CPU qui martèle la fenêtre) ≈ 5 min
python3 gfx/verif/gen_transp.py > build/gen_transp.log 2>&1 || { echo "gen_transp ECHEC (voir build/gen_transp.log)"; status=1; }
for tb in tb_gtransp_ale tb_gtransp_blit tb_gtransp_tri tb_gtransp720; do
    grun $tb "" tb_gtransp.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX
done
# émulateur : transparence (modèle, carte émulée, coûts mesurés sur le RTL, 26 défauts injectés)
printf '%-21s ' test_gfx_transp_emu
out=$(python3 outils/test_gfx_transp_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac

# --- Étape 10 : LINE_V (0x1F), deux lignes entre sommets déjà projetés, annoncée par GFX_STAT[12] (rapport 16 §29 ; Irchystem, rapport 04) ---
# gen_glignev.py : listes et résultats attendus par gfx_model.py (C_LINE_V = 0x1F) ; bancs écrits d'après le contrat seul :
# tb_glignev (cas à la main), tb_glignev_ale (listes aléatoires), tb_glignev_rst (reset du bus), tb_glignev54 (clk_core 54 MHz),
# tb_glignev_stat (GFX_STAT[12] et le reste de GFX_STAT)
python3 gfx/verif/gen_glignev.py > build/gen_glignev.log 2>&1 || { echo "gen_glignev ECHEC (voir build/gen_glignev.log)"; status=1; }
for tb in tb_glignev tb_glignev_ale tb_glignev_rst tb_glignev54 tb_glignev_stat; do
    grun $tb "" tb_glignev.v tb_gvid.v gfx/verif/sdram_rafale_model.v im1_ref.v $GFX
done

# émulateur : gfx_diag.asm (tri des anomalies de GFX_CNT : remise à zéro, lecture fausse, saut ; §28.6)
printf '%-21s ' test_gfx_diag_emu
out=$(python3 outils/test_gfx_diag_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac

# émulateur : les démos quand TIMER_MS et GFX_VFRAME passent 0x8000 et 0xFFFF (§28.6)
printf '%-21s ' test_gfx_temps_emu
out=$(python3 outils/test_gfx_temps_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac

# émulateur : gfx_link_test.asm (carte présente, absente, muette, fils collés, paquets mal formés)
printf '%-21s ' test_gfx_link_emu
out=$(python3 outils/test_gfx_link_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac

exit $status

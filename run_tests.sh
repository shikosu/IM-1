#!/bin/sh
# Lance tous les bancs de test de la référence IM-1 (depuis le dossier ref/).
# Prérequis : Icarus Verilog (brew install icarus-verilog).
cd "$(dirname "$0")" || exit 1
mkdir -p build
status=0
run() {   # $1 = module de tête, $2 = fichier du banc
    printf '%-21s ' "$1"
    if ! iverilog -g2005 -DIM1_SIM -s "$1" -o "build/$1" "$2" im1_ref.v 2> "build/$1.log"; then
        echo "ECHEC de compilation (voir build/$1.log)"; status=1; return
    fi
    out=$(vvp -n "build/$1" | tee -a "build/$1.log" | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
}
printf '%-21s ' test_muldiv_emu
out=$(python3 outils/test_muldiv_emu.py 2>&1 | tail -1); echo "$out"   # MUL/DIV : assembleur, emulateur et 2e calcul Python ; ecrit build/md_vectors.hex pour tb_cpu_ref
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_asm_include
out=$(python3 outils/test_asm_include.py 2>&1 | tail -1); echo "$out"   # directive .include de l'assembleur : chemins relatifs, imbrication, erreurs
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_sdram_emu
out=$(python3 outils/test_sdram_emu.py 2>&1 | tail -1); echo "$out"   # SDRAM de l'emulateur : fenetres, banques, durees, extension 0x9000, copie de 1 Mo
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_sdram_prog_emu
out=$(python3 outils/test_sdram_prog_emu.py 2>&1 | tail -1); echo "$out"   # sdram_test.asm : OK sur SDRAM juste, ECHEC sur 4 pannes (bit colle, banque repliee, mot 0x1FFF, registres 10 bits)
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
run tb_cpu_ref    tb_cpu_ref.v
# Nouveau cœur (Irchystem, rapport 03) : tb_cpu_rapide.v + tb_cpu_rapide_gen.vh. Cœur seul, ISA v1.2 comprise :
for tbm in dir alea attente iready mixte isa12 alea12 attente12 mixte12; do
    printf '%-21s ' "tb_cpu_rapide_$tbm"
    if ! iverilog -g2005 -DIM1_SIM -s "tb_cpu_rapide_$tbm" -o "build/tb_cpu_rapide_$tbm" tb_cpu_rapide.v im1_ref.v 2> "build/tb_cpu_rapide_$tbm.log"; then
        echo "ECHEC de compilation (voir build/tb_cpu_rapide_$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/tb_cpu_rapide_$tbm" | tee -a "build/tb_cpu_rapide_$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1); echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
# Nouveau cœur dans im1r_core avec la puce SDRAM : deux écritures de suite, code et données en SDRAM, cache de données
for tbm in sw2 sw2_es sdram_hit sdram_conf sdram_noconf sdram_bank sdram_ecr sdram_refresh sdram_alea1 sdram_alea2 sdram_alea3 dcache_hit dcache_hit_x dcache_coh dcache_coh_x dcache_bank dcache_code dcache_code_x dcache_alea1 dcache_alea2 dcache_alea_x; do
    printf '%-21s ' "tb_cpu_rapide_$tbm"
    if ! iverilog -g2005 -DIM1_SIM -s "tb_cpu_rapide_$tbm" -o "build/tb_cpu_rapide_$tbm" tb_cpu_rapide.v im1_ref.v sdram/sdram_model.v es/es_ref.v es/usb_host_es.v es/audio_es.v 2> "build/tb_cpu_rapide_$tbm.log"; then
        echo "ECHEC de compilation (voir build/tb_cpu_rapide_$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/tb_cpu_rapide_$tbm" | tee -a "build/tb_cpu_rapide_$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1); echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
# Les mêmes bancs sur l'ANCIEN cœur : durées d'avant, codes de l'ISA v1.2 = HALT, deux écritures de suite
for tbm in dir alea attente isa12 alea12 attente12 sw2 sw2_es; do
    printf '%-21s ' "tb_cpu_rapide_${tbm}_old"
    case $tbm in sw2*) d=-DSYS_ANCIEN; f="sdram/sdram_model.v es/es_ref.v es/usb_host_es.v es/audio_es.v" ;; *) d=-DCPU_OLD; f="" ;; esac
    if ! iverilog -g2005 -DIM1_SIM $d -s "tb_cpu_rapide_$tbm" -o "build/tb_cpu_rapide_${tbm}_old" tb_cpu_rapide.v im1_ref.v $f 2> "build/tb_cpu_rapide_${tbm}_old.log"; then
        echo "ECHEC de compilation (voir build/tb_cpu_rapide_${tbm}_old.log)"; status=1; continue
    fi
    out=$(vvp -n "build/tb_cpu_rapide_${tbm}_old" | tee -a "build/tb_cpu_rapide_${tbm}_old.log" | grep -E '^(OK|ECHEC)' | tail -1); echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
# Nouveau cœur + cache de données, vidéo 4 bits en service (CPU_VIDEO = 1) : écritures en SDRAM en file pendant la lecture d'une ligne
# vidéo, relues tout de suite puis à la fin, puce relue par le banc (exemples/dcache_sim.asm ; _x = réglage de lecture de la carte)
python3 outils/im1asm.py exemples/dcache_sim.asm build/dcache_prog.hex > /dev/null
for tbm in tb_dc_video tb_dc_video_x; do
    printf '%-21s ' "$tbm"
    if ! iverilog -g2005 -DIM1_SIM -s "$tbm" -o "build/$tbm" tb_dc_video.v sdram/sdram_model.v im1_ref.v 2> "build/$tbm.log"; then
        echo "ECHEC de compilation (voir build/$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/$tbm" | tee -a "build/$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1); echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
# Nouveau cœur, écritures des BSRAM (Irchystem, correctif 3 du 22/12/2026, « as suivre.s » faux sur la carte) : boucle de
# tassement de cherche() d'AS mot pour mot, pile en rangée haute puis basse ; chaque écriture à adresse et donnée tenues depuis
# le front d'avant, jamais deux de suite ; LW juste derrière SW ; code qui se modifie (exemples/tassement_sim.asm ; _v0 = vid0)
python3 outils/im1asm.py exemples/tassement_sim.asm build/tassement_prog.hex > /dev/null
for tbm in tb_tassement tb_tassement_v0; do
    printf '%-21s ' "$tbm"
    if ! iverilog -g2005 -DIM1_SIM -s "$tbm" -o "build/$tbm" tb_tassement.v sdram/sdram_model.v im1_ref.v 2> "build/$tbm.log"; then
        echo "ECHEC de compilation (voir build/$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/$tbm" | tee -a "build/$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1); echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
run tb_gfx_ref    tb_av_ref.v          # mode graphique 256x192 : image decodee pixel par pixel, VID_FRAME (rapport 09)
run tb_gfx_fb4_ref tb_av_ref.v         # image 4 bits par pixel 256x144 lue en SDRAM (recuperateur de lignes, controleur factice occupe 25 %), 3 images, bascule FB_SHOW (rapport 12)
run tb_gfx_attr_ref tb_av_ref.v        # mode graphique avec couleur par case 8x8 : image decodee pixel par pixel (rapport 11)
run tb_audio_ref  tb_av_ref.v          # son : trame I2S decodee, fs 15 750 Hz, FIFO, volume, PA_EN (rapport 09)
printf '%-21s ' test_av_prog
out=$(python3 outils/test_av_prog.py 2>&1 | tail -1); echo "$out"   # programme graphique + son dans l'emulateur ; ecrit build/av_prog.hex
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
run tb_core_av_ref tb_av_ref.v         # le meme programme execute par le vrai CPU (im1r_core) : ecran, registres, I2S (environ 1 min)
printf '%-21s ' tb_core_fb4_ref   # IM-1 complet + puce SDRAM : le CPU ecrit 2 images 4 bits en SDRAM, la video les lit ; bascule FB_SHOW sans dechirure (rapport 12 ; environ 4 min)
if ! iverilog -g2005 -DIM1_SIM -s tb_core_fb4_ref -o build/tb_core_fb4_ref tb_fb4_sys.v sdram/sdram_model.v im1_ref.v 2> build/tb_core_fb4_ref.log; then
    echo "ECHEC de compilation (voir build/tb_core_fb4_ref.log)"; status=1
else
    out=$(vvp -n build/tb_core_fb4_ref | tee -a build/tb_core_fb4_ref.log | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
fi
run tb_core_pal_ref tb_av_ref.v       # le vrai CPU programme la palette (0xF016/0xF017, VID_MODE bit 3) : relectures, repli de PAL_ADDR, couleurs a l'ecran (rapport 12 v3)
run tb_core_attr_ref tb_av_ref.v      # le vrai CPU ecrit les attributs de couleur par case (rapport 11)
run tb_sdword_ref tb_av_ref.v          # lecture de la carte par mots (SD_WORD, SD_WLAST) contre un esclave SPI de test
run tb_tmds_ref   tb_system_ref.v
run tb_uart_ref   tb_system_ref.v
run tb_video_ref  tb_system_ref.v
run tb_usb_ref    tb_system_ref.v
run tb_top_ref    tb_system_ref.v
run tb_top_kbd    tb_system_ref.v      # sommet complet + faux clavier USB (LED_MODE 3)
run tb_top_noise  tb_system_ref.v      # idem avec des parasites sur D+ (filtre de la ligne J)
run tb_top_health tb_system_ref.v      # reglages par defaut (LED_MODE 4) : 6 LEDs allumees quand tout va bien ; WS2812 eteinte (pixel noir en boucle)
run tb_top_health_es tb_system_ref.v   # reglages par defaut de l'etape 4, sans carte E/S : LEDs 0-4 allumees, LED 5 eteinte, hote USB local au repos
run tb_leds_sante tb_system_ref.v      # LED_MODE 4 au niveau du coeur : 111111, prise de main par W F030, retour apres reset
run tb_monitor_uart_ref tb_system_ref.v # console UART du moniteur de mise en route
run tb_sd_ref     tb_system_ref.v      # carte microSD : init, S, L, erreurs
rm -f build/sd.img; python3 outils/im1sd.py put build/sd.img 3 exemples/hello.asm > /dev/null
run tb_sd_img_ref tb_system_ref.v      # image fabriquee par l'outil Mac (im1sd.py) -> L -> G
python3 outils/im1send.py exemples/hello.asm --words-out build/hello_words.hex > /dev/null
python3 outils/im1send.py exemples/alpha.asm --words-out build/alpha_words.hex > /dev/null
run tb_send_ref   tb_system_ref.v      # envoi d'un programme par l'UART (comme im1send.py) -> G
sed 's/^\.equ DELAI,   120/.equ DELAI,   2/' exemples/arcenciel.asm > build/arcenciel_fast.asm
python3 outils/im1send.py build/arcenciel_fast.asm --words-out build/rainbow_words.hex > /dev/null
run tb_rainbow_ref tb_rainbow_ref.v    # arcenciel.asm (delai 2 ms) envoye par UART : couleurs defilantes (environ 1 min 30)
printf '%-21s ' test_im1send
out=$(python3 outils/test_im1send.py | tail -1); echo "$out"   # im1send.py contre un faux moniteur (pty)
case "$out" in OK*) ;; *) status=1 ;; esac
python3 outils/mk_monitor_uart.py > build/mk_monitor.log || { echo "ECHEC : generation du moniteur (build/mk_monitor.log)"; status=1; }
python3 outils/mk_monitor_ext.py >> build/mk_monitor.log || { echo "ECHEC : generation de l'extension du moniteur (build/mk_monitor.log)"; status=1; }   # monitor_ext.hex (ROM 0x9000, phase M6) : apres mk_monitor_uart.py
printf '%-21s ' test_stream_emu
out=$(python3 outils/test_stream_emu.py 2>&1 | tail -1); echo "$out"   # M6 : API fichiers en flux (ops 6 a 10), copie de 100 Ko carte -> SDRAM -> fichier + fsck.fat, commandes BK et MT (sans mtools : outils/fat_img.py)
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
for sc in flat1 mbr8 far frag full run; do   # systeme de fichiers FAT32 du moniteur (emulateur Python + fsck.fat/mtools)
    printf '%-21s ' "fat32_$sc"
    out=$(python3 outils/test_fs_emu.py $sc 2>&1 | tail -1)   # derniere ligne « echecs : 0 » (un script qui plante n'est plus compte comme juste)
    [ "$out" = "echecs : 0" ] && echo "OK" || { echo "ECHEC ($out)"; status=1; }
done
printf '%-21s ' test_readline_emu
out=$(python3 outils/test_readline_emu.py 2>&1 | tail -1); echo "$out"   # edition de la ligne de commande : curseur, insertion, historique, flèches USB et terminal
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_vi_emu
out=$(python3 outils/test_vi_emu.py 2>&1 | tail -1); echo "$out"   # editeur vi : commandes, sauvegarde, terminal = HDMI
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_play_emu
out=$(python3 outils/test_play_emu.py 2>&1 | tail -1); echo "$out"   # lecteur video PLAY.IMX : images, cadence, course avec le balayage, palette programmable, double tampon (+ film sans son, film de bruit = pire cas), son, fragmentation, touche, erreurs (ffmpeg, mtools)
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_mkimv
out=$(python3 outils/test_mkimv.py 2>&1 | tail -1); echo "$out"   # mkimv.py : memoire independante de la duree, progression, annulation, palette imposee (ffmpeg)
case "$out" in "echecs : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_im1convert
out=$(python3 outils/test_im1convert.py 2>/dev/null | tail -1); echo "$out"   # moteur de l'appli IM-1 Convert : memes fichiers que les outils, apercu = fichier, annulation, erreurs (ffmpeg, Pillow)
case "$out" in "echecs : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_im1convert3
out=$(python3 outils/test_im1convert3.py 2>/dev/null | tail -1); echo "$out"   # IM-1 Convert en 640 x 360 (IMV3, pour Irchystem) : decodeur independant, cadence, son, copie (ffmpeg, Pillow)
case "$out" in "echecs : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_tone_emu
out=$(python3 outils/test_tone_emu.py 2>&1 | tail -1); echo "$out"   # tone.asm : note pure 492 Hz sans trou, une touche = arret
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
# Irchystem (rapport 01 de ce depot-la) : souris, etat des touches, fenetre sur le Mac, programme de demonstration
printf '%-21s ' test_souris_emu
out=$(python3 outils/test_souris_emu.py 2>&1 | tail -1); echo "$out"   # registres 0xF003-0xF00F, USB_PORTS[5], souris() et touche()
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_souris_asm_emu
out=$(python3 outils/test_souris_asm_emu.py 2>&1 | tail -1); echo "$out"   # souris.asm : 48 images 1280 x 720 comparees au pixel pres
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_fenetre_emu
out=$(python3 outils/test_fenetre_emu.py 2>&1 | tail -1); echo "$out"   # fenetre du Mac : touches, conversion Swift, souris.asm par script (demande swiftc)
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_gfx_ligne_v_emu
out=$(python3 outils/test_gfx_ligne_v_emu.py 2>&1 | tail -1); echo "$out"   # LINE_V (0x17, rapport 04 d'Irchystem) : modele, carte, GFX_STAT[11], mutants (environ 1 min)
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_gfx_fil_emu
out=$(python3 outils/test_gfx_fil_emu.py 2>&1 | tail -1); echo "$out"   # gfx_fil.asm : cube et grille en fil de fer, ecran = image reconstruite independamment
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_rapide_emu
out=$(python3 outils/test_rapide_emu.py 2>&1 | tail -1); echo "$out"   # coeur d'emulateur en C contre im1emu.py : ~1700 programmes aleatoires, moniteur, cube, gfx_2d, souris (5 a 25 min)
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_board_programs
out=$(python3 outils/test_board_programs_emu.py 2>&1 | tail -1); echo "$out"   # programmes de test pour la carte : muldiv.asm (et panne detectee), couleurs.asm, clavier.asm
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_im1send_sd
out=$(python3 outils/test_im1send_sd.py 2>&1 | tail -1); echo "$out"   # im1send.py --sd : ecrit le programme sur la carte FAT32
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_cube_emu
out=$(python3 outils/test_cube_emu.py 2>&1 | tail -1); echo "$out"   # cube.asm : image = modele Python en virgule fixe
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
printf '%-21s ' test_cube_mv_emu
out=$(python3 outils/test_cube_mv_emu.py 2>&1 | tail -1); echo "$out"   # cube_mv.asm : 3 axes, vitesses, touches UART et USB
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
sh gfx/run_gfx_tests.sh || status=1   # carte graphique (rapport 16) : bancs tb_glink*, tb_top_sansusb, emulateur ; mutants a part : python3 gfx/mutants.py
python3 outils/gen_sdram_test.py --start 509 --nb 3 --nw 512 -o build/sdram_test_rtl.asm > /dev/null
python3 outils/im1send.py build/sdram_test_rtl.asm --words-out build/sdram_test_rtl_words.hex > /dev/null
for tbm in tb_sdram_ok tb_sdram_fault; do   # IM-1 complet (im1r_core) + modele de la puce SDRAM (sdram/sdram_model.v) : sdram_test.asm par les fenetres (environ 30 s chacun)
    printf '%-21s ' "$tbm"
    if ! iverilog -g2005 -DIM1_SIM -s "$tbm" -o "build/$tbm" tb_sdram_sys.v sdram/sdram_model.v im1_ref.v 2> "build/$tbm.log"; then
        echo "ECHEC de compilation (voir build/$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/$tbm" | tee -a "build/$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
python3 outils/im1asm.py exemples/link_sim.asm build/link_prog.hex > /dev/null
sed -e 's/^\.equ NOUT,   16 /.equ NOUT,   2  /' -e 's/^\.equ NIN,    0  /.equ NIN,    200/' exemples/link_test.asm > build/link_test_rtl.asm
python3 outils/im1send.py build/link_test_rtl.asm --words-out build/link_test_rtl_words.hex > /dev/null
# carte E/S (rapport 15) : pont + esclave avec retards des fils ; CPU complet avec et sans la carte ;
# tb_link_prog* : moniteur + link_test.asm raccourci, liaison juste (environ 40 s) puis fil AD[3] coupe (environ 3 min)
python3 outils/im1asm.py exemples/uart_sim.asm build/uart_prog.hex > /dev/null
python3 outils/im1send.py exemples/hello.asm --words-out build/hello_words.hex > /dev/null
# etape 2 (rapport 15) : l'UART est sur la carte E/S. tb_uart_sys* : programme direct (retrait d'un octet par lecture, emission) ;
# tb_uart_mon : le moniteur pilote par l'UART de la carte E/S comme im1send.py (120 mots + hello, echo exact ; quelques minutes) ;
# tb_uart_mon_absent : sans carte, invite affichee puis curseur immobile ; tb_uart_mon_nozero : controle negatif (sans REMOTE_SAFE il bouge)
printf '%-21s ' mk_es_usb
out=$(python3 outils/mk_es_usb.py --check | tail -1); echo "$out"   # es/usb_kbd_es.v (hote USB low-speed de l etape 3, plus utilise depuis l etape 5) = copie a jour de im1_ref.v
case "$out" in OK*) ;; *) status=1 ;; esac
printf '%-21s ' mk_es_audio
out=$(python3 outils/mk_es_audio.py --check | tail -1); echo "$out"   # es/audio_es.v (FIFO + I2S de la carte E/S) = copie a jour de im1_ref.v
case "$out" in OK*) ;; *) status=1 ;; esac
for tbm in tb_link tb_link_sys tb_link_absent tb_link_prog tb_link_prog_fault tb_uart_sys tb_uart_sys_absent tb_uart_mon_absent tb_uart_mon_absent3 tb_uart_mon_nozero tb_uart_mon; do
    printf '%-21s ' "$tbm"
    if ! iverilog -g2005 -DIM1_SIM -s "$tbm" -o "build/$tbm" tb_link.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v 2> "build/$tbm.log"; then
        echo "ECHEC de compilation (voir build/$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/$tbm" | tee -a "build/$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
# etape 3 (rapport 15) : le clavier USB est branche sur la carte E/S (REMOTE_MASK = 0219, REMOTE_SAFE = 0011).
# tb_kbd_sys : kbd_sim.asm, faux clavier sur les broches USB de la carte E/S (enumeration, FIFO, debordement, LEDs) ;
# tb_kbd_sys_absent : sans carte, tout lit 0 ; tb_kbd_sys_nosafe : controle negatif (sans le bit clavier de REMOTE_SAFE : FFFF) ;
# tb_kbd_mon : le moniteur tape au clavier de la carte E/S, echo par l'UART de la carte E/S (tb_uart_mon_absent3 est dans la boucle ci-dessus)
python3 outils/im1asm.py exemples/kbd_sim.asm build/kbd_prog.hex > /dev/null
for tbm in tb_kbd_sys tb_kbd_sys_led3 tb_kbd_sys_absent tb_kbd_sys_nosafe tb_kbd_mon; do
    printf '%-21s ' "$tbm"
    if ! iverilog -g2005 -DIM1_SIM -s "$tbm" -o "build/$tbm" tb_kbd.v tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v 2> "build/$tbm.log"; then
        echo "ECHEC de compilation (voir build/$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/$tbm" | tee -a "build/$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
# etape 4 (rapport 15) : le son est sur la carte E/S (REMOTE_MASK = 0299, REMOTE_SAFE = 0091).
# tb_aud_sys : aud_sim.asm (registres, lecture de 64 mots, flux continu de 1 400 mots comme play.asm), sortie I2S de la carte E/S relue par un
# recepteur independant (echantillons justes, trames espacees de 1 600 cycles exactement, BCLK intact, pa_en juste ; environ 3 min) ;
# tb_aud_sys_absent : sans carte, tout lit 0 ; tb_aud_sys_nosafe : controle negatif (sans le bit du son de REMOTE_SAFE : FFFF, le programme se bloque)
python3 outils/im1asm.py exemples/aud_sim.asm build/aud_prog.hex > /dev/null
for tbm in tb_aud_sys tb_aud_sys_absent tb_aud_sys_nosafe; do
    printf '%-21s ' "$tbm"
    if ! iverilog -g2005 -DIM1_SIM -s "$tbm" -o "build/$tbm" tb_aud.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v 2> "build/$tbm.log"; then
        echo "ECHEC de compilation (voir build/$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/$tbm" | tee -a "build/$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
# etape 5 (rapport 15) : DEUX ports USB sur la carte E/S, low-speed ET full-speed, n'importe quel appareil sur n'importe quel port (REMOTE_MASK = 0399, REMOTE_SAFE = 0191).
# tb_usb5_* : usb_sim.asm recopie USB_PORTS (0xF080), KBD_STATUS et les evenements clavier en RAM ; faux appareils (tb_system_ref.v : low/full-speed, clavier, cle classe 8/6/0x50,
# imprimante) sur les deux ports : mix = clavier LS + cle FS (1B15) ; fskbd = clavier FS seul (1700) ; 2kbd / 2cle = un seul clavier / une seule cle geres (arbitre) ;
# cle8 = EP0 de 8 octets (descripteur en 3 paquets) + appareil inconnu ; plug = debranchements / rebranchements ; none = rien (0000) ;
# skewp / skewm = horloges des appareils a +/- 0,25 % ; SOF full-speed (CRC5, numeros consecutifs) et keep-alive low-speed verifies. Environ 15 s chacun
python3 outils/im1asm.py exemples/usb_sim.asm build/usb_prog.hex > /dev/null
for tbm in tb_usb5_mix tb_usb5_fskbd tb_usb5_2kbd tb_usb5_cle8 tb_usb5_2cle tb_usb5_plug tb_usb5_none tb_usb5_skewp tb_usb5_skewm; do
    printf '%-21s ' "$tbm"
    if ! iverilog -g2005 -DIM1_SIM -s "$tbm" -o "build/$tbm" tb_usb5.v tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v 2> "build/$tbm.log"; then
        echo "ECHEC de compilation (voir build/$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/$tbm" | tee -a "build/$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
# Irchystem etape 1 (rapport 01) : souris USB et etat des touches de la carte E/S (SOU_ETAT 0xF003, SOU_X/Y, TOUCHES 0xF008..0xF00F, bit [5] de USB_PORTS).
# souris_sim.asm recopie les registres en RAM ; faux appareils ecrits a part (tb_souris.v : souris_dev + fake_keyboard de tb_system_ref.v). Durees simulees de 1 a 45 ms, 10 a 100 s chacun.
python3 outils/im1asm.py exemples/souris_sim.asm build/souris_prog.hex > /dev/null
for tbm in tb_souris_ls1 tb_souris_fs1 tb_souris_ls2 tb_souris_fs2 tb_souris_cfg2 tb_souris_cfg2ls tb_souris_stall tb_souris_stall2 tb_souris_hid0 tb_souris_depl tb_souris_depl_ls tb_souris_bout tb_souris_dup tb_souris_dup_fs tb_souris_mol tb_souris_mol_ls tb_souris_mixa tb_souris_mixb tb_souris_mixc tb_souris_mixd tb_souris_2sou tb_souris_plug tb_souris_touches tb_souris_touches_fs tb_souris_reset tb_souris_absent tb_souris_modele tb_souris_modele_kbd tb_souris_modele_kbdfs; do
    printf '%-21s ' "$tbm"
    if ! iverilog -g2005 -DIM1_SIM -s "$tbm" -o "build/$tbm" tb_souris.v tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v 2> "build/$tbm.log"; then
        echo "ECHEC de compilation (voir build/$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/$tbm" | tee -a "build/$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
# etape 6 (rapport 15) : lecture de secteurs d'une cle USB (protocole BOT + commandes SCSI TEST UNIT READY / REQUEST SENSE / READ CAPACITY / READ(10)).
# tb_usb6u (SCEN 0 a 8) : l'hote USB de la carte E/S seul, face a une cle simulee (tb_system_ref.v, KIND 1) : paquets bulk de 64 / 16 / 8 octets (CBW en plusieurs morceaux),
# NAK, cle « pas prete », ACK perdu (doublon), CSW d'etat 1 (code 5 + sense key), STALL (re-enumeration), CSW faux, blocs de 2048 octets (refusee), cle debranchee en pleine lecture.
# tb_usb6_* : systeme complet, le CPU lit des secteurs par les registres DSK_* (exemples/usb_disk.asm) : a = cle port 1, b = cle port 2 + clavier port 1, c = pas de cle,
# d = cle debranchee en pleine lecture, e = bulk de 8 octets.
python3 outils/im1asm.py exemples/usb_disk.asm build/disk_prog.hex > /dev/null
for sc in 0 1 2 3 4 5 6 7 8; do
    bm=64; [ $sc = 1 ] && bm=8; [ $sc = 2 ] && bm=16
    tbm="tb_usb6u_s$sc"
    printf '%-21s ' "$tbm"
    if ! iverilog -g2005 -DIM1_SIM -Ptb_usb6u.SCEN=$sc -Ptb_usb6u.BM=$bm -s tb_usb6u -o "build/$tbm" tb_usb6u.v tb_system_ref.v im1_ref.v es/usb_host_es.v 2> "build/$tbm.log"; then
        echo "ECHEC de compilation (voir build/$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/$tbm" | tee -a "build/$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
for tbm in tb_usb6_a tb_usb6_b tb_usb6_c tb_usb6_d tb_usb6_e; do
    printf '%-21s ' "$tbm"
    if ! iverilog -g2005 -DIM1_SIM -s "$tbm" -o "build/$tbm" tb_usb6.v tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v 2> "build/$tbm.log"; then
        echo "ECHEC de compilation (voir build/$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/$tbm" | tee -a "build/$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
# etape 7 (rapport 15 §19) : lire une cle FAT32 et copier ses fichiers sur la SD. exemples/usb.asm et exemples/usb_fat_sim.asm sont GENERES par outils/mk_usb.py
# (outils/usb_main.asm + usb_drv.asm + le code FAT32 du moniteur outils/fs_fragment.asm) : on verifie qu'ils sont a jour.
# test_usb_emu : usb.asm dans l'emulateur (cle emulee DiskKey sur les registres DSK_*, SD emulee du moniteur) : ls, cp /usb/X /sd/Y avec verification, tailles limites,
#                clusters de 512 / 4096 / 16384 octets, fichier fragmente, noms longs, erreurs (absent, dossier, cle absente, secteur en erreur, cle retiree), fsck.fat de la SD.
# tb_usb7 : le code FAT32 reel sur le CPU RTL + la carte E/S RTL + la cle simulee qui sert une IMAGE FAT32 (build/usb7.img, outils/mk_usb7.py) : montage, racine, A.BIN, FRAG.BIN.
printf '%-21s ' mk_usb
out=$(python3 outils/mk_usb.py --check | tr '\n' ' '); echo "$out"
case "$out" in *PAS*) status=1 ;; esac
printf '%-21s ' test_usb_emu
out=$(python3 outils/test_usb_emu.py 2>&1 | tail -1); echo "$out"
case "$out" in "ECHECS : 0") ;; *) status=1 ;; esac
python3 outils/im1asm.py exemples/usb_fat_sim.asm build/usb_fat_sim.hex > /dev/null
python3 outils/mk_usb7.py > /dev/null
printf '%-21s ' tb_usb7
if ! iverilog -g2005 -DIM1_SIM -s tb_usb7 -o build/tb_usb7 tb_usb7.v tb_usb6.v tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v 2> build/tb_usb7.log; then
    echo "ECHEC de compilation (voir build/tb_usb7.log)"; status=1
else
    out=$(vvp -n build/tb_usb7 | tee -a build/tb_usb7.log | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
fi
# etape 8 (rapport 15 §20) : ECRITURE sur la cle (WRITE(10) + mise a jour de la FAT32 de la cle) ; exemples/usb_fat_wsim.asm est genere par mk_usb.py comme les autres.
# tb_usb8u (SCEN 0 a 10) : l'hote USB de la carte E/S seul qui ECRIT des secteurs sur la cle simulee (image) : paquets de 64 / 8 / 16 octets, NAK sur les donnees, ACK perdu (doublon),
# cle protegee en ecriture (code 5, sense 7), STALL (re-enumeration), erreur de media (sense 3), cle debranchee en pleine ecriture ; dernier ACK perdu
# (paquets de 32 octets), rebranchement sans ecriture rejouee, NAK sans fin (delai, code 9) ; les secteurs voisins restent intacts.
# tb_usb8 : le code FAT32 reel d'ecriture sur le CPU RTL + la carte E/S RTL + la cle simulee : cree NEW.BIN (5001 octets), refuse un nom existant, relit tout ;
# puis mk_usb8.py --verifie : fsck.fat + mtools sur l'image de la cle (aucun secteur du MBR modifie).
for sc in 0 1 2 3 4 5 6 7 8 9 10; do
    bm=64; [ $sc = 1 ] && bm=8; [ $sc = 2 ] && bm=16; [ $sc = 8 ] && bm=32
    tbm="tb_usb8u_s$sc"
    python3 outils/mk_usb8u.py > /dev/null
    printf '%-21s ' "$tbm"
    if ! iverilog -g2005 -DIM1_SIM -Ptb_usb8u.SCEN=$sc -Ptb_usb8u.BM=$bm -s tb_usb8u -o "build/$tbm" tb_usb8u.v tb_system_ref.v im1_ref.v es/usb_host_es.v 2> "build/$tbm.log"; then
        echo "ECHEC de compilation (voir build/$tbm.log)"; status=1; continue
    fi
    out=$(vvp -n "build/$tbm" | tee -a "build/$tbm.log" | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
done
python3 outils/im1asm.py exemples/usb_fat_wsim.asm build/usb_fat_wsim.hex > /dev/null
python3 outils/mk_usb8.py > /dev/null
printf '%-21s ' tb_usb8
if ! iverilog -g2005 -DIM1_SIM -s tb_usb8 -o build/tb_usb8 tb_usb8.v tb_usb6.v tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v 2> build/tb_usb8.log; then
    echo "ECHEC de compilation (voir build/tb_usb8.log)"; status=1
else
    out=$(vvp -n build/tb_usb8 | tee -a build/tb_usb8.log | grep -E '^(OK|ECHEC)' | tail -1)
    echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
    printf '%-21s ' tb_usb8_fsck
    out=$(python3 outils/mk_usb8.py --verifie | tail -1); echo "$out"
    case "$out" in OK*) ;; *) status=1 ;; esac
fi
run tb_system_ref tb_system_ref.v      # le plus long (environ 1 minute)
[ $status -eq 0 ] && echo "Tous les tests passent." || echo "Au moins un test a echoue."
exit $status

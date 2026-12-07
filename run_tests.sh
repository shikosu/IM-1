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
    out=$(python3 outils/test_fs_emu.py $sc 2>&1 | grep -c '^ECHEC')
    [ "$out" = "0" ] && echo "OK" || { echo "ECHEC ($out)"; status=1; }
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
printf '%-21s ' test_tone_emu
out=$(python3 outils/test_tone_emu.py 2>&1 | tail -1); echo "$out"   # tone.asm : note pure 492 Hz sans trou, une touche = arret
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
run tb_system_ref tb_system_ref.v      # le plus long (environ 1 minute)
[ $status -eq 0 ] && echo "Tous les tests passent." || echo "Au moins un test a echoue."
exit $status

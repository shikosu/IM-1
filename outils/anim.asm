; =============================================================================
;  anim.asm — animations en 65 536 couleurs sur la carte graphique : la 2e moitié de GIF.IMX (fichiers « IMA2 », outils/mkanim.py)
;
;  Fragment inclus par exemples/gif.asm, qui a déjà ouvert le fichier, lu l'en-tête (HDR) et vérifié le nombre d'images et les durées.
;
;  Le CPU ne touche à AUCUN pixel pendant la lecture : il recopie des listes de commandes toutes prêtes vers la carte graphique.
;    1. Chargement : la réserve de blocs va dans la SDRAM de la carte graphique (fenêtre 0xE000), les listes dans celle du CPU.
;    2. Image k : la liste k (BLIT depuis la réserve, FILL_RECT) change seulement ce qui a changé depuis l'image k - 1.
;       Modes 0 et 1 (1280 × 720, 640 × 360) : 2 images affichables. La cachée contient l'image k - 2 : on joue les listes k - 1 et k.
;       Mode 2 (320 × 180) : 1 image de travail, recopiée en 15 textures de 64 × 64 puis agrandie dans une de 3 images affichables.
;    3. Attendre que le moteur ait fini, puis le balayage prévu, et changer DISP_BASE_H : la carte bascule à son blanking.
;
;  SDRAM de la carte graphique (adresses A16) :
;    mode 0 : images 0x000000, 0x0F0000 ;                réserve 0x1D1000 (446 bandes de 5 120 mots)
;    mode 1 : images 0x000000, 0x040000 ;                réserve 0x079000 (722 bandes)
;    mode 2 : images 0x000000, 0x040000, 0x080000 ; textures 0x0C0000 ; travail 0x0D0000 ; réserve 0x0DF000 (640 bandes)
;
;  Sous Irchystem (irch_p ≠ 0 ; son rapport 09 §10.2), les pages 0x1C2 (ses polices, puis ses fenêtres) à irch_p - 1 sont à garder :
;    - la réserve va là où elle en recouvre le moins : à la place ci-dessus, ou tout en haut de la mémoire ;
;    - les pages recouvertes quand même (mode 0 : aussi par l'image 1, pages 0x1C2 à 0x1D0) sont copiées dans les banques du CPU qui
;      suivent les listes, avant le chargement, et remises par a_rend, que « done » appelle toujours (touche ou erreur).
; =============================================================================
.equ GFX,    0xF0A0           ; +1 GFX_STAT, +2 GFX_FREE, +3 GFX_CMD, +8 GWIN_BANK, +9 GFX_DISP, +10/11 DISP_BASE, +12/13 DISP_W/H
.equ GCMD,   0xF0A3
.equ GWIN,   0xE000
.equ TAB,    0x5000           ; mode 2 : les 735 mots de commandes de l'agrandissement
.equ TABN,   735

.equ CRED,   -1               ; places libres dans la FIFO de commandes (au moins)
.equ X0,     -2
.equ Y0,     -3
.equ CNT,    -4
.equ MODE,   -5
.equ BK,     -6               ; numéro de l'image affichable cachée
.equ PB,     -7               ; prochain mot des listes : banque, adresse (0xA000 à 0xBFFF)
.equ PA,     -8
.equ LB,     -9               ; début de la liste de l'image précédente
.equ LA,     -10
.equ SB,     -11              ; début de la liste de l'image 0
.equ SA,     -12
.equ LREG,   -13              ; chargement : registre de banque, début et fin de la fenêtre, page
.equ LWIN,   -14
.equ LEND,   -15
.equ LPG,    -16
.equ RES,    -17              ; réserve : 1re page, nombre de pages
.equ RESN,   -18
.equ SVB,    -19              ; pages gardées : 1re banque de leur copie, leur nombre
.equ SVN,    -20
.equ PGM,    -21              ; a_pages : ce qu'il faut faire, page, pages recouvertes déjà vues
.equ PGN,    -22
.equ PGC,    -23
.equ ATB,    14               ; ligne de a_tab du mode (mêmes places que CSRC, CDST, CPH, SEGE, qui ne servent qu'aux anciens .IMA)
.equ ACNT,   24
.equ ACHK,   25
.equ APT,    26

.equ P_IRCH, 0x1C2            ; 1re page à garder (Irchystem)
.equ P_FIN,  0x400            ; fin de la mémoire de la carte
.equ E_GFX,  0x2009           ; pas de carte graphique

a_tab:  ; bandes au plus, 1re page de la réserve, pas des images >> 16, nombre d'images, GFX_DISP, DISP_W, DISP_H, cible W, H
        .word 446, 0x1D1, 0x0F, 2, 1, 1280, 720, 1280, 720
        .word 722, 0x079, 0x04, 2, 5,  640, 360,  640, 360
        .word 640, 0x0DF, 0x04, 3, 5,  640, 360,  320, 184

a2:     LI   R2, LINKST           ; ---- la carte graphique est-elle là ? ----
        LW   R1, 0(R2)
        LLI  R2, 4
        AND  R1, R1, R2
        BNE  a_gx
        LI   R1, E_GFX
a_err:  SW   R1, ERR(R4)
        JAL  done
a_hdr:  JAL  e_hdr
a_gx:   LI   R3, HDR
        LW   R1, 2(R3)
        BNEI R1, 1, R2, a_hdr
        LW   R1, 7(R3)
        BGEUI R1, 3, R2, a_hdr
        SW   R1, MODE(R4)
        LLI  R2, 9
        MUL  R1, R1, R2
        LI   R2, a_tab
        ADD  R2, R2, R1
        SW   R2, ATB(R4)
        LW   R1, 9(R3)            ; bandes de la réserve ≤ place
        LW   R2, 0(R2)
        CMP  R2, R1
        BLTU a_hdr
        LW   R2, 10(R3)           ; listes : 1 à 3 776 paquets
        TST  R2
        BEQ  a_hdr
        LI   R7, 3777
        CMP  R2, R7
        BGEU a_hdr
        ; ---- taille : 512 + 2 048 × (5 × bandes + listes) octets ----
        LLI  R7, 5
        MUL  R1, R1, R7
        SW   R1, ACHK(R4)
        ADD  R1, R1, R2
        LW   R2, SZH(R4)
        LLI  R3, 5
        SLL  R2, R2, R3
        LW   R3, SZL(R4)
        LLI  R7, 11
        SRL  R3, R3, R7
        OR   R2, R2, R3
        CMP  R2, R1
        BGEU a_cz
        LI   R1, E_SIZE
        J    a_err
        ; ---- chaîne de la FAT assez longue ? 1 + 4 × paquets secteurs. (Sinon getw rendrait 0xC000 sans erreur : de fausses commandes.)
a_cz:   ADD  R1, R1, R1
        ADD  R1, R1, R1
        ADDI R1, R1, 1            ; R1 = secteurs qui manquent encore (29 545 au plus)
        LI   R3, EXT
a_cl:   LW   R2, 3(R3)            ; nombre de secteurs du morceau, mot haut
        TST  R2
        BNE  a_ld
        LW   R2, 2(R3)
        TST  R2
        BEQ  a_ct                 ; fin de la table
        CMP  R2, R1
        BGEU a_ld
        SUB  R1, R1, R2
        ADDI R3, R3, 4
        J    a_cl
a_ct:   LI   R1, E_FAT
        J    a_err

        ; ---- place de la réserve ----
a_ld:   LI   R3, HDR
        LW   R1, 9(R3)
        LLI  R2, 5
        MUL  R1, R1, R2
        ADDI R1, R1, 3
        LLI  R2, 2
        SRL  R1, R1, R2           ; pages : 5 120 mots par bande, 4 096 par page
        SW   R1, RESN(R4)
        LW   R3, ATB(R4)
        LW   R2, 1(R3)
        SW   R2, RES(R4)          ; sa place habituelle…
        LI   R3, irch_p
        LW   R3, 0(R3)
        TST  R3
        BEQ  a_pl
        ADD  R1, R1, R2
        LI   R7, P_IRCH
        CMP  R7, R1
        BGEU a_pl                 ; … si elle finit avant P_IRCH,
        LI   R7, P_FIN-P_IRCH
        ADD  R2, R2, R7           ; ou si elle y recouvre moins que tout en haut : place + pages - P_IRCH < irch_p - (P_FIN - pages)
        CMP  R2, R3
        BLTU a_pl
        LW   R1, RESN(R4)
        LI   R2, P_FIN
        SUB  R2, R2, R1
        SW   R2, RES(R4)          ; sinon tout en haut
        ; ---- assez de banques pour les listes et les pages à garder ? ----
a_pl:   LI   R3, HDR
        LW   R1, 10(R3)
        ADDI R1, R1, 7
        LLI  R2, 3
        SRL  R1, R1, R2           ; 8 paquets par banque
        LW   R2, GBV(R4)
        ADD  R1, R1, R2
        SW   R1, SVB(R4)
        MOV  R1, R0
        CALL a_pages
        LW   R1, PGC(R4)
        ADDI R1, R1, 1
        LLI  R2, 1
        SRL  R1, R1, R2           ; 2 pages par banque
        LW   R2, SVB(R4)
        ADD  R1, R1, R2
        LI   R2, FBBANK+1
        CMP  R1, R2
        BLTU a_pl2
        LI   R1, E_BIG
        J    a_err
a_pl2:  LW   R1, PGC(R4)
        TST  R1
        BEQ  a_ch
        CALL a_fini               ; (la fenêtre 0xE000 n'attend pas le moteur)
        ADDI R1, R0, 1
        CALL a_pages
        LW   R1, PGC(R4)
        SW   R1, SVN(R4)          ; à partir d'ici, a_rend a quelque chose à remettre

; ============================================================ chargement
a_ch:   LI   R1, GFX+8            ; la réserve : pages de 4 096 mots de la carte graphique
        SW   R1, LREG(R4)
        LI   R1, GWIN
        SW   R1, LWIN(R4)
        LI   R1, GWIN+4096
        SW   R1, LEND(R4)
        LW   R1, RES(R4)
        SW   R1, LPG(R4)
        CALL lpaq
        LI   R1, BANKR            ; les listes : banques de 8 192 mots du CPU
        SW   R1, LREG(R4)
        LI   R1, WIN0
        SW   R1, LWIN(R4)
        LI   R1, WIN0+8192
        SW   R1, LEND(R4)
        LW   R1, GBV(R4)
        SW   R1, LPG(R4)
        LI   R3, HDR
        LW   R1, 10(R3)
        SW   R1, ACHK(R4)
        CALL lpaq
        LW   R1, ERR(R4)
        TST  R1
        BEQ  a_ok
        JAL  done
a_ok:   CALL sdoff
        ; ---- image 0 dans l'image affichable 0 (et 1) ----
        LW   R1, MODE(R4)
        BNEI R1, 2, R2, a_i0
        CALL mktab
        ADDI R1, R0, 2
        CALL need
        LI   R2, GCMD
        LI   R1, 0x0900           ; SET_STATE 0 : ni Z, ni tramage
        SW   R1, 0(R2)
        SW   R0, 0(R2)
a_i0:   CALL a_deb
        CALL a_cib
        CALL alist
        LW   R1, MODE(R4)
        BNEI R1, 2, R2, a_i1
        CALL a_marq               ; liste 0 = l'image qu'on vient de dessiner : jouée pour rien, on arrive à la liste 1
        CALL alist
        CALL agr
        J    a_i2
a_i1:   ADDI R1, R0, 1
        SW   R1, BK(R4)
        CALL a_deb
        CALL a_cib
        CALL alist
        CALL a_marq
        SW   R0, BK(R4)
a_i2:   CALL a_fini
        LI   R2, GFX
        LW   R3, ATB(R4)
        LW   R1, 5(R3)
        SW   R1, 12(R2)           ; DISP_W, DISP_H
        LW   R1, 6(R3)
        SW   R1, 13(R2)
        SW   R0, 11(R2)
        LW   R1, 4(R3)
        SW   R1, 9(R2)            ; GFX_DISP
        SW   R0, 10(R2)           ; DISP_BASE_H, en dernier : GFX_STAT[3] dit quand tout est pris
        CALL a_pris
        LI   R2, IO
        LW   R1, 1(R2)            ; vide ce qui attend au clavier (la fin de « run … »)
        LI   R3, UART_ST
        LW   R1, 1(R3)
        LW   R1, 0x14(R2)
        LI   R3, HDR+32
        LW   R3, 0(R3)
        ADD  R1, R1, R3
        SW   R1, TGT(R4)
        ADDI R1, R0, 1
        SW   R1, BK(R4)
        LW   R2, NF(R4)
        CMP  R1, R2
        BNE  a_i3
        MOV  R1, R0               ; une seule image : toujours la n° 0
a_i3:   SW   R1, CURF(R4)

; ============================================================ boucle
a_loop: LW   R1, MODE(R4)
        BEQI R1, 2, R2, a_m2
        CALL a_pris               ; la carte a pris l'image précédente : l'autre n'est plus à l'écran, on peut dessiner
        CALL a_cib
        LW   R1, LB(R4)           ; liste de l'image précédente…
        SW   R1, PB(R4)
        LW   R1, LA(R4)
        SW   R1, PA(R4)
        CALL alist
        CALL a_tour
        LW   R1, PB(R4)
        SW   R1, LB(R4)
        LW   R1, PA(R4)
        SW   R1, LA(R4)
        CALL alist                ; … puis de celle-ci
        J    a_att
a_m2:   CALL a_cib
        CALL a_tour
        CALL alist
        CALL agr
a_att:  CALL a_fini
a_w:    LI   R2, IO               ; ---- attendre le balayage prévu ----
        LW   R3, TGT(R4)
        LW   R1, 0x14(R2)
        SUB  R1, R1, R3
        BLT  a_wl
        BEQ  a_sw
        LW   R1, LATE(R4)
        ADDI R1, R1, 1
        SW   R1, LATE(R4)
        J    a_sw
a_wl:   LW   R1, 0x14(R2)
        SUB  R1, R1, R3
        BLT  a_wl
a_sw:   CALL a_pris
        CALL a_base
        LI   R2, GFX
        SW   R1, 10(R2)           ; DISP_BASE_H : montrée au prochain blanking
a_sh:   LW   R1, CURF(R4)         ; ---- TGT += durée de l'image montrée ----
        LI   R2, HDR+32
        ADD  R2, R2, R1
        LW   R2, 0(R2)
        LW   R3, TGT(R4)
        ADD  R3, R3, R2
        SW   R3, TGT(R4)
        LW   R2, SHOWN(R4)
        ADDI R2, R2, 1
        SW   R2, SHOWN(R4)
        ADDI R1, R1, 1            ; image suivante, tour de boucle
        LW   R2, NF(R4)
        CMP  R1, R2
        BNE  a_nw
        MOV  R1, R0
        LW   R2, LOOPS(R4)
        ADDI R2, R2, 1
        SW   R2, LOOPS(R4)
a_nw:   SW   R1, CURF(R4)
        LW   R1, BK(R4)           ; image affichable suivante
        ADDI R1, R1, 1
        LW   R3, ATB(R4)
        LW   R2, 3(R3)
        CMP  R1, R2
        BNE  a_bk
        MOV  R1, R0
a_bk:   SW   R1, BK(R4)
        LI   R2, IO               ; ---- une touche = arrêt ----
        LW   R1, 0(R2)
        LI   R3, UART_ST
        LW   R3, 0(R3)
        OR   R1, R1, R3
        LLI  R3, 1
        AND  R1, R1, R3
        BNE  a_stop
        JAL  a_loop
a_stop: SW   R1, STOPK(R4)
        LW   R1, 1(R2)            ; la touche est consommée
        LI   R2, UART_ST
        LW   R1, 1(R2)
        LI   R2, GFX              ; affichage remis comme au reset : texte
        SW   R0, 9(R2)
        SW   R0, 10(R2)
        SW   R0, 11(R2)
        LI   R1, 640
        SW   R1, 12(R2)
        LI   R1, 360
        SW   R1, 13(R2)
        SW   R0, 8(R2)
        JAL  done

; ============================================================ la mémoire d'Irchystem
; a_pages : pour chaque page à garder (P_IRCH à irch_p - 1) que l'animation recouvre : R1 = 0, la compter ; 1, la copier dans les banques
;   SVB… du CPU ; 2, la remettre. Rend leur nombre dans PGC. Détruit R1-R3.
a_pages: PUSH R7
        SW   R1, PGM(R4)
        SW   R0, PGC(R4)
        LI   R1, P_IRCH
        SW   R1, PGN(R4)
pg_l:   LW   R1, PGN(R4)
        LI   R2, irch_p
        LW   R2, 0(R2)
        CMP  R1, R2
        BGEU pg_e
        LW   R3, ATB(R4)
        LW   R2, 1(R3)
        CMP  R1, R2
        BLTU pg_o                 ; sous la réserve habituelle : les images (mode 0 seulement)
        LW   R2, RES(R4)
        SUB  R1, R1, R2
        LW   R2, RESN(R4)
        CMP  R1, R2
        BGEU pg_n                 ; (page < RES : la différence est très grande)
pg_o:   LW   R1, PGM(R4)
        TST  R1
        BEQ  pg_c
        LW   R1, PGN(R4)
        LI   R2, GFX
        SW   R1, 8(R2)            ; la page en 0xE000
        LW   R1, PGC(R4)
        LLI  R2, 1
        SRL  R1, R1, R2
        LW   R2, SVB(R4)
        ADD  R1, R1, R2
        LI   R2, BANKR
        SW   R1, 0(R2)            ; sa copie en 0xA000 ou 0xB000
        LW   R3, PGC(R4)
        LLI  R1, 1
        AND  R3, R3, R1
        LLI  R1, 12
        SLL  R3, R3, R1
        LI   R2, WIN0
        ADD  R3, R3, R2
        LI   R2, GWIN             ; R2 → R3
        LW   R1, PGM(R4)
        LLI  R7, 2
        CMP  R1, R7
        BNE  pg_s
        MOV  R1, R2
        MOV  R2, R3
        MOV  R3, R1
pg_s:   LI   R7, 512              ; 512 × 8 mots
pg_m:   LW   R1, 0(R2)
        SW   R1, 0(R3)
        LW   R1, 1(R2)
        SW   R1, 1(R3)
        LW   R1, 2(R2)
        SW   R1, 2(R3)
        LW   R1, 3(R2)
        SW   R1, 3(R3)
        LW   R1, 4(R2)
        SW   R1, 4(R3)
        LW   R1, 5(R2)
        SW   R1, 5(R3)
        LW   R1, 6(R2)
        SW   R1, 6(R3)
        LW   R1, 7(R2)
        SW   R1, 7(R3)
        ADDI R2, R2, 8
        ADDI R3, R3, 8
        ADDI R7, R7, -1
        BNE  pg_m
pg_c:   LW   R1, PGC(R4)
        ADDI R1, R1, 1
        SW   R1, PGC(R4)
pg_n:   LW   R1, PGN(R4)
        ADDI R1, R1, 1
        SW   R1, PGN(R4)
        J    pg_l
pg_e:   POP  R7
        RET

; a_rend : remet les pages gardées, s'il y en a. Détruit R1-R3.
a_rend: PUSH R7
        LW   R1, SVN(R4)
        TST  R1
        BEQ  re_e
        SW   R0, SVN(R4)
        CALL a_pris               ; l'image de l'animation n'est plus à l'écran, et le moteur n'écrit plus
        CALL a_fini
        ADDI R1, R0, 2
        CALL a_pages
        LI   R2, GFX
        SW   R0, 8(R2)            ; GWIN_BANK remise à 0
re_e:   POP  R7
        RET

; ============================================================ routines
; lpaq : lit ACHK paquets de 1 024 mots du fichier vers la fenêtre LWIN … LEND, page LPG du registre LREG. Un point tous les 64. Détruit R1-R3.
lpaq:   PUSH R7
        LW   R1, ACHK(R4)
        TST  R1
        BEQ  lq_e
        LW   R1, LPG(R4)
        LW   R2, LREG(R4)
        SW   R1, 0(R2)
        LW   R3, LWIN(R4)
lq_w:   CALL getw                 ; (R3 préservé)
        SW   R1, 0(R3)
        CALL getw
        SW   R1, 1(R3)
        CALL getw
        SW   R1, 2(R3)
        CALL getw
        SW   R1, 3(R3)
        ADDI R3, R3, 4
        LI   R1, 1023
        AND  R1, R1, R3
        BNE  lq_w
        LW   R1, LEND(R4)
        CMP  R3, R1
        BNE  lq_n
        LW   R1, LPG(R4)          ; page suivante
        ADDI R1, R1, 1
        SW   R1, LPG(R4)
        LW   R2, LREG(R4)
        SW   R1, 0(R2)
        LW   R3, LWIN(R4)
lq_n:   SW   R3, APT(R4)
        LW   R1, ERR(R4)
        TST  R1
        BNE  lq_e
        LW   R1, ACHK(R4)
        LLI  R2, 63
        AND  R1, R1, R2
        BNE  lq_d
        LLI  R1, 46
        CALL putc
lq_d:   LW   R3, APT(R4)
        LW   R1, ACHK(R4)
        ADDI R1, R1, -1
        SW   R1, ACHK(R4)
        BNE  lq_w
lq_e:   POP  R7
        RET

; a_deb : listes depuis le début (l'image 0 entière). a_marq : la liste de l'image 0 commence ici. a_tour : y revenir si CURF = 0. Détruisent R1.
a_deb:  LW   R1, GBV(R4)
        SW   R1, PB(R4)
        LI   R1, WIN0
        SW   R1, PA(R4)
        RET
a_marq: LW   R1, PB(R4)
        SW   R1, SB(R4)
        SW   R1, LB(R4)
        LW   R1, PA(R4)
        SW   R1, SA(R4)
        SW   R1, LA(R4)
        RET
a_tour: LW   R1, CURF(R4)
        TST  R1
        BNE  at_e
        LW   R1, SB(R4)
        SW   R1, PB(R4)
        LW   R1, SA(R4)
        SW   R1, PA(R4)
at_e:   RET

; a_base : R1 = DISP_BASE_H de l'image affichable BK. Détruit R2, R3.
a_base: LW   R3, ATB(R4)
        LW   R2, 2(R3)
        LW   R1, BK(R4)
        MUL  R1, R1, R2
        RET

; a_pris : attend que la carte ait pris DISP_BASE. a_fini : attend que le moteur ait tout exécuté. Détruisent R1-R3.
a_pris: LI   R2, GFX
        LLI  R3, 8
ap_l:   LW   R1, 1(R2)
        AND  R1, R1, R3
        BNE  ap_l
        RET
a_fini: LI   R2, GFX
        LLI  R3, 2
af_l:   LW   R1, 1(R2)
        AND  R1, R1, R3
        BNE  af_l
        RET

; a_cib : cible = l'image BK (mode 2 : l'image de travail), source = la réserve. Détruit R1-R3.
a_cib:  PUSH R7
        ADDI R1, R0, 10
        CALL need
        CALL a_base
        LW   R2, MODE(R4)
        LLI  R3, 2
        CMP  R2, R3
        BNE  ac_1
        LLI  R1, 0x0D
ac_1:   LI   R2, GCMD
        LI   R3, 0x0100
        SW   R3, 0(R2)
        SW   R1, 0(R2)
        SW   R0, 0(R2)
        LW   R3, ATB(R4)
        LW   R1, 7(R3)
        SW   R1, 0(R2)
        LW   R1, 8(R3)
        SW   R1, 0(R2)
        LI   R1, 0x0102
        SW   R1, 0(R2)
        LW   R1, RES(R4)          ; adresse de la réserve = page × 4 096
        LLI  R7, 4
        SRL  R1, R1, R7
        SW   R1, 0(R2)
        LW   R1, RES(R4)
        LLI  R7, 12
        SLL  R1, R1, R7
        SW   R1, 0(R2)
        LI   R1, 640
        SW   R1, 0(R2)
        LW   R1, 0(R3)            ; hauteur : 8 lignes par bande
        LLI  R3, 3
        SLL  R1, R1, R3
        SW   R1, 0(R2)
        POP  R7
        RET

; alist : envoie la liste qui commence en PB:PA ; PB:PA = la suivante. Détruit R1-R3.
alist:  PUSH R7
        LW   R1, PB(R4)
        LI   R2, BANKR
        SW   R1, 0(R2)
        LW   R3, PA(R4)
        LW   R1, 0(R3)            ; nombre de mots
        SW   R1, ACNT(R4)
        ADDI R3, R3, 1
al_b:   LI   R1, WIN0+8192        ; fin de la banque ?
        CMP  R3, R1
        BNE  al_0
        LW   R1, PB(R4)
        ADDI R1, R1, 1
        SW   R1, PB(R4)
        LI   R2, BANKR
        SW   R1, 0(R2)
        LI   R3, WIN0
al_0:   LW   R1, ACNT(R4)
        TST  R1
        BEQ  al_e
        LLI  R2, 64               ; R1 = min(reste, 64, fin de la banque)
        CMP  R1, R2
        BLTU al_1
        MOV  R1, R2
al_1:   LI   R2, WIN0+8192
        SUB  R2, R2, R3
        CMP  R1, R2
        BLTU al_2
        MOV  R1, R2
al_2:   LW   R2, ACNT(R4)
        SUB  R2, R2, R1
        SW   R2, ACNT(R4)
        CALL need
        MOV  R7, R1
        LI   R2, GCMD
al_w:   LW   R1, 0(R3)
        SW   R1, 0(R2)
        ADDI R3, R3, 1
        ADDI R7, R7, -1
        BNE  al_w
        J    al_b
al_e:   SW   R3, PA(R4)
        POP  R7
        RET

; need : attend R1 places dans la FIFO de commandes (sinon les mots seraient perdus) et les réserve. Détruit R2. (copie de film.asm)
need:   LW   R2, CRED(R4)
        SUB  R2, R2, R1
        BGE  nd_ok
nd_w:   LI   R2, GFX
        LW   R2, 2(R2)            ; GFX_FREE
        SUB  R2, R2, R1
        BLT  nd_w
nd_ok:  SW   R2, CRED(R4)
        RET

; agr (mode 2) : image de travail → textures → image affichable BK. Détruit R1-R3.
agr:    PUSH R7
        CALL a_base
        LI   R3, TAB
        LI   R2, 116
        ADD  R2, R2, R3
        SW   R1, 0(R2)
ag_b:   ADDI R1, R0, 15           ; 49 paquets de 15 mots
        CALL need
        MOV  R7, R1
        LI   R2, GCMD
ag_l:   LW   R1, 0(R3)
        SW   R1, 0(R2)
        ADDI R3, R3, 1
        ADDI R7, R7, -1
        BNE  ag_l
        LI   R1, TAB+TABN
        CMP  R3, R1
        BLTU ag_b
        POP  R7
        RET

; mktab (mode 2) : la table de l'agrandissement. Mots 0-9 : cible = textures, source = travail ; 10-114 : 15 BLIT de 64 × 64 ;
;   115-119 : cible = image affichable ; 120-734 : 15 × (LOAD_TEX + 2 TRI_TEX), chaque tuile agrandie en 128 × 128. (d'après film.asm)
mktab:  PUSH R7
        LI   R3, TAB
        LI   R1, t_a
        LLI  R2, 10
        CALL cpw
        SW   R0, CNT(R4)          ; tuile 0 à 14
mt_1:   LI   R1, 0x0500
        CALL em
        CALL tuile
        LLI  R2, 6
        LW   R1, X0(R4)
        SLL  R1, R1, R2
        CALL em                   ; sx = 64 × colonne
        LLI  R2, 6
        LW   R1, Y0(R4)
        SLL  R1, R1, R2
        CALL em                   ; sy = 64 × rangée
        LLI  R1, 64
        CALL em
        CALL em
        MOV  R1, R0
        CALL em
        LLI  R2, 6
        LW   R1, CNT(R4)
        SLL  R1, R1, R2
        CALL em                   ; dy = 64 × tuile
        CALL mt_n
        BLT  mt_1
        LI   R1, t_b
        LLI  R2, 5
        CALL cpw
        SW   R0, CNT(R4)
mt_2:   CALL tuile
        LI   R1, 0x150F           ; LOAD_TEX 64 × 64
        CALL em
        LLI  R1, 0x0C
        CALL em
        LLI  R2, 12
        LW   R1, CNT(R4)
        SLL  R1, R1, R2
        CALL em
        CALL tt
        LLI  R1, 0
        CALL vtx
        LLI  R1, 1
        CALL vtx
        LLI  R1, 2
        CALL vtx
        CALL tt
        LLI  R1, 1
        CALL vtx
        LLI  R1, 3
        CALL vtx
        LLI  R1, 2
        CALL vtx
        CALL mt_n
        BLT  mt_2
        POP  R7
        RET
mt_n:   LW   R1, CNT(R4)          ; tuile suivante ; « < » tant qu'il en reste
        ADDI R1, R1, 1
        SW   R1, CNT(R4)
        ADDI R1, R1, -15
        RET
tt:     LI   R1, 0x1600           ; TRI_TEX
em:     SW   R1, 0(R3)
        ADDI R3, R3, 1
        RET
cpw:    PUSH R7                   ; copie R2 mots de R1 vers la table
cw_l:   LW   R7, 0(R1)
        SW   R7, 0(R3)
        ADDI R1, R1, 1
        ADDI R3, R3, 1
        ADDI R2, R2, -1
        BNE  cw_l
        POP  R7
        RET
tuile:  LW   R1, CNT(R4)          ; X0, Y0 = colonne, rangée de la tuile
        LLI  R2, 5
        PUSH R3
        REMU R3, R1, R2
        SW   R3, X0(R4)
        DIVU R3, R1, R2
        SW   R3, Y0(R4)
        POP  R3
        RET
vtx:    PUSH R7                   ; sommet R1 : bit 0 = droite, bit 1 = bas
        PUSH R1
        LLI  R2, 1
        AND  R1, R1, R2
        LW   R2, X0(R4)
        ADD  R1, R1, R2
        LLI  R2, 11
        SLL  R1, R1, R2           ; x = 128 pixels × 16 par tuile
        CALL em
        LW   R1, 0(R6)
        LLI  R2, 1
        SRL  R1, R1, R2
        LW   R2, Y0(R4)
        ADD  R1, R1, R2
        LLI  R2, 11
        SLL  R1, R1, R2
        CALL em
        MOV  R1, R0
        CALL em                   ; z
        ADDI R1, R0, -1
        CALL em                   ; blanc : la texture telle quelle
        LW   R1, 0(R6)
        LLI  R2, 1
        AND  R1, R1, R2
        LLI  R2, 14
        SLL  R1, R1, R2           ; u = 0 ou 64 texels × 256
        CALL em
        POP  R1
        LLI  R2, 1
        SRL  R1, R1, R2
        LLI  R2, 14
        SLL  R1, R1, R2
        CALL em
        POP  R7
        RET

t_a:    .word 0x0100, 0x0C, 0, 64, 960
        .word 0x0102, 0x0D, 0, 320, 184
t_b:    .word 0x0100, 0, 0, 640, 360

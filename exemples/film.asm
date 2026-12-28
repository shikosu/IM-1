; =============================================================================
;  film.asm — PROTOTYPE : lecteur de films 320 × 180 en 65 536 couleurs, 30 images par seconde, sur la carte graphique
;
;  Lit un fichier fabriqué par outils/mkfilm.py (le format y est décrit).   Lancement :  run film.imx teto.imv
;  Fabriquer FILM.IMX :  python3 outils/mkimx.py exemples/film.asm exemples/FILM.IMX
;
;  Le partage du travail :
;    - le CPU lit la carte SD, envoie le son, et écrit les blocs BRUTS et à 2 COULEURS par la fenêtre 0xE000 ;
;    - la carte graphique (FIFO de commandes) recopie l'image précédente, déplace des morceaux d'image, remplit les zones unies,
;      puis agrandit l'image finie en 640 × 360 avec des textures ; le balayage la double encore (1280 × 720).
;  SDRAM de la carte graphique (adresses A16) :
;    0x000000, 0x020000   les 2 images de travail, 320 × 184 dans une largeur de 512 : une rangée de blocs = une page de fenêtre
;    0x040000             l'image de travail recopiée en 15 textures de 64 × 64
;    0x050000, 0x090000, 0x0D0000, 0x110000   4 images affichables de 640 × 360 : on ne dessine jamais dans celle qu'on voit
;  Une image k : 1. son ; 2. attendre que la copie de k - 1 soit faite ; 3. blocs, dans l'image de travail k ;
;    4. commandes : copie de k vers l'image de travail k + 1, agrandissement de k ; 5. attendre VID_FRAME ; 6. montrer k - 1.
;  L'image k est montrée pendant que k + 1 s'agrandit : le CPU et la carte graphique ont chacun une image entière (33 ms) pour travailler.
;
;  Registres : R4 = VB (variables), R5 = 0xF050 (carte SD), R6 = pile.
;  Mémoire : 0x1000 programme ; 0x5000 table des 752 mots de commandes d'une image ; 0x6000 et suivantes : comme gif.asm
; =============================================================================
.org 0x1000

.equ VB,      0x6010          ; R4
.equ TAB,     0x5000
.equ FATBUF,  0x6100
.equ HDR,     0x6200
.equ EXT,     0x6300
.equ EXTEND,  0x63F8
.equ NAME,    0x6400
.equ BUF,     0x0F10
.equ VARS,    0x0F00
.equ VRAM,    0x8000
.equ IO,      0xF000
.equ UART_ST, 0xF040
.equ LINKST,  0xF0F0          ; [2] = carte graphique présente
.equ GFX,     0xF0A0          ; +1 GFX_STAT, +2 GFX_FREE, +3 GFX_CMD, +8 GWIN_BANK, +9 GFX_DISP, +10/11 DISP_BASE, +12/13 DISP_W/H
.equ GCMD,    0xF0A3
.equ WIN,     0xE000
.equ SDB,     0xF050
.equ AUD,     0xF070
.equ PVOL,    0x03
.equ CURPOS,  0xF010
.equ FS_SH,   0x7EA1
.equ FS_FAT,  0x7EA3
.equ FS_DAT,  0x7EA7
.equ FS_CL,   0x7EC8

; ---- variables : décalages par rapport à R4 ----
.equ WLEFT,  0                ; (flux, voir sdstream.asm)
.equ ACTIVE, 1
.equ EN,     2
.equ EXTP,   4
.equ ERR,    5
.equ TGT,    6                ; valeur de VID_FRAME à laquelle l'image doit paraître
.equ ACC,    7                ; accumulateur 60 / fps
.equ FPS,    8
.equ NFR,    9                ; (2) images restantes
.equ LATE,   11               ; images prêtes en retard
.equ UDF,    12               ; coupures du son
.equ SHOWN,  13
.equ PAGE,   14               ; page de fenêtre de l'image de travail en cours : 0 ou 0x20
.equ FC,     15
.equ CL,     17
.equ SC,     19
.equ NCL,    21
.equ T0,     22
.equ HASAUD, 24
.equ FIRST,  25
.equ STOPK,  26
.equ GUARD,  27
.equ CNT,    28               ; blocs restants du groupe
.equ C0,     29               ; les 2 couleurs du bloc
.equ C1,     30
.equ DH,     31               ; image affichable à dessiner : 5, 9, 13 ou 17 (= adresse >> 16)
.equ CRED,   -1               ; places libres dans la FIFO de commandes (au moins)
.equ X0,     -2
.equ Y0,     -3
.equ PREV,   -5               ; dernière image affichable dessinée, pas encore montrée
.equ PRET,   -6               ; GFX_FREE qui prouve que l'image à montrer est finie
.equ FENCE,  -4               ; GFX_FREE qui prouve que la copie de l'image précédente est finie

.equ E_C17,  0x2001
.equ E_TOK,  0x2002
.equ E_C18,  0x2003
.equ E_FRAG, 0x2004
.equ E_FAT,  0x2005
.equ E_HDR,  0x2006
.equ E_DATA, 0x2007
.equ E_GFX,  0x2009           ; pas de carte graphique

start:  PUSH R7
        LI   R4, VB
        LI   R5, SDB
        ADDI R1, R4, -16          ; variables à 0 : de VB-16 à VB+31
        LLI  R2, 47               ; 48 variables
st_z:   SW   R0, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, -1
        BGE  st_z
        ; ---- nom du fichier : le mot n° SKIP de la ligne « run gif.imx nom » ----
        LI   R3, BUF
        ADDI R2, R0, 1            ; « gif nom » : 1 mot avant le nom
        LW   R1, 0(R3)
        BEQI R1, 0x72, R7, nm_run ; « run gif.imx nom » (r ou R) : 2 mots avant le nom
        BNEI R1, 0x52, R7, nm_sk
nm_run: ADDI R2, R0, 2
nm_sk:  LW   R1, 0(R3)
        BNEI R1, 32, R7, nm_c
        ADDI R3, R3, 1
        J    nm_sk
nm_c:   TST  R1
        BEQ  go_use
        TST  R2
        BEQ  nm_cp
nm_tk:  LW   R1, 0(R3)
        TST  R1
        BEQ  go_use
        BEQI R1, 32, R7, nm_en
        ADDI R3, R3, 1
        J    nm_tk
nm_en:  ADDI R2, R2, -1
        J    nm_sk
go_use: JAL  usage                ; (sauts trop longs pour un branchement : JAL, R7 est déjà sauvé)
go_api: JAL  e_api
go_hex: JAL  e_hex
go_hdr: JAL  e_hdr
nm_cp:  LI   R2, NAME
nm_lp:  LW   R1, 0(R3)
        BEQI R1, 32, R7, nm_end
        TST  R1
        BEQ  nm_end
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        J    nm_lp
nm_end: SW   R0, 0(R2)
        ; ---- le moniteur trouve le fichier : monter, nom, taille ----
        MOV  R1, R0
        CALL api
        TST  R1
        BNE  go_api
        ADDI R1, R0, 1
        LI   R2, NAME
        CALL api
        TST  R1
        BNE  go_api
        ADDI R1, R0, 2
        CALL api                  ; R2 = taille (bas), R3 = taille (haut)
        TST  R1
        BNE  go_api
        LI   R1, NAME
        CALL puts
        LI   R1, m_load
        CALL puts
        ; ---- la carte graphique est-elle là ? ----
        LI   R2, LINKST
        LW   R1, 0(R2)
        LLI  R2, 4
        AND  R1, R1, R2
        BNE  gx_ok
        LI   R1, E_GFX
        SW   R1, ERR(R4)
        J    go_hex
gx_ok:  ; ---- la carte SD, la liste des morceaux du fichier, l'en-tête ----
        ADDI R1, R0, 3
        SW   R1, 0(R5)
        CALL rdb
        CALL build
        LW   R1, ERR(R4)
        TST  R1
        BNE  go_hex
        LI   R1, EXT
        SW   R1, EXTP(R4)
        LI   R3, HDR
hd_lp:  CALL getw
        SW   R1, 0(R3)
        ADDI R3, R3, 1
        LI   R7, HDR+256
        CMP  R3, R7
        BNE  hd_lp
        LW   R1, ERR(R4)
        TST  R1
        BNE  go_hex
        LI   R3, HDR
        LW   R1, 0(R3)
        BNEI R1, 0x494D, R2, go_hdr   ; 'IM'
        LW   R1, 1(R3)
        BNEI R1, 0x5632, R2, go_hdr   ; 'V2'
        LW   R1, 2(R3)
        BNEI R1, 1, R2, go_hdr
        LW   R1, 5(R3)
        TST  R1
        BEQ  go_hdr
        BGEUI R1, 61, R2, go_hdr
        SW   R1, FPS(R4)
        LW   R1, 7(R3)
        SW   R1, NFR(R4)
        LW   R1, 8(R3)
        SW   R1, NFR+1(R4)
        LW   R1, 9(R3)
        LLI  R2, 1
        AND  R1, R1, R2
        SW   R1, HASAUD(R4)
        J    prep

; ============================================================ préparation
prep:   LI   R2, AUD
        LLI  R1, 0x82             ; son : FIFO vidée, ampli allumé, pas encore PLAY
        SW   R1, 0(R2)
        CALL mktab                ; table des commandes d'une image
        LI   R1, t_init           ; surfaces effacées, état du moteur
        LLI  R2, t_inie - t_init
        CALL send
        LI   R2, GFX
        LLI  R1, 17               ; on montre d'abord la 4e image affichable (noire)
        SW   R1, 10(R2)
        SW   R0, 11(R2)
        LI   R1, 640
        SW   R1, 12(R2)
        LI   R1, 360
        SW   R1, 13(R2)
        LLI  R1, 5                ; image F16, × 2
        SW   R1, 9(R2)
        LLI  R1, 5
        SW   R1, DH(R4)
pr_w:   LI   R2, GFX              ; tout est effacé avant la 1re écriture par la fenêtre
        LW   R1, 1(R2)
        LLI  R2, 2
        AND  R1, R1, R2
        BNE  pr_w
        LI   R2, IO
        LW   R1, 1(R2)            ; vide ce qui attend au clavier
        LI   R3, UART_ST
        LW   R1, 1(R3)
        ADDI R1, R0, 1
        ADDI R1, R1, 1
        SW   R1, FIRST(R4)        ; 2 : aucune image dessinée ; 1 : une, pas encore montrée ; 0 : en route

; ============================================================ une image
frame:  CALL getw                 ; ---- son ----
        BEQI R1, 0xC000, R2, go_done
        TST  R1
        BEQ  fr_v
        SW   R1, CNT(R4)
fr_a:   CALL getw
        LI   R2, AUD
        SW   R1, 1(R2)            ; AUD_DATA : 2 échantillons
        LW   R1, CNT(R4)
        ADDI R1, R1, -1
        SW   R1, CNT(R4)
        BNE  fr_a
fr_v:   LW   R3, FENCE(R4)        ; ---- la copie de l'image précédente est finie : on peut écrire par-dessus ----
        LI   R2, GFX
fr_fc:  LW   R1, 2(R2)
        CMP  R1, R3
        BLTU fr_fc
        CALL g_raw                ; ---- blocs : d'abord ceux du CPU, pendant que la carte graphique agrandit l'image précédente ----
        CALL g_p8
        CALL g_p4
        CALL g_fill
        CALL g_move
fr_e:   LW   R1, ERR(R4)
        TST  R1
        BNE  go_done
        CALL finish               ; ---- copie vers l'image de travail suivante, agrandissement ----
fr_p:   LW   R1, FIRST(R4)        ; ---- montrer l'image PRÉCÉDENTE au balayage prévu (celle-ci s'agrandit encore) ----
        LLI  R2, 2
        CMP  R1, R2
        BNE  fr_m
        ADDI R1, R0, 1            ; 1re image : rien à montrer avant
        SW   R1, FIRST(R4)
        LI   R2, IO
        LW   R1, 0x14(R2)
        ADDI R1, R1, 3            ; elle paraîtra dans 3 balayages : le temps de préparer la 2e (2 balayages par image)
        SW   R1, TGT(R4)
        J    fr_x
go_done: JAL done
fr_m:   CALL montre
fr_x:   CALL suiv                 ; image affichable suivante
        LW   R1, PAGE(R4)         ; l'autre image de travail
        LLI  R2, 0x20
        XOR  R1, R1, R2
        SW   R1, PAGE(R4)
        LW   R1, NFR(R4)          ; images restantes (32 bits)
        LW   R2, NFR+1(R4)
        TST  R1
        BNE  fr_n
        ADDI R2, R2, -1
fr_n:   ADDI R1, R1, -1
        SW   R1, NFR(R4)
        SW   R2, NFR+1(R4)
        OR   R1, R1, R2
        BEQ  fr_der
        ; ---- une touche = arrêt ----
        LI   R2, IO
        LW   R1, 0(R2)
        LI   R2, UART_ST
        LW   R2, 0(R2)
        OR   R1, R1, R2
        LLI  R2, 1
        AND  R1, R1, R2
        BNE  fr_k
        JAL  frame
fr_k:   SW   R1, STOPK(R4)
        LI   R2, IO
        LW   R1, 1(R2)            ; la touche est consommée
        LI   R2, UART_ST
        LW   R1, 1(R2)
        J    go_done
fr_der: LI   R1, 1019             ; plus aucune commande derrière elle, à part les 5 derniers mots de la table
        SW   R1, PRET(R4)
        CALL montre               ; la dernière image
        J    go_done

; suiv : PREV = l'image qu'on vient de dessiner, DH = la suivante : 5, 9, 13, 17, 5… Détruit R1, R2.
suiv:   LW   R1, DH(R4)
        SW   R1, PREV(R4)
        ADDI R1, R1, 4
        BNEI R1, 21, R2, sv_1
        LLI  R1, 5
sv_1:   SW   R1, DH(R4)
        RET

; montre : attend VID_FRAME = TGT, montre l'image dessinée avant DH, surveille le son (et le lance la 1re fois), TGT += 60 / fps.
montre: LI   R2, IO
        LW   R3, TGT(R4)
        LW   R1, 0x14(R2)
        SUB  R1, R1, R3
        BLT  mo_wl
        BEQ  mo_go
        LW   R1, LATE(R4)         ; le moment est déjà passé
        ADDI R1, R1, 1
        SW   R1, LATE(R4)
        J    mo_go
mo_wl:  LW   R1, 0x14(R2)
        SUB  R1, R1, R3
        BLT  mo_wl
mo_go:  LI   R2, GFX              ; en cas de retard seulement, ces 2 attentes durent :
        LW   R3, PRET(R4)
mo_a:   LW   R1, 2(R2)            ; l'image à montrer est finie (ses commandes sont sorties de la FIFO)…
        CMP  R1, R3
        BLTU mo_a
        LLI  R3, 8
mo_b:   LW   R1, 1(R2)            ; … et la carte a pris la précédente (GFX_STAT[3] = 0)
        AND  R1, R1, R3
        BNE  mo_b
        LW   R1, PREV(R4)         ; écriture directe : elle ne passe pas derrière les commandes en attente.
        LI   R2, GFX              ; La carte la prend à son prochain blanking.
        SW   R1, 10(R2)           ; DISP_BASE_H
mo_1:   LI   R2, AUD
        LW   R1, FIRST(R4)
        TST  R1
        BEQ  mo_st
        SW   R0, FIRST(R4)        ; 1re image montrée : le son démarre maintenant
        LW   R1, HASAUD(R4)
        TST  R1
        BEQ  mo_t
        LLI  R1, PVOL
        SW   R1, 0(R2)
        LI   R1, 180              ; le drapeau « coupure » ment au départ : le circuit le lève si PLAY arrive entre ses 2 temps
mo_z:   DIVU R3, R1, R1           ; (1 cas sur 4), et vider la FIFO n'efface pas celui d'un film précédent. On attend plus de
        ADDI R1, R1, -1           ; 2 échantillons (3 200 cycles), puis on l'efface en le lisant : 180 tours de 26 cycles
        BNE  mo_z                 ; (ancien cœur : 4 680) ou de 20 (nouveau : 3 600), la division dure presque autant sur les deux
        LW   R1, 2(R2)
        J    mo_t
mo_st:  LW   R1, 2(R2)            ; AUD_STAT : la FIFO s'est-elle vidée depuis la dernière image ?
        TST  R1
        BGE  mo_t
        LW   R1, UDF(R4)
        ADDI R1, R1, 1
        SW   R1, UDF(R4)
mo_t:   LW   R1, SHOWN(R4)
        ADDI R1, R1, 1
        SW   R1, SHOWN(R4)
        LW   R1, ACC(R4)          ; TGT += 60 / fps
        LLI  R2, 60
        ADD  R1, R1, R2
        LW   R2, FPS(R4)
        LW   R3, TGT(R4)
mo_ac:  CMP  R1, R2
        BLTU mo_ad
        SUB  R1, R1, R2
        ADDI R3, R3, 1
        J    mo_ac
mo_ad:  SW   R1, ACC(R4)
        SW   R3, TGT(R4)
        RET

; ============================================================ fin
done:   LW   R1, STOPK(R4)
        TST  R1
        BNE  dn_s
        LW   R1, ERR(R4)
        TST  R1
        BNE  dn_s
        LI   R2, SS_TMS           ; fin normale : on laisse finir le son, tant que la FIFO n'est pas vide
        LW   R3, 0(R2)            ; R3 = heure du début ; garde-fou 300 ms (TIMER_MS) : une FIFO pleine (2 048 mots) dure 260 ms
dn_w:   LI   R2, AUD
        LW   R1, 2(R2)
        LI   R2, 0x07FF
        AND  R1, R1, R2
        BEQ  dn_last
        LI   R2, SS_TMS
        LW   R2, 0(R2)
        SUB  R2, R2, R3
        LI   R1, 300
        CMP  R2, R1
        BLTU dn_w
dn_last:
        LI   R3, 180              ; le dernier mot sorti de la FIFO a encore 2 échantillons à jouer (3 200 cycles) : on attend
dn_l2:  DIVU R2, R3, R3           ; 180 tours de 26 cycles (ancien cœur : 4 680) ou de 20 (nouveau : 3 600) ; la division
        ADDI R3, R3, -1           ; (16 étapes) dure presque autant sur les deux cœurs, la boucle aussi ; elle ne touche
        BNE  dn_l2                ; pas aux drapeaux
dn_s:   LW   R1, ACTIVE(R4)
        TST  R1
        BEQ  dn_c
        CALL stop12
dn_c:   ADDI R1, R0, 2            ; CS relâché, vitesse rapide, 8 coups d'horloge
        SW   R1, 0(R5)
        CALL rdb
        LI   R2, AUD
        LLI  R1, 0x80             ; son arrêté, FIFO vidée, ampli éteint
        SW   R1, 0(R2)
        LI   R2, GFX              ; affichage remis comme au reset : texte
        SW   R0, 9(R2)
        SW   R0, 10(R2)
        CALL textscr
        LI   R1, NAME             ; bilan : « NOM : n images, r en retard, c coupures du son »
        CALL puts
        LI   R1, m_res1
        CALL puts
        LW   R1, SHOWN(R4)
        CALL pdec
        LI   R1, m_res2
        CALL puts
        LW   R1, LATE(R4)
        CALL pdec
        LI   R1, m_res3
        CALL puts
        LW   R1, UDF(R4)
        CALL pdec
        LI   R1, m_res4
        CALL puts
        LW   R1, STOPK(R4)
        TST  R1
        BEQ  dn_e
        LI   R1, m_stop
        CALL puts
dn_e:   LW   R1, ERR(R4)
        TST  R1
        BEQ  dn_nl
        LI   R1, m_err
        CALL puts
        LW   R1, ERR(R4)
        CALL phex
dn_nl:  LLI  R1, 13
        CALL putc
        POP  R7
        RET

; ---- sorties d'erreur avant la lecture ----
usage:  LI   R1, m_use
        CALL puts
        POP  R7
        RET
e_api:  PUSH R1                   ; erreur du système de fichiers (le moniteur affiche 1002 = introuvable…)
        LI   R1, m_fs
        CALL puts
        POP  R1
        CALL phex
        LLI  R1, 13
        CALL putc
        POP  R7
        RET
e_hdr:  LI   R1, E_HDR
        SW   R1, ERR(R4)
e_hex:  J    dn_s


; ============================================================ les 5 groupes de blocs
; grp : lit le nombre de blocs du groupe → CNT. Un nombre impossible (fichier abîmé, fin du fichier) → ERR et groupe vide.
grp:    PUSH R7
        CALL getw
        BLTUI R1, 921, R2, gr_ok
        LW   R1, ERR(R4)          ; (garder le code d'une erreur de lecture)
        TST  R1
        BNE  gr_z
        LI   R1, E_DATA
        SW   R1, ERR(R4)
gr_z:   MOV  R1, R0
gr_ok:  SW   R1, CNT(R4)
        POP  R7
        RET

; setw : R1 = place → page de fenêtre, R3 = adresse du 1er pixel du bloc (0xE000 + 8 × colonne). Détruit R1, R2.
setw:   LLI  R2, 11
        SRL  R2, R1, R2
        LW   R3, PAGE(R4)
        ADD  R2, R2, R3
        LI   R3, GFX
        SW   R2, 8(R3)            ; GWIN_BANK
        LLI  R2, 2
        SRL  R1, R1, R2
        LI   R2, 0x1F8
        AND  R1, R1, R2
        LI   R3, WIN
        OR   R3, R3, R1
        RET

; blocs bruts : un mot met 68 cycles à arriver de la carte SD, le reste de la boucle se fait pendant ce temps
g_raw:  PUSH R7
        CALL grp
rw_b:   LW   R1, CNT(R4)
        ADDI R1, R1, -1
        BLT  rw_e
        SW   R1, CNT(R4)
        CALL getw
        CALL setw
rw_l:   CALL getw
        SW   R1, 0(R3)
        CALL getw
        SW   R1, 1(R3)
        CALL getw
        SW   R1, 2(R3)
        CALL getw
        SW   R1, 3(R3)
        CALL getw
        SW   R1, 4(R3)
        CALL getw
        SW   R1, 5(R3)
        CALL getw
        SW   R1, 6(R3)
        CALL getw
        SW   R1, 7(R3)
        LI   R1, 512              ; ligne suivante
        ADD  R3, R3, R1
        LI   R1, WIN+4096         ; 8 lignes = une page
        CMP  R3, R1
        BLTU rw_l
        J    rw_b
rw_e:   POP  R7
        RET

; blocs à 2 couleurs
g_p8:   PUSH R7
        CALL grp
p8_b:   LW   R1, CNT(R4)
        ADDI R1, R1, -1
        BGE  p8_c
        POP  R7
        RET
p8_c:   SW   R1, CNT(R4)
        CALL getw
        CALL setw
        CALL getw
        SW   R1, C0(R4)
        CALL getw
        SW   R1, C1(R4)
p8_m:   CALL getw                 ; masque de 2 lignes
        LW   R7, C0(R4)
        LW   R2, C1(R4)
        LI   R5, 512              ; (R5 sert de largeur d'image, remis à SDB après)
        ADD  R1, R1, R1           ; pixel 0 : le bit de tête du masque choisit la couleur
        BLT  pa0a
        SW   R7, 0(R3)
        J    pa0b
pa0a:  SW   R2, 0(R3)
pa0b:   ADD  R1, R1, R1           ; pixel 1 : le bit de tête du masque choisit la couleur
        BLT  pa1a
        SW   R7, 1(R3)
        J    pa1b
pa1a:  SW   R2, 1(R3)
pa1b:   ADD  R1, R1, R1           ; pixel 2 : le bit de tête du masque choisit la couleur
        BLT  pa2a
        SW   R7, 2(R3)
        J    pa2b
pa2a:  SW   R2, 2(R3)
pa2b:   ADD  R1, R1, R1           ; pixel 3 : le bit de tête du masque choisit la couleur
        BLT  pa3a
        SW   R7, 3(R3)
        J    pa3b
pa3a:  SW   R2, 3(R3)
pa3b:   ADD  R1, R1, R1           ; pixel 4 : le bit de tête du masque choisit la couleur
        BLT  pa4a
        SW   R7, 4(R3)
        J    pa4b
pa4a:  SW   R2, 4(R3)
pa4b:   ADD  R1, R1, R1           ; pixel 5 : le bit de tête du masque choisit la couleur
        BLT  pa5a
        SW   R7, 5(R3)
        J    pa5b
pa5a:  SW   R2, 5(R3)
pa5b:   ADD  R1, R1, R1           ; pixel 6 : le bit de tête du masque choisit la couleur
        BLT  pa6a
        SW   R7, 6(R3)
        J    pa6b
pa6a:  SW   R2, 6(R3)
pa6b:   ADD  R1, R1, R1           ; pixel 7 : le bit de tête du masque choisit la couleur
        BLT  pa7a
        SW   R7, 7(R3)
        J    pa7b
pa7a:  SW   R2, 7(R3)
pa7b:   ADD  R3, R3, R5
        ADD  R1, R1, R1           ; pixel 0 : le bit de tête du masque choisit la couleur
        BLT  pb0a
        SW   R7, 0(R3)
        J    pb0b
pb0a:  SW   R2, 0(R3)
pb0b:   ADD  R1, R1, R1           ; pixel 1 : le bit de tête du masque choisit la couleur
        BLT  pb1a
        SW   R7, 1(R3)
        J    pb1b
pb1a:  SW   R2, 1(R3)
pb1b:   ADD  R1, R1, R1           ; pixel 2 : le bit de tête du masque choisit la couleur
        BLT  pb2a
        SW   R7, 2(R3)
        J    pb2b
pb2a:  SW   R2, 2(R3)
pb2b:   ADD  R1, R1, R1           ; pixel 3 : le bit de tête du masque choisit la couleur
        BLT  pb3a
        SW   R7, 3(R3)
        J    pb3b
pb3a:  SW   R2, 3(R3)
pb3b:   ADD  R1, R1, R1           ; pixel 4 : le bit de tête du masque choisit la couleur
        BLT  pb4a
        SW   R7, 4(R3)
        J    pb4b
pb4a:  SW   R2, 4(R3)
pb4b:   ADD  R1, R1, R1           ; pixel 5 : le bit de tête du masque choisit la couleur
        BLT  pb5a
        SW   R7, 5(R3)
        J    pb5b
pb5a:  SW   R2, 5(R3)
pb5b:   ADD  R1, R1, R1           ; pixel 6 : le bit de tête du masque choisit la couleur
        BLT  pb6a
        SW   R7, 6(R3)
        J    pb6b
pb6a:  SW   R2, 6(R3)
pb6b:   ADD  R1, R1, R1           ; pixel 7 : le bit de tête du masque choisit la couleur
        BLT  pb7a
        SW   R7, 7(R3)
        J    pb7b
pb7a:  SW   R2, 7(R3)
pb7b:   ADD  R3, R3, R5
        LI   R5, SDB
        LI   R1, WIN+4096
        CMP  R3, R1
        BLTU p8_m
        J    p8_b

; blocs en 4 carrés de 4 × 4 à 2 couleurs
g_p4:   PUSH R7
        CALL grp
p4_b:   LW   R1, CNT(R4)
        ADDI R1, R1, -1
        BLT  p4_e
        SW   R1, CNT(R4)
        CALL getw
        CALL setw
p4_l:   CALL p4q                  ; carré de gauche ; R3 finit 4 lignes plus bas
        LI   R1, -2044            ; 4 pixels à droite, 4 lignes plus haut
        ADD  R3, R3, R1
        CALL p4q                  ; carré de droite
        ADDI R3, R3, -4
        LI   R1, WIN+4096
        CMP  R3, R1
        BLTU p4_l
        J    p4_b
p4_e:   POP  R7
        RET
p4q:    PUSH R7
        CALL getw
        SW   R1, C0(R4)
        CALL getw
        SW   R1, C1(R4)
        CALL getw
        LW   R7, C0(R4)
        LW   R2, C1(R4)
        LI   R5, 512
        ADD  R1, R1, R1           ; pixel 0 : le bit de tête du masque choisit la couleur
        BLT  qa0a
        SW   R7, 0(R3)
        J    qa0b
qa0a:  SW   R2, 0(R3)
qa0b:   ADD  R1, R1, R1           ; pixel 1 : le bit de tête du masque choisit la couleur
        BLT  qa1a
        SW   R7, 1(R3)
        J    qa1b
qa1a:  SW   R2, 1(R3)
qa1b:   ADD  R1, R1, R1           ; pixel 2 : le bit de tête du masque choisit la couleur
        BLT  qa2a
        SW   R7, 2(R3)
        J    qa2b
qa2a:  SW   R2, 2(R3)
qa2b:   ADD  R1, R1, R1           ; pixel 3 : le bit de tête du masque choisit la couleur
        BLT  qa3a
        SW   R7, 3(R3)
        J    qa3b
qa3a:  SW   R2, 3(R3)
qa3b:   ADD  R3, R3, R5
        ADD  R1, R1, R1           ; pixel 0 : le bit de tête du masque choisit la couleur
        BLT  qb0a
        SW   R7, 0(R3)
        J    qb0b
qb0a:  SW   R2, 0(R3)
qb0b:   ADD  R1, R1, R1           ; pixel 1 : le bit de tête du masque choisit la couleur
        BLT  qb1a
        SW   R7, 1(R3)
        J    qb1b
qb1a:  SW   R2, 1(R3)
qb1b:   ADD  R1, R1, R1           ; pixel 2 : le bit de tête du masque choisit la couleur
        BLT  qb2a
        SW   R7, 2(R3)
        J    qb2b
qb2a:  SW   R2, 2(R3)
qb2b:   ADD  R1, R1, R1           ; pixel 3 : le bit de tête du masque choisit la couleur
        BLT  qb3a
        SW   R7, 3(R3)
        J    qb3b
qb3a:  SW   R2, 3(R3)
qb3b:   ADD  R3, R3, R5
        ADD  R1, R1, R1           ; pixel 0 : le bit de tête du masque choisit la couleur
        BLT  qc0a
        SW   R7, 0(R3)
        J    qc0b
qc0a:  SW   R2, 0(R3)
qc0b:   ADD  R1, R1, R1           ; pixel 1 : le bit de tête du masque choisit la couleur
        BLT  qc1a
        SW   R7, 1(R3)
        J    qc1b
qc1a:  SW   R2, 1(R3)
qc1b:   ADD  R1, R1, R1           ; pixel 2 : le bit de tête du masque choisit la couleur
        BLT  qc2a
        SW   R7, 2(R3)
        J    qc2b
qc2a:  SW   R2, 2(R3)
qc2b:   ADD  R1, R1, R1           ; pixel 3 : le bit de tête du masque choisit la couleur
        BLT  qc3a
        SW   R7, 3(R3)
        J    qc3b
qc3a:  SW   R2, 3(R3)
qc3b:   ADD  R3, R3, R5
        ADD  R1, R1, R1           ; pixel 0 : le bit de tête du masque choisit la couleur
        BLT  qd0a
        SW   R7, 0(R3)
        J    qd0b
qd0a:  SW   R2, 0(R3)
qd0b:   ADD  R1, R1, R1           ; pixel 1 : le bit de tête du masque choisit la couleur
        BLT  qd1a
        SW   R7, 1(R3)
        J    qd1b
qd1a:  SW   R2, 1(R3)
qd1b:   ADD  R1, R1, R1           ; pixel 2 : le bit de tête du masque choisit la couleur
        BLT  qd2a
        SW   R7, 2(R3)
        J    qd2b
qd2a:  SW   R2, 2(R3)
qd2b:   ADD  R1, R1, R1           ; pixel 3 : le bit de tête du masque choisit la couleur
        BLT  qd3a
        SW   R7, 3(R3)
        J    qd3b
qd3a:  SW   R2, 3(R3)
qd3b:   ADD  R3, R3, R5
        LI   R5, SDB
        POP  R7
        RET

; xy : R3 = place → X0, Y0 en pixels. Détruit R1, R2.
xy:     LLI  R2, 2
        SRL  R1, R3, R2
        LI   R2, 0x1F8
        AND  R1, R1, R2
        SW   R1, X0(R4)
        LLI  R2, 8
        SRL  R1, R3, R2
        LLI  R2, 0xF8
        AND  R1, R1, R2
        SW   R1, Y0(R4)
        RET
; wh : R3 = place → envoie la largeur (8 × longueur de la suite) et la hauteur 8. R2 = GCMD. Détruit R1, R7 sauvé.
wh:     LLI  R1, 31
        AND  R3, R3, R1
        ADDI R3, R3, 1
        ADD  R3, R3, R3
        ADD  R3, R3, R3
        ADD  R3, R3, R3
        SW   R3, 0(R2)
        LLI  R1, 8
        SW   R1, 0(R2)
        RET

; suites unies : FILL_RECT
g_fill: PUSH R7
        CALL grp
fl_b:   LW   R1, CNT(R4)
        ADDI R1, R1, -1
        BLT  fl_e
        SW   R1, CNT(R4)
        CALL getw
        MOV  R3, R1
        CALL getw
        SW   R1, C0(R4)
        CALL xy
        ADDI R1, R0, 6
        CALL need
        LI   R2, GCMD
        LI   R1, 0x0300
        SW   R1, 0(R2)
        LW   R1, X0(R4)
        SW   R1, 0(R2)
        LW   R1, Y0(R4)
        SW   R1, 0(R2)
        CALL wh
        LW   R1, C0(R4)
        SW   R1, 0(R2)
        J    fl_b
fl_e:   POP  R7
        RET

; suites déplacées : BLIT depuis l'image précédente
g_move: PUSH R7
        CALL grp
mv_b:   LW   R1, CNT(R4)
        ADDI R1, R1, -1
        BLT  mv_e
        SW   R1, CNT(R4)
        CALL getw
        MOV  R3, R1
        CALL getw
        SW   R1, C0(R4)
        CALL xy
        ADDI R1, R0, 7
        CALL need
        LI   R2, GCMD
        LI   R1, 0x0500
        SW   R1, 0(R2)
        LW   R7, C0(R4)           ; vecteur : dy, dx signés sur 8 bits
        LLI  R1, 8
        SLL  R7, R7, R1
        SRA  R7, R7, R1
        LW   R1, X0(R4)
        ADD  R1, R1, R7
        SW   R1, 0(R2)            ; sx
        LW   R7, C0(R4)
        LLI  R1, 8
        SRA  R7, R7, R1
        LW   R1, Y0(R4)
        ADD  R1, R1, R7
        SW   R1, 0(R2)            ; sy
        CALL wh
        LW   R1, X0(R4)
        SW   R1, 0(R2)
        LW   R1, Y0(R4)
        SW   R1, 0(R2)
        J    mv_b
mv_e:   POP  R7
        RET

; ============================================================ commandes de la carte graphique
; need : attend R1 places dans la FIFO de commandes (sinon les mots seraient perdus) et les réserve. Détruit R2.
need:   LW   R2, CRED(R4)
        SUB  R2, R2, R1
        BGE  nd_ok
nd_w:   LI   R2, GFX
        LW   R2, 2(R2)            ; GFX_FREE
        SUB  R2, R2, R1
        BLT  nd_w
nd_ok:  SW   R2, CRED(R4)
        RET

; send : envoie R2 mots à partir de l'adresse R1. Détruit R1-R3.
send:   PUSH R7
        MOV  R3, R1
        ADD  R7, R1, R2
sn_b:   PUSH R7
        ADDI R1, R0, 16           ; (16 places, même si le dernier morceau est plus court)
        CALL need
        POP  R7
        LI   R2, GCMD
sn_l:   LW   R1, 0(R3)
        SW   R1, 0(R2)
        ADDI R3, R3, 1
        CMP  R3, R7
        BEQ  sn_e
        LLI  R1, 15
        AND  R1, R1, R3
        BNE  sn_l
        J    sn_b
sn_e:   POP  R7
        RET

; finish : la table des commandes, avec les adresses de cette image. Détruit R1-R3.
finish: PUSH R7
        LI   R3, TAB
        LW   R1, PAGE(R4)         ; page 0 / 0x20 → adresse >> 16 = 0 / 2
        LLI  R2, 4
        SRL  R1, R1, R2
        SW   R1, 6(R3)            ; source = l'image finie
        LLI  R2, 2
        XOR  R1, R1, R2
        SW   R1, 1(R3)            ; cible = l'autre image de travail
        LI   R3, TAB+748
        SW   R1, 0(R3)            ; … et de nouveau à la fin : c'est là que les blocs de l'image suivante iront
        LI   R3, TAB+128
        LW   R1, DH(R4)
        SW   R1, 0(R3)            ; image affichable
        LI   R1, TAB
        LI   R2, 752
        CALL send
        LI   R1, 294       ; = 1024 - 730 : il reste au plus les 730 mots qui suivent la copie : la copie est finie
        SW   R1, FENCE(R4)
        LI   R1, 272              ; = 1024 - 752 : tout ce qui précède cette table est exécuté
        SW   R1, PRET(R4)
        POP  R7
        RET

; mktab : fabrique la table. Mots 0-21 : cible, source, copie, cible = textures ; 22-126 : 15 BLIT ; 127-131 : cible = image affichable ;
;   132-746 : 15 × (LOAD_TEX + 2 TRI_TEX) ; 747-751 : cible = image de travail suivante.
mktab:  PUSH R7
        LI   R3, TAB
        LI   R1, t_a
        LLI  R2, 22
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
        LLI  R1, 4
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
        LI   R1, t_a
        LLI  R2, 5
        CALL cpw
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

t_init: .word 0x0900, 0                          ; SET_STATE : ni Z, ni tramage
        .word 0x0100, 17, 0, 640, 360, 0x0201, 0, 0    ; l'image affichée en attendant : noire
        .word 0x0100, 2, 0, 512, 184, 0x0201, 0, 0     ; les 2 images de travail : noires
        .word 0x0100, 0, 0, 512, 184, 0x0201, 0, 0
        .word 0x0102, 2, 0, 512, 184                   ; 1re image : cible 0, source 1
t_inie:
t_a:    .word 0x0100, 0, 0, 512, 184
        .word 0x0102, 0, 0, 512, 184
        .word 0x0500, 0, 0, 320, 184, 0, 0
        .word 0x0100, 4, 0, 64, 960
t_b:    .word 0x0100, 0, 0, 640, 360

; ============================================================ lecture du flux, appels au moniteur
.include "../outils/sdstream.asm"

m_use:  .string "usage : run film.imx fichier.imv\r"
m_fs:   .string "fichier : erreur "
m_load: .string " : film\r"
m_res1: .string " : "
m_res2: .string " images, "
m_res3: .string " en retard, "
m_res4: .string " coupure(s) du son"
m_stop: .string " (arrete)"
m_err:  .string " - erreur "

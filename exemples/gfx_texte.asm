; =============================================================================
;  gfx_texte.asm : LE TEXTE 80 x 30 SUR LA CARTE GRAPHIQUE (rapport 16, etape 2)
;  (aucun texte affiche ne contient « > » suivi d'une espace : im1send.py et l'emulateur y verraient l'invite du moniteur)
;
;  Le programme n'ecrit que dans la VRAM et les registres video de la carte CPU (0x8000-0x8BFF, 0xF010-0xF017) :
;  le pont envoie les memes ecritures a la carte graphique (miroir, §5.4). Les deux ecrans doivent montrer la meme chose :
;  en 480p pixel pour pixel ; en 720p chaque case fait 16 x 24 pixels (§8.2 : un trait horizontal fait 2 lignes).
;
;  A l'ecran (les deux ecrans) :
;    ligne 0     titre
;    ligne 1     carte graphique detectee (1280x720, 640x480, ABSENTE, EN PANNE) ; etat du curseur, puis le curseur
;    lignes 2-9  les 256 caracteres de la police (32 par ligne, blanc sur noir ; a gauche le code du 1er, en hexa)
;    lignes 10-27 les 16 x 16 couleurs : encre = colonne, fond = ligne. Chaque case : « Ab » puis une espace (fond seul).
;                En mode texte la couleur vient de l'ATTRIBUT de chaque mot de VRAM {fond[15:12], encre[11:8]} ;
;                VID_COLORS (0xF013) ne sert qu'au mode graphique (im1r_video), il ne change rien ici.
;                A voir : sur la diagonale (fond = encre) la case est unie ; ailleurs 2 couleurs nettes.
;    ligne 28    un texte qui defile vers la gauche (jaune sur bleu)
;    ligne 29    le resultat
;  Deroulement : curseur FIXE pendant TFIXE images (CURSOR_CTRL = 1), puis CLIGNOTANT (CURSOR_CTRL = 3, bit 5 du compteur
;  d'images : 32 images allume, 32 eteint) ; GFX_STAT[6] (blanking vertical) doit passer a 0 puis a 1, et GFX_VFRAME
;  augmenter de 1 a ce moment-la ; texte qui defile (NDEFIL pas de PDEFIL images) ; a la fin GFX_VFRAME et VID_FRAME
;  (carte CPU) doivent avoir avance d'autant, a 1 pres (60 images/s chacune, balayages non cales).
;  Le resultat part aussi sur l'UART. Une touche (clavier USB ou terminal) : ecran efface, retour au moniteur.
;  Carte graphique absente : la demo se fait sur l'ecran de la carte CPU seul, sans verification.
;
;  Lancer : python3 outils/im1send.py exemples/gfx_texte.asm --follow     (ou « run gfx_texte.imx »)
;  Duree : TFIXE + NDEFIL x PDEFIL images = 120 + 150 x 4 = 720 images = 12 s, puis attente d'une touche.
; =============================================================================
.org 0x1100
.equ VRAM,    0x8000
.equ CURPOS,  0xF010          ; CURSOR_POS
.equ CURCTL,  0xF011          ; CURSOR_CTRL : [0] visible, [1] clignotant
.equ VIDFR,   0xF014          ; VID_FRAME de la carte CPU : +1 au debut de chaque blanking vertical
.equ GFX,     0xF0A0          ; +0 GFX_ID, +1 GFX_STAT ([5] 720p, [6] blanking vertical), +4 GFX_VFRAME
.equ LSTAT,   0xF0F0          ; LINK_STAT : [2] carte graphique prete
.equ KBD,     0xF000
.equ UART,    0xF040          ; [0] octet recu, [1] emetteur libre ; +1 donnee
.equ VARS,    0x0F00          ; variables du moniteur : +0 curseur d'ecran, +2 ligne, +3 colonne
.equ TFIXE,   120             ; images avec le curseur fixe (1 a 65535)
.equ NDEFIL,  150             ; pas du texte qui defile (1 a 65535)
.equ PDEFIL,  4               ; images par pas (1 a 255)
.equ CPOS,    142             ; case du curseur : ligne 1, colonne 62
; adresses de VRAM des lignes : ligne n = 0x8000 + 80 n
.equ L1ETAT,  0x8050          ; ligne 1, colonne 0
.equ L1CUR,   0x8078          ; ligne 1, colonne 40
.equ L2CAR,   0x80A8          ; ligne 2, colonne 8 : 1er caractere
.equ L2LAB,   0x80A2          ; ligne 2, colonne 2 : code du 1er caractere de la ligne
.equ L10,     0x8320
.equ L11,     0x8370
.equ L12,     0x83C0
.equ L28,     0x88C0
.equ L29,     0x8910

        PUSH R7
        LI   R5, vars             ; R5 = variables pendant tout le programme (les sous-programmes le gardent)
        LI   R2, CURCTL
        LW   R1, 0(R2)
        SW   R1, 0(R5)            ; CURSOR_CTRL du moniteur, rendu a la fin
        SW   R0, 1(R5)
        SW   R0, 8(R5)
        SW   R0, 13(R5)
        CALL drain                ; touches en attente (fin de la commande qui a lance le programme)
        LI   R1, m_titre
        CALL uputs
        LI   R1, m_cr
        CALL uputs

; ---- 1. la carte graphique ----
        LI   R2, LSTAT
        LW   R1, 0(R2)
        LLI  R3, 4
        AND  R1, R1, R3
        BEQ  c_abs                ; LINK_STAT[2] = 0 : pas de carte graphique
        LI   R2, GFX
        LW   R1, 0(R2)            ; GFX_ID
        SW   R1, 13(R5)
        LI   R3, 0x6F01
        CMP  R1, R3
        BNE  c_bad
        LW   R1, 1(R2)            ; GFX_STAT
        SW   R1, 2(R5)
        LLI  R1, 1
        SW   R1, 1(R5)            ; carte graphique en etat de marche
        LW   R1, 4(R2)
        SW   R1, 3(R5)            ; GFX_VFRAME au depart
        LI   R2, VIDFR
        LW   R1, 0(R2)
        SW   R1, 4(R5)            ; VID_FRAME au depart
        LI   R1, m_carte
        CALL uputs
        CALL fmt
        CALL uputs
        LI   R1, m_gstat
        CALL uputs
        LW   R1, 2(R5)
        CALL tohex
        LI   R1, hbuf
        CALL uputs
        LI   R1, m_par
        CALL uputs
        B    dessin
c_abs:  LI   R1, m_abs
        CALL uputs
        B    dessin
c_bad:  LI   R1, m_bad1
        CALL uputs
        LW   R1, 13(R5)
        CALL tohex
        LI   R1, hbuf
        CALL uputs
        LI   R1, m_bad2
        CALL uputs
        LLI  R1, 1
        SW   R1, 13(R5)           ; GFX_ID lu 0 (carte muette) : l'ecran dira quand meme EN PANNE

; ---- 2. l'ecran ----
dessin: LI   R1, m_ecran
        CALL uputs
        CALL clrscr
        LI   R1, m_titre
        LI   R2, VRAM
        LI   R3, 0x0E00           ; jaune sur noir
        CALL vput
        LI   R1, m_carte
        LI   R2, L1ETAT
        LI   R3, 0x0F00
        CALL vput
        LW   R1, 1(R5)
        TST  R1
        BEQ  d_pas
        CALL fmt                  ; « 1280x720 » ou « 640x480 »
        B    d_ec
d_pas:  LW   R1, 13(R5)
        TST  R1
        BEQ  d_abs
        LI   R1, m_panne
        B    d_ec
d_abs:  LI   R1, m_absent
d_ec:   LI   R3, 0x0F00
        CALL vput

; les 256 caracteres : caractere i en ligne 2 + i / 32, colonne 8 + 2 x (i mod 32)
        MOV  R1, R0
ch_lp:  LLI  R3, 5
        SRL  R2, R1, R3
        LLI  R3, 80
        MUL  R2, R2, R3
        LLI  R3, 31
        AND  R3, R1, R3
        ADD  R3, R3, R3
        ADD  R2, R2, R3
        LI   R3, L2CAR
        ADD  R2, R2, R3
        MOV  R3, R1
        LUI  R3, 0x0F             ; blanc sur noir
        SW   R3, 0(R2)
        INC  R1
        LI   R3, 256
        CMP  R1, R3
        BNE  ch_lp
        MOV  R1, R0               ; codes en tete de ligne : 00, 20, ... E0
lb_lp:  SW   R1, 14(R5)
        LLI  R3, 80
        MUL  R2, R1, R3
        LI   R3, L2LAB
        ADD  R2, R2, R3
        LLI  R3, 5
        SLL  R1, R1, R3
        PUSH R2
        CALL tohex
        POP  R2
        LI   R1, hbuf+2
        LI   R3, 0x0E00
        CALL vput
        LW   R1, 14(R5)
        INC  R1
        LLI  R3, 8
        CMP  R1, R3
        BNE  lb_lp

; les 16 x 16 couleurs : fond = ligne (12 + fond), encre = colonne (12 + 4 x encre)
        LI   R1, m_coul
        LI   R2, L10
        LI   R3, 0x0700
        CALL vput
        LI   R1, m_ench
        LI   R2, L11
        LI   R3, 0x0F00
        CALL vput
        MOV  R1, R0               ; fond
cg_bg:  SW   R1, 14(R5)
        LLI  R3, 80
        MUL  R2, R1, R3
        LI   R3, L12
        ADD  R2, R2, R3
        CALL hexd                 ; R1 = chiffre du fond
        LUI  R1, 0x0F
        SW   R1, 2(R2)            ; colonne 2 : numero du fond
        ADDI R2, R2, 12           ; colonne 12 : 1re case
        LW   R1, 14(R5)
        LLI  R3, 12
        SLL  R3, R1, R3           ; R3 = fond << 12
        MOV  R1, R0               ; encre
cg_fg:  LLI  R4, 8
        SLL  R4, R1, R4
        OR   R4, R4, R3           ; R4 = attribut {fond, encre} << 8
        PUSH R1
        LLI  R1, 0x41             ; « A »
        OR   R1, R1, R4
        SW   R1, 0(R2)
        LLI  R1, 0x62             ; « b »
        OR   R1, R1, R4
        SW   R1, 1(R2)
        LLI  R1, 0x20             ; espace : le fond seul
        OR   R1, R1, R4
        SW   R1, 2(R2)
        POP  R1
        ADDI R2, R2, 4
        INC  R1
        LLI  R4, 16
        CMP  R1, R4
        BNE  cg_fg
        LW   R1, 14(R5)
        INC  R1
        LLI  R3, 16
        CMP  R1, R3
        BNE  cg_bg

; ---- 3. le curseur : fixe, puis clignotant ----
        LI   R2, CURPOS
        LLI  R1, CPOS
        SW   R1, 0(R2)
        LI   R2, CURCTL
        LLI  R1, 1                ; visible, fixe
        SW   R1, 0(R2)
        LI   R1, m_cfixe
        LI   R2, L1CUR
        LI   R3, 0x0A00           ; vert clair
        CALL vput
cur_fixe: LI  R1, TFIXE            ; (etiquette pour le test de l'emulateur : curseur fixe affiche)
        CALL waitf
        LI   R2, CURCTL
        LLI  R1, 3                ; visible, clignotant
        SW   R1, 0(R2)
        LI   R1, m_cclig
        LI   R2, L1CUR
        LI   R3, 0x0A00
        CALL vput

; ---- 4. GFX_STAT[6] et GFX_VFRAME (carte graphique en marche seulement) ----
cur_clig: LW  R1, 1(R5)             ; (etiquette pour le test : curseur clignotant)
        TST  R1
        BEQ  defil
        CALL tlim                 ; chaque attente : 3 images de la carte CPU au plus
sa_lp:  LI   R2, GFX
        LW   R1, 4(R2)            ; GFX_VFRAME, lu AVANT GFX_STAT
        SW   R1, 6(R5)
        LW   R1, 1(R2)
        LLI  R3, 0x40
        AND  R1, R1, R3
        BEQ  sb_go                ; [6] = 0 : le balayage est dans l'image
        CALL tover
        BEQ  sa_lp
        LI   R1, m_e6a
        CALL errm
        B    defil
sb_go:  CALL tlim
sb_lp:  LI   R2, GFX
        LW   R1, 1(R2)
        LLI  R3, 0x40
        AND  R1, R1, R3
        BNE  sb_ok                ; [6] = 1 : le blanking vertical vient de commencer
        CALL tover
        BEQ  sb_lp
        LI   R1, m_e6b
        CALL errm
        B    defil
sb_ok:  LI   R2, GFX
        LW   R1, 4(R2)            ; GFX_VFRAME, lu APRES : il doit avoir augmente de 1
        LW   R3, 6(R5)
        SUB  R1, R1, R3
        SW   R1, 7(R5)
        LI   R1, m_vb1
        CALL uputs
        LW   R1, 7(R5)
        CALL tohex
        LI   R1, hbuf
        CALL uputs
        LI   R1, m_vb2
        CALL uputs
        LW   R1, 7(R5)
        LLI  R3, 1
        CMP  R1, R3
        BEQ  defil
        LI   R1, m_evf
        CALL errm

; ---- 5. le texte qui defile (ligne 28) ----
defil:  LI   R1, m_defil
        SW   R1, 9(R5)            ; 1er caractere affiche
        LI   R1, NDEFIL
        SW   R1, 10(R5)           ; pas restants
df_st:  LW   R1, 9(R5)
        LI   R2, L28
        LLI  R4, 80
df_c:   LW   R3, 0(R1)
        TST  R3
        BNE  df_w
        LI   R1, m_defil          ; fin du message : on repart du debut
        LW   R3, 0(R1)
df_w:   LUI  R3, 0x1E             ; jaune sur bleu
        SW   R3, 0(R2)
        ADDI R1, R1, 1
        ADDI R2, R2, 1
        ADDI R4, R4, -1
        BNE  df_c
        LW   R1, 9(R5)            ; le message avance d'un caractere
        ADDI R1, R1, 1
        LW   R3, 0(R1)
        TST  R3
        BNE  df_n
        LI   R1, m_defil
df_n:   SW   R1, 9(R5)
        LLI  R1, PDEFIL
        CALL waitf
        LW   R1, 10(R5)
        ADDI R1, R1, -1
        SW   R1, 10(R5)
        BNE  df_st

; ---- 6. GFX_VFRAME et VID_FRAME pendant la demo, resultat ----
        LW   R1, 1(R5)
        TST  R1
        BEQ  r_abs
        LI   R2, GFX
        LW   R1, 4(R2)
        LW   R3, 3(R5)
        SUB  R1, R1, R3
        SW   R1, 11(R5)           ; images de la carte graphique
        LI   R2, VIDFR
        LW   R1, 0(R2)
        LW   R3, 4(R5)
        SUB  R1, R1, R3
        SW   R1, 12(R5)           ; images de la carte CPU
        LI   R1, m_dem1
        CALL uputs
        LW   R1, 11(R5)
        CALL tohex
        LI   R1, hbuf
        CALL uputs
        LI   R1, m_dem2
        CALL uputs
        LW   R1, 12(R5)
        CALL tohex
        LI   R1, hbuf
        CALL uputs
        LI   R1, m_cr
        CALL uputs
        LW   R1, 11(R5)
        TST  R1
        BEQ  vf_bad               ; GFX_VFRAME n'a pas bouge
        LW   R3, 12(R5)
        SUB  R1, R1, R3
        ADDI R1, R1, 1            ; ecart -1, 0 ou +1  ->  0, 1 ou 2
        LLI  R3, 3
        CMP  R1, R3
        BLTU vf_ok
vf_bad: LI   R1, m_evf2
        CALL errm
vf_ok:  LW   R1, 8(R5)
        TST  R1
        BNE  r_ko
        LI   R1, m_ok
        LI   R3, 0x0A00           ; vert clair
        B    r_aff
r_ko:   LI   R1, m_ko
        LI   R3, 0x0C00           ; rouge clair
        B    r_aff
r_abs:  LI   R1, m_rabs
        LI   R3, 0x0700
r_aff:  PUSH R1
        LI   R2, L29
        CALL vput
        LI   R1, m_touche
        LI   R3, 0x0700
        CALL vput
        POP  R1
        CALL uputs
        LI   R1, m_touche
        CALL uputs
        LI   R1, m_cr
        CALL uputs

; ---- 7. une touche : ecran efface, retour au moniteur ----
        CALL getc
        CALL clrscr
        LI   R1, VARS             ; curseur d'ecran du moniteur : en haut a gauche
        SW   R0, 0(R1)
        SW   R0, 2(R1)
        SW   R0, 3(R1)
        LI   R2, CURPOS
        SW   R0, 0(R2)
        LI   R5, vars
        LW   R1, 0(R5)
        LI   R2, CURCTL
        SW   R1, 0(R2)            ; CURSOR_CTRL du moniteur
        POP  R7
        RET

; =============================================================================
;  Sous-programmes (R5 garde : variables)
; =============================================================================
; fmt : R1 = « 1280x720 » ou « 640x480 » selon GFX_STAT[5]
fmt:    LW   R1, 2(R5)
        LLI  R3, 0x20
        AND  R1, R1, R3
        BEQ  fm_480
        LI   R1, m_720
        RET
fm_480: LI   R1, m_480
        RET

; vput : chaine R1 dans la VRAM a partir de R2, attribut R3 (octet haut) ; rend R2 apres le dernier caractere
vput:   LW   R4, 0(R1)
        TST  R4
        BEQ  vp_end
        OR   R4, R4, R3
        SW   R4, 0(R2)
        ADDI R1, R1, 1
        ADDI R2, R2, 1
        B    vput
vp_end: RET

; clrscr : 2 400 espaces blanc sur noir
clrscr: LI   R1, VRAM
        LI   R2, 2400
        LI   R3, 0x0F20
cs_lp:  SW   R3, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, -1
        BNE  cs_lp
        RET

; hexd : R1 = 0 ... 15 -> R1 = chiffre hexa (ASCII) ; detruit R4
hexd:   LLI  R4, 10
        CMP  R1, R4
        BLTU hd_d
        ADDI R1, R1, 7
hd_d:   LLI  R4, 0x30
        ADD  R1, R1, R4
        RET

; tohex : R1 -> hbuf (4 chiffres hexa + 0) ; detruit R1 a R4
tohex:  PUSH R7
        PUSH R5
        MOV  R5, R1
        LI   R2, hbuf
        LLI  R3, 12
th_lp:  SRL  R1, R5, R3
        LLI  R4, 15
        AND  R1, R1, R4
        CALL hexd
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, -4
        BGE  th_lp
        POP  R5
        POP  R7
        RET

; waitf : attend R1 images de la carte CPU (VID_FRAME) ; detruit R2 a R4
waitf:  LI   R2, VIDFR
        LW   R3, 0(R2)
        ADD  R3, R3, R1
wf_lp:  LW   R4, 0(R2)
        SUB  R4, R4, R3
        TST  R4                   ; V = 0 : le signe de l'ecart seul (juste aussi quand le compteur passe 0x8000)
        BLT  wf_lp
        RET

; tlim : limite = VID_FRAME + 3 ; tover : R1 = 1 (et Z = 0) si la limite est atteinte
tlim:   LI   R2, VIDFR
        LW   R1, 0(R2)
        ADDI R1, R1, 3
        SW   R1, 5(R5)
        RET
tover:  LI   R2, VIDFR
        LW   R1, 0(R2)
        LW   R3, 5(R5)
        SUB  R1, R1, R3
        TST  R1                   ; V = 0 : le signe de l'ecart seul (juste aussi quand le compteur passe 0x8000)
        BLT  to_no
        LLI  R1, 1
        TST  R1
        RET
to_no:  MOV  R1, R0
        RET

; errm : une erreur de plus, « ERREUR : » + chaine R1 sur l'UART
errm:   PUSH R7
        LW   R2, 8(R5)
        INC  R2
        SW   R2, 8(R5)
        PUSH R1
        LI   R1, m_err
        CALL uputs
        POP  R1
        CALL uputs
        POP  R7
        RET

; uputs : chaine R1 sur l'UART (CR -> CR LF) ; detruit R1 a R4
uputs:  PUSH R7
up_lp:  LW   R2, 0(R1)
        TST  R2
        BEQ  up_end
        CALL utx
        LLI  R3, 13
        CMP  R2, R3
        BNE  up_nx
        LLI  R2, 10
        CALL utx
up_nx:  ADDI R1, R1, 1
        B    up_lp
up_end: POP  R7
        RET
utx:    PUSH R5                   ; octet R2 sur l'UART quand l'emetteur est libre
        LI   R3, UART
        LLI  R5, 2
ut_w:   LW   R4, 0(R3)
        AND  R4, R4, R5
        BEQ  ut_w
        SW   R2, 1(R3)
        POP  R5
        RET

; drain : vide les touches en attente (clavier USB et UART)
drain:  LI   R2, KBD
        LLI  R3, 1
dr_k:   LW   R1, 0(R2)
        AND  R1, R1, R3
        BEQ  dr_u
        LW   R1, 1(R2)
        B    dr_k
dr_u:   LI   R2, UART
dr_u2:  LW   R1, 0(R2)
        AND  R1, R1, R3
        BEQ  dr_end
        LW   R1, 1(R2)
        B    dr_u2
dr_end: RET

; getc : attend une touche (moniteur, table de saut 0x11) ; detruit R5
getc:   PUSH R7
        LLI  R5, 0x11
        JALR R7, R5, 0
        POP  R7
        RET

; ---- textes (ASCII : ils passent aussi par l'UART) ----
m_titre:  .string "gfx_texte : le texte 80 x 30 sur la carte graphique (rapport 16, etape 2)"
m_carte:  .string "carte graphique : "
m_720:    .string "1280x720"
m_480:    .string "640x480"
m_gstat:  .string " (GFX_STAT = "
m_par:    .string ")\r"
m_abs:    .string "carte graphique ABSENTE (LINK_STAT[2] = 0) : demo sur l'ecran de la carte CPU seulement\r"
m_absent: .string "ABSENTE"
m_panne:  .string "EN PANNE"
m_bad1:   .string "carte graphique EN PANNE : GFX_ID = "
m_bad2:   .string " au lieu de 6F01 (lancer gfx_link_test) : demo sur l'ecran de la carte CPU seulement\r"
m_ecran:  .string "a l'ecran : les 256 caracteres, les 16 x 16 couleurs, le curseur fixe puis clignotant, un texte qui defile\r"
m_coul:   .string "couleurs : encre = colonne, fond = ligne (attribut de chaque mot de VRAM)"
m_ench:   .string "fond, encre  0   1   2   3   4   5   6   7   8   9   A   B   C   D   E   F"
m_cfixe:  .string "curseur : fixe      "
m_cclig:  .string "curseur : clignotant"
m_vb1:    .string "GFX_STAT[6] vu a 0 puis a 1 ; GFX_VFRAME a augmente de "
m_vb2:    .string " au debut du blanking vertical\r"
m_dem1:   .string "pendant la demo : GFX_VFRAME +"
m_dem2:   .string ", VID_FRAME de la carte CPU +"
m_cr:     .string "\r"
m_err:    .string "ERREUR : "
m_e6a:    .string "GFX_STAT[6] reste a 1 (blanking vertical permanent)\r"
m_e6b:    .string "GFX_STAT[6] reste a 0 (pas de blanking vertical)\r"
m_evf:    .string "GFX_VFRAME devait augmenter de 1 au debut du blanking vertical\r"
m_evf2:   .string "GFX_VFRAME et VID_FRAME n'ont pas avance d'autant (60 images/s chacun, a 1 pres)\r"
m_ok:     .string "RESULTAT : OK"
m_ko:     .string "RESULTAT : ECHEC (lignes ERREUR sur l'UART)"
m_rabs:   .string "pas de carte graphique : rien a verifier"
m_touche: .string " - une touche : retour au moniteur"
m_defil:  .string "*** IM-1 : ce texte defile sur l'ecran de la carte CPU ET sur celui de la carte graphique (miroir de la VRAM) ***   "

; ---- variables : +0 CURSOR_CTRL du moniteur, +1 carte graphique en marche, +2 GFX_STAT, +3 GFX_VFRAME au depart,
;      +4 VID_FRAME au depart, +5 limite d'attente, +6 GFX_VFRAME avant le blanking, +7 ecart au blanking, +8 erreurs,
;      +9 1er caractere du texte qui defile, +10 pas restants, +11 GFX_VFRAME pendant la demo, +12 VID_FRAME pendant
;      la demo, +13 GFX_ID lu, +14 compteur de boucle
vars:   .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
hbuf:   .word 0, 0, 0, 0, 0

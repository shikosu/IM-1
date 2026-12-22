; =============================================================================
;  gfx_v2.asm : DEMO DE LA VERSION 2 DU MOTEUR GRAPHIQUE (rapport 18)
;  (aucun texte affiche ne contient « > » suivi d'une espace : im1send.py et l'emulateur y verraient l'invite du moniteur)
;  FICHIER FABRIQUE par outils/mk_gfx_v2.py (gabarit outils/gfx_v2.tpl) : ne pas le modifier a la main.
;
;  1. carte presente (GFX_ID = 0x6F01), version 2 (GFX_CAPS, 0xF0B4, = 2), auto-test de la SDRAM fini ; sinon message et fin ;
;  2. deux textures (calculees ici) et 3 listes de commandes copiees en SDRAM par la fenetre 0xE000 ;
;  3. NFR images : sol en perspective, cube texture, halo additif, panneau translucide, texte. Le CPU envoie @@NMOTS@@ mots par image ;
;     le reste est lu par la carte dans les listes (CALL) ;
;  4. controle : GFX_REJ, GFX_CERR, GFX_LOST et NCHK pixels de la derniere image, compares au modele ; RESULTAT sur l'UART et a l'ecran.
;
;  Lancer : python3 outils/im1send.py exemples/gfx_v2.asm --follow
;  Registres : R4 = VB (variables), R5 = 0xF0A0 (GFX_STAT = 1(R5), GFX_FREE = 2(R5), GFX_CMD = 3(R5), GFX_VFRAME = 4(R5), GWIN_BANK = 8(R5),
;  GFX_DISP = 9(R5), DISP_BASE_H = 10(R5), DISP_BASE_L = 11(R5), DISP_W = 12(R5), DISP_H = 13(R5), GFX_REJ = 16(R5), GFX_CERR = 18(R5),
;  GFX_LOST = 19(R5), GFX_CAPS = 20(R5)) ; R1-R3 : calculs ; R6 = pile ; R7 = adresse de retour.
; =============================================================================
.org 0x1100

.equ GFXB,    0xF0A0
.equ WIN,     0xE000
.equ STATL,   0xF0F0          ; LINK_STAT : [2] carte graphique prete
.equ TIMER,   0xF020          ; TIMER_MS
.equ UART,    0xF040
.equ VB,      0x6010
.equ TLIMV,   300             ; ms : delai maximum de l'auto-test de la SDRAM
.equ TLIMF,   400             ; ms : delai maximum d'attente d'une place dans la FIFO
.equ TIDLE,   3000            ; ms : delai maximum de la fin du dessin
;@@EQU@@
.equ V_ERR,   -16             ; bits d'echec : 2 SDRAM, 4 pixels, 8 compteurs, 16 GFX_REJ, 128 delai
.equ V_LIM,   -15
.equ V_FR,    -14             ; numero de l'image
.equ V_IDX,   -13             ; image du tour (0 a NA-1)
.equ V_MAT,   -12             ; adresse de la matrice de l'image
.equ V_BK,    -11             ; DISP_BASE_H du tampon ou l'on dessine (0 ou 4)
.equ V_N,     -10
.equ V_P720,  -9
.equ V_BAD,   -8
.equ V_VF0,   -7
.equ V_REJ,   -6

start:  PUSH R7
        LI   R4, VB
        LI   R5, GFXB
        ADDI R1, R4, -16          ; variables a 0
        LLI  R2, 15
st_z:   SW   R0, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, -1
        BGE  st_z
        LI   R1, m_titre
        CALL uputs

; ---- 1. la carte ----
        LI   R2, STATL
        LW   R1, 0(R2)
        LLI  R3, 4
        AND  R1, R1, R3
        BNE  c_pres
c_abs:  LI   R1, m_abs
        CALL uputs
        POP  R7
        RET
c_pres: LW   R1, 0(R5)            ; GFX_ID
        LI   R3, 0x6F01
        CMP  R1, R3
        BNE  c_abs
        LW   R1, 20(R5)           ; GFX_CAPS : 2 = version 2 ; l'ancienne carte repond 0
        LLI  R3, 2
        CMP  R1, R3
        BEQ  c_v2
        LI   R1, m_v1
        CALL uputs
        POP  R7
        RET
c_v2:   LI   R1, TLIMV            ; auto-test de la SDRAM : fini (GFX_STAT[8]) et juste ([4] = 1)
        CALL tlim
c_att:  LW   R1, 1(R5)
        LI   R2, 0x0100
        AND  R1, R1, R2
        BNE  c_fin
        CALL tover
        TST  R1
        BEQ  c_att
c_fin:  LW   R1, 1(R5)
        LLI  R2, 0x10
        AND  R1, R1, R2
        BNE  c_sd
        LLI  R1, 2
        SW   R1, V_ERR(R4)
        J    r_res
c_sd:   LW   R1, 1(R5)
        LLI  R2, 0x20
        AND  R1, R1, R2
        SW   R1, V_P720(R4)

; ---- 2. textures et listes, par la fenetre 0xE000 ----
        LI   R1, PTEX1            ; texture 64 x 64 : dalles 32 x 32 en damier, joints sombres
        SW   R1, 8(R5)
        LI   R3, WIN
        MOV  R2, R0               ; R2 = 64 y + x
t1_lp:  LLI  R7, 31
        AND  R1, R2, R7           ; x & 31
        BEQ  t1_j
        PUSH R3
        LLI  R3, 6
        SRL  R1, R2, R3           ; y
        POP  R3
        AND  R7, R1, R7
        BEQ  t1_j
        XOR  R1, R1, R2           ; bit 5 de x ^ y
        LLI  R7, 32
        AND  R1, R1, R7
        BEQ  t1_s
        LI   R1, 0xC618
        J    t1_e
t1_s:   LI   R1, 0x7BCF
        J    t1_e
t1_j:   LI   R1, 0x3186
t1_e:   SW   R1, 0(R3)
        INC  R3
        INC  R2
        LI   R1, 4096
        CMP  R2, R1
        BNE  t1_lp

        LI   R1, PTEX2            ; texture 32 x 32 : anneaux carres (couleur = T_ANN[max(|2x - 31|, |2y - 31|) / 4])
        SW   R1, 8(R5)
        MOV  R2, R0               ; R2 = 32 y + x
t2_lp:  LLI  R3, 31
        AND  R1, R2, R3           ; x
        CALL absd
        PUSH R1
        LLI  R3, 5
        SRL  R1, R2, R3           ; y
        CALL absd
        POP  R3
        CMP  R1, R3
        BGEU t2_m
        MOV  R1, R3
t2_m:   LLI  R3, 2
        SRL  R1, R1, R3
        LI   R3, T_ANN
        ADD  R3, R3, R1
        LW   R1, 0(R3)
        LI   R3, WIN
        ADD  R3, R3, R2
        SW   R1, 0(R3)
        INC  R2
        LI   R1, 1024
        CMP  R2, R1
        BNE  t2_lp

        LI   R1, PLIST            ; les 3 listes, a la suite
        SW   R1, 8(R5)
        LI   R1, T_LIST
        LI   R2, WIN
        LI   R3, NLIST
ls_lp:  LW   R7, 0(R1)
        SW   R7, 0(R2)
        INC  R1
        INC  R2
        DEC  R3
        BNE  ls_lp

        LI   R1, T_INIT           ; surfaces, vue, chargement des deux textures dans la memoire de texture
        LI   R2, T_INITE-T_INIT
        CALL sendtab
        CALL widle
        LW   R1, 16(R5)           ; compteurs remis a 0 par la lecture
        LW   R1, 17(R5)
        LW   R1, 18(R5)
        LW   R1, 19(R5)
        LI   R1, 640
        SW   R1, 12(R5)
        LI   R1, 360
        SW   R1, 13(R5)

; ---- 3. les images ----
        LLI  R1, 4
        SW   R1, V_BK(R4)         ; la 1re image va dans le tampon 1
        LI   R1, T_MAT
        SW   R1, V_MAT(R4)
        LW   R1, 4(R5)
        SW   R1, V_VF0(R4)
fr_lp:  LLI  R1, @@NMOTS@@
        CALL need                 ; la place pour toute l'image d'un coup
        LI   R1, 0x0100           ; SET_TARGET : le tampon cache
        SW   R1, 3(R5)
        LW   R1, V_BK(R4)
        SW   R1, 3(R5)
        SW   R0, 3(R5)
        LI   R1, T_DEB            ; W, H ; CLEAR couleur + Z ; CALL liste du sol
        LLI  R2, T_DEBE-T_DEB
        CALL sendr
        LW   R1, V_MAT(R4)        ; SET_MATRIX du cube
        LLI  R2, 13
        CALL sendr
        LI   R1, T_FIN            ; CALL liste du cube, CALL liste des textes
        LLI  R2, T_FINE-T_FIN
        CALL sendr
        LW   R1, V_FR(R4)         ; numero de l'image : 4 GLYPH (0x0B00 + caractere)
        LI   R2, 1000
        CALL chiffre
        LLI  R2, 100
        CALL chiffre
        LLI  R2, 10
        CALL chiffre
        LLI  R2, 1
        CALL chiffre
        LI   R1, 0x0701           ; SWAP p[0] = 1 : le moteur attend le blanking vertical
        SW   R1, 3(R5)
        LW   R1, V_BK(R4)
        SW   R1, 3(R5)
        SW   R0, 3(R5)
        LLI  R2, 4                ; l'autre tampon
        XOR  R1, R1, R2
        SW   R1, V_BK(R4)
        LW   R1, V_FR(R4)
        TST  R1
        BNE  fr_d
        CALL widle                ; la 1re image est prete : montrer la carte en image F16 (x2 en 720p)
        LLI  R1, 1
        LW   R2, V_P720(R4)
        TST  R2
        BEQ  fr_x1
        LLI  R1, 5
fr_x1:  SW   R1, 9(R5)
fr_d:   LW   R1, 16(R5)           ; GFX_REJ : cumule (le compteur est remis a 0 par la lecture)
        LW   R2, V_REJ(R4)
        ADD  R1, R1, R2
        SW   R1, V_REJ(R4)
        LW   R1, V_MAT(R4)        ; matrice suivante
        ADDI R1, R1, 13
        SW   R1, V_MAT(R4)
        LW   R1, V_IDX(R4)
        INC  R1
        LLI  R2, NA
        CMP  R1, R2
        BNE  fr_i
        LI   R1, T_MAT
        SW   R1, V_MAT(R4)
        MOV  R1, R0
fr_i:   SW   R1, V_IDX(R4)
        LW   R1, V_FR(R4)
        INC  R1
        SW   R1, V_FR(R4)
        LI   R2, NFR
        CMP  R1, R2
        BNE  fr_lp

; ---- 4. controle ----
        CALL widle
        LW   R1, 4(R5)
        LW   R2, V_VF0(R4)
        SUB  R1, R1, R2
        PUSH R1
        LI   R1, m_vf             ; images de la carte pendant la demo (NFR si 60 images par seconde)
        CALL uputs
        POP  R1
        CALL udec
        LI   R1, m_pour
        CALL uputs
        LI   R1, NFR
        CALL udec
        LI   R1, m_cr
        CALL uputs
        LW   R1, 16(R5)
        LW   R2, V_REJ(R4)
        ADD  R1, R1, R2
        LI   R2, REJV
        CMP  R1, R2
        BEQ  k_rej
        LLI  R2, 16
        CALL err
k_rej:  LW   R1, 18(R5)           ; GFX_CERR + GFX_LOST = 0
        LW   R2, 19(R5)
        OR   R1, R1, R2
        BEQ  k_cpt
        LLI  R2, 8
        CALL err
k_cpt:  LI   R3, T_CHK            ; pixels de la derniere image
        LLI  R1, NCHK
        SW   R1, V_N(R4)
k_lp:   LW   R1, 0(R3)
        SW   R1, 8(R5)            ; page
        LW   R2, 1(R3)
        LW   R1, 0(R2)
        LW   R2, 2(R3)
        CMP  R1, R2
        BEQ  k_ok
        LLI  R2, 4
        CALL err
k_ok:   ADDI R3, R3, 3
        LW   R1, V_N(R4)
        DEC  R1
        SW   R1, V_N(R4)
        BNE  k_lp

r_res:  LW   R1, V_ERR(R4)
        TST  R1
        BNE  r_ko
        LI   R1, m_ok
        J    r_aff
r_ko:   PUSH R1
        LI   R1, m_ko
        CALL uputs
        POP  R1
        CALL udec
        LI   R1, m_koe
r_aff:  CALL uputs
fin:    LLI  R2, 0x11             ; getc du moniteur : attend une touche
        JALR R7, R2, 0
        LI   R4, VB
        LI   R5, GFXB
        SW   R0, 9(R5)            ; GFX_DISP = 0 : la carte redevient un ecran de texte
        SW   R0, 10(R5)
        SW   R0, 11(R5)
        LI   R1, 360
        LW   R2, V_P720(R4)
        TST  R2
        BNE  f_h
        LI   R1, 480
f_h:    SW   R1, 13(R5)
        POP  R7
        RET

; =============================================================================
;  sous-programmes
; =============================================================================
; absd : R1 = |2 R1 - 31| ; detruit R3
absd:   ADD  R1, R1, R1
        LLI  R3, 31
        SUB  R1, R1, R3
        TST  R1
        BGE  ab_e
        SUB  R1, R0, R1
ab_e:   RET

; chiffre : envoie le chiffre R1 / R2 (0 a 9) en GLYPH, rend R1 = reste ; detruit R3
chiffre: DIVU R3, R1, R2
        REMU R1, R1, R2
        LI   R2, 0x0B30
        ADD  R3, R3, R2
        SW   R3, 3(R5)
        RET

; sendr : R2 mots a partir de R1 vers GFX_CMD (la place est deja reservee) ; detruit R3
sendr:  LW   R3, 0(R1)
        SW   R3, 3(R5)
        INC  R1
        DEC  R2
        BNE  sendr
        RET

; sendtab : R2 mots a partir de R1, avec controle de flux
sendtab: PUSH R7
stb_lp: PUSH R1
        PUSH R2
        LLI  R1, 1
        CALL need
        POP  R2
        POP  R1
        LW   R3, 0(R1)
        SW   R3, 3(R5)
        INC  R1
        DEC  R2
        BNE  stb_lp
        POP  R7
        RET

; need : attend GFX_FREE >= R1 (au plus TLIMF ms)
need:   PUSH R7
        SW   R1, V_N(R4)
        LI   R1, TLIMF
        CALL tlim
nd_lp:  LW   R1, 2(R5)
        LW   R2, V_N(R4)
        CMP  R1, R2
        BGEU nd_e
        CALL tover
        TST  R1
        BEQ  nd_lp
        LLI  R2, 128
        CALL err
nd_e:   POP  R7
        RET

; widle : attend GFX_STAT[1] = 0 (moteur au repos)
widle:  PUSH R7
        LI   R1, TIDLE
        CALL tlim
wi_lp:  LW   R1, 1(R5)
        LLI  R2, 2
        AND  R1, R1, R2
        BEQ  wi_e
        CALL tover
        TST  R1
        BEQ  wi_lp
        LLI  R2, 128
        CALL err
wi_e:   POP  R7
        RET

; tlim : limite = TIMER_MS + R1 ; tover : R1 = 1 si la limite est passee
tlim:   LI   R2, TIMER
        LW   R2, 0(R2)
        ADD  R2, R2, R1
        SW   R2, V_LIM(R4)
        RET
tover:  LI   R2, TIMER
        LW   R2, 0(R2)
        LW   R1, V_LIM(R4)
        SUB  R1, R2, R1
        TST  R1
        BGE  to_y
        MOV  R1, R0
        RET
to_y:   LLI  R1, 1
        RET

; err : V_ERR |= R2 ; detruit R1
err:    LW   R1, V_ERR(R4)
        OR   R1, R1, R2
        SW   R1, V_ERR(R4)
        RET

; udec : R1 en decimal sur l'UART
udec:   PUSH R7
        MOV  R3, R0
ud_lp:  LLI  R2, 10
        REMU R7, R1, R2
        PUSH R7
        INC  R3
        DIVU R1, R1, R2
        TST  R1
        BNE  ud_lp
ud_o:   POP  R2
        LLI  R1, 0x30
        ADD  R2, R2, R1
        PUSH R3
        CALL utx
        POP  R3
        DEC  R3
        BNE  ud_o
        POP  R7
        RET

; uputs : texte R1 (0 a la fin) sur l'UART ; 13 devient 13 10
uputs:  PUSH R7
up_lp:  LW   R2, 0(R1)
        TST  R2
        BEQ  up_end
        PUSH R1
        PUSH R2
        CALL utx
        POP  R2
        LLI  R3, 13
        CMP  R2, R3
        BNE  up_nx
        LLI  R2, 10
        CALL utx
up_nx:  POP  R1
        INC  R1
        J    up_lp
up_end: POP  R7
        RET
; utx : octet R2 sur l'UART ; detruit R1, R3
utx:    LI   R3, UART
        PUSH R2
        LLI  R2, 2
ut_w:   LW   R1, 0(R3)            ; UART_STATUS [1] = emetteur libre
        AND  R1, R1, R2
        BEQ  ut_w                 ; juste apres le AND : POP (= LW puis ADDI R6) change les drapeaux
        POP  R2
        SW   R2, 1(R3)
        RET

; ---- donnees ----
;@@DATA@@

m_titre: .string "gfx_v2 : demo de la version 2 du moteur graphique (rapport 18)\r"
m_abs:   .string "Carte graphique absente ou en panne (LINK_STAT, GFX_ID) : fin.\r"
m_v1:    .string "Cette carte graphique est l'ancienne version (GFX_CAPS = 0) : charger le bitstream du rapport 18.\r"
m_vf:    .string "images de la carte pendant la demo : "
m_pour:  .string " pour "
m_cr:    .string " images dessinees\r"
m_ok:    .string "RESULTAT : OK (une touche pour finir)\r"
m_ko:    .string "RESULTAT : ECHEC (code "
m_koe:   .string ", voir V_ERR ; une touche pour finir)\r"

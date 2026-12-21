; =============================================================================
;  gfx_fil.asm : DEMO « FIL DE FER » DE LA CARTE GRAPHIQUE : la commande LINE_V (rapport 04 §2 d'Irchystem, carte graphique « etape 10 »)
;  (aucun texte affiche ne contient « > » suivi d'une espace : im1send.py et l'emulateur y verraient l'invite du moniteur)
;
;  Le CPU n'envoie que des SET_MATRIX, des VERTEX et des LINE_V (plus, par image, SET_TARGET, CLEAR couleur et SWAP) : la carte transforme, projette et
;  trace. Ni projection, ni pixel cote CPU :
;    SET_VIEW   (6 mots)  : centre de l'ecran (320, 180), focale f = 400, K = 256, NEAR = 1 ;
;    SET_MATRIX (13 mots) : rotation 3 x 3 en Q2.14 + translation : une matrice par objet et par image (tables calculees par outils/mk_gfx_fil.py) ;
;    VERTEX     (5 mots)  : un sommet : la carte le transforme, le projette et le garde dans son cache de 256 sommets ;
;    LINE_V     (2 mots)  : {0x17, i0} {i1, i2} : trace i0 -> i1 (couleur de i0) puis, si i2 est different de i1, i1 -> i2 (couleur de i1) : deux aretes
;                           pour deux mots. Une ligne dont un sommet est derriere la camera, hors format ou jamais ecrit n'est pas tracee : GFX_REJ + 1.
;  Ce que la demo dessine (surface de 640 x 360 montree en x2, double tampon, 60 images/s) :
;    un CUBE en fil de fer (8 VERTEX + 6 LINE_V = 12 aretes) qui tourne sur ses trois axes (6, 9 et 3 degres par image) ;
;    une GRILLE de 5 x 5 sommets (25 VERTEX + 20 LINE_V = 40 segments), penchee, qui tourne autour de la verticale (3 degres par image) ;
;    soit 33 VERTEX et 26 LINE_V (52 lignes) par image : 254 mots envoyes par image (SET_TARGET 5, CLEAR 3, grille 178, cube 65, SWAP 3).
;
;  La carte annonce qu'elle connait LINE_V par GFX_STAT[11] = 1 (rapport 04 §2). Sur une carte qui ne l'annonce pas, 0x17 serait un code inconnu et le
;  2e mot serait lu comme une commande : le programme NE L'ENVOIE PAS, ecrit un message et rend la main (GFX_ID reste 0x6F01 : les programmes existants le
;  comparent exactement).
;
;  Ce que fait le programme :
;    1. carte presente ? (LINK_STAT[2], GFX_ID 0x6F01) ; GFX_STAT[11] = 1 ? sinon message et fin ; auto-test de la SDRAM fini (GFX_STAT[8]) ;
;    2. controle : une image fixe (image IT du cycle) dessinee dans le tampon 0, avec 3 LINE_V exprès : une ligne tracee (100 -> 101) et trois rejetees
;       (un sommet derriere la camera, un hors format). Le programme attend GFX_STAT[1] = 0, verifie GFX_REJ (RJT), GFX_CERR (0), GFX_LOST (0) et RELIT
;       par la fenetre 0xE000 (GWIN_BANK) NCHK pixels dont la valeur vient d'un rendu independant (outils/mk_gfx_fil.py) ;
;    3. la scene de controle est montree (SWAP p[0] = 0) pendant TSHOW images ;
;    4. DEMO ANIMEE en double tampon (NFR images, 5 s) : chaque image = SET_TARGET, CLEAR couleur, grille, cube, SWAP p[0] = 1. Le CPU consulte GFX_FREE
;       avant d'ecrire (controle de flux) et ne perd jamais un mot. On compte GFX_VFRAME : une image de la carte par image dessinee (60 images par
;       seconde) ; GFX_REJ de la demo doit valoir 0 (tout est devant la camera) ; on affiche les images/s et les lignes/s ;
;    5. « RESULTAT : OK » ou « RESULTAT : ECHEC (...) » a l'ecran (ligne 29) et sur l'UART ; une touche : GFX_DISP = 0 (la carte redevient un ecran de
;       texte), ecran efface, retour au moniteur.
;
;  Carte graphique absente (LINK_STAT[2] = 0) ou ne connaissant pas LINE_V (GFX_STAT[11] = 0) : message, fin (rien ne se bloque).
;  Lancer : python3 outils/im1send.py exemples/gfx_fil.asm --follow     (ou « run gfx_fil.imx »)
;  Fabriquer GFX_FIL.IMX :  python3 outils/mkimx.py exemples/gfx_fil.asm exemples/GFX_FIL.IMX
;  Fabriquer ce fichier : python3 outils/mk_gfx_fil.py  (gabarit outils/gfx_fil.tpl + tables ; --check pour verifier)
;
;  Registres : R4 = VB (variables), R5 = 0xF0A0 (GFX_ID ; GFX_STAT = 1(R5), GFX_FREE = 2(R5), GFX_CMD = 3(R5), GFX_VFRAME = 4(R5),
;  GWIN_BANK = 8(R5), GFX_DISP = 9(R5), DISP_BASE_H = 10(R5), DISP_BASE_L = 11(R5), DISP_W = 12(R5), DISP_H = 13(R5),
;  GFX_REJ = 16(R5), GFX_PIX = 17(R5), GFX_CERR = 18(R5), GFX_LOST = 19(R5)) ; R1-R3 : calculs ; R6 = pile ; R7 = adresse de retour.
;  Memoire : programme des 0x1100 (tables comprises) ; tampon de commandes CB 0x4000-0x41FF ; variables 0x6000-0x602F.
; =============================================================================
.org 0x1100

.equ GFXB,    0xF0A0
.equ WIN,     0xE000          ; fenetre sur la SDRAM de la carte graphique (page GWIN_BANK de 4 096 mots)
.equ STATL,   0xF0F0          ; LINK_STAT : [2] carte graphique prete
.equ TIMER,   0xF020          ; TIMER_MS
.equ UART,    0xF040
.equ CURCTL,  0xF011
.equ CURPOS,  0xF010
.equ IO,      0xF000          ; +0x00 KBD_STATUS, +0x01 KBD_DATA, +0x12 VID_MODE
.equ KBD,     0xF000
.equ VRAM,    0x8000
.equ VARS,    0x0F00          ; variables du moniteur : +0 curseur d'ecran, +2 ligne, +3 colonne
.equ VB,      0x6010          ; R4 : les variables vont de VB-16 (0x6000) a VB+31
.equ CB,      0x4000          ; tampon de commandes (512 mots au plus)
.equ NLINES,  52              ; lignes tracees par image (20 LINE_V de la grille, 6 du cube : 2 lignes chacun)
; durees et nombres (modifiables : le test de l'emulateur les raccourcit)
.equ NFR,     300             ; images de la demo animee
.equ TSHOW,   120             ; images de la scene de controle montree
.equ TLIMV,   300             ; ms : delai maximum de l'auto-test de la SDRAM
.equ TIDLE,   3000            ; ms : delai maximum pour qu'une serie de commandes finisse
.equ TLIMF,   400             ; ms : delai maximum d'attente d'une place dans la FIFO
.equ NA,      120              ; images par cycle
.equ IT,      25               ; image de la scene de controle
.equ NCHK,    48               ; pixels de controle relus
.equ RJT,     3                ; GFX_REJ attendu apres la scene de controle (trois lignes rejetees expres)
; variables : decalages par rapport a R4 (de -32 a 31)
.equ V_ERR,  -16              ; bits d'echec : 1 carte, 2 SDRAM, 4 pixels faux, 8 compteurs, 16 GFX_REJ, 32 images, 128 FIFO
.equ V_P720, -15              ; 1 = carte en 720p
.equ V_BP,   -14              ; ou ecrire le prochain mot dans CB
.equ V_FR,   -13              ; images dessinees
.equ V_BK,   -12              ; DISP_BASE_H du tampon ou l'on dessine (0 ou 4)
.equ V_LIM,  -11              ; limite d'attente (TIMER_MS)
.equ V_T0,   -10              ; TIMER_MS au depart de la demo
.equ V_N0,   -9               ; GFX_VFRAME au depart de la demo
.equ V_BAD,  -7               ; pixels faux
.equ V_TMP,  -6               ; temporaire
.equ V_TMP2, -5               ; temporaire (pointeur dans CHK ; reste de la division de rate)
.equ V_CSR,  -4               ; CURSOR_CTRL du moniteur
.equ V_NCK,  -3               ; points restant a controler
.equ V_STAT, -2               ; GFX_STAT au depart
.equ V_IDX,  0                ; numero d'image du cycle (0 a NA-1)
.equ V_VF1,  1                ; images de la carte pendant la demo
.equ V_MS,   2                ; duree de la demo (ms)
.equ V_NLN,  3                ; lignes envoyees pendant la demo
.equ V_FPS,  4                ; demo : images/s x 10
.equ V_LPS,  5                ; demo : lignes/s
.equ V_RE,   6                ; GFX_REJ lu

start:  PUSH R7
        LI   R4, VB
        LI   R5, GFXB
        ADDI R1, R4, -16          ; variables a 0 : de VB-16 a VB+31
        LLI  R2, 47
st_z:   SW   R0, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, -1
        BGE  st_z
        LI   R1, CB
        SW   R1, V_BP(R4)
        CALL drain                ; touches en attente (fin de la commande qui a lance le programme)
        LI   R1, m_titre
        CALL uputs
        LI   R1, m_cr
        CALL uputs

; ---- 1. la carte graphique est-elle la ? ----
        LI   R2, STATL
        LW   R1, 0(R2)
        LLI  R3, 4
        AND  R1, R1, R3
        BNE  c_pres
        LI   R1, m_abs
        CALL puts                 ; (moniteur : ecran et UART)
        POP  R7
        RET
c_pres: LW   R1, 0(R5)            ; GFX_ID
        LI   R3, 0x6F01
        CMP  R1, R3
        BEQ  c_id
        PUSH R1
        LI   R1, m_bad1
        CALL puts
        POP  R1
        CALL phex
        LI   R1, m_bad2
        CALL puts
        POP  R7
        RET
c_id:   LW   R1, 1(R5)            ; GFX_STAT[11] : la carte connait-elle LINE_V ? (rapport 04 §2) : sinon 0x17 serait un code inconnu
        LI   R3, 0x0800
        AND  R1, R1, R3
        BNE  c_lv
        LI   R1, m_nolv
        CALL puts
        POP  R7
        RET
c_lv:   LI   R2, CURCTL           ; le curseur de texte est cache (il se verrait par-dessus l'image)
        LW   R1, 0(R2)
        SW   R1, V_CSR(R4)
        SW   R0, 0(R2)
        CALL clrscr
        LI   R1, m_titre
        LI   R2, VRAM
        LI   R3, 0x0E00
        CALL vput
        LI   R1, m_id
        CALL uputs
        CALL waitfin              ; R1 = 1 si GFX_STAT[8] = 1 dans les TLIMV ms
        TST  R1
        BNE  c_fin
        LI   R1, m_nofin
        LLI  R2, 2
        CALL x_err
        J    r_res
c_fin:  LW   R1, 1(R5)
        SW   R1, V_STAT(R4)
        LLI  R3, 0x20
        AND  R1, R1, R3
        BEQ  c_480
        LLI  R1, 1
        SW   R1, V_P720(R4)
        LI   R1, m_f720
        J    c_pf
c_480:  LI   R1, m_f480
c_pf:   CALL uputs
        LW   R1, V_STAT(R4)
        LI   R3, 0x0210           ; [4] SDRAM prete, [9] erreur d'auto-test
        AND  R2, R1, R3
        LLI  R3, 0x10
        CMP  R2, R3
        BEQ  c_sd
        LI   R1, m_sdko
        LLI  R2, 2
        CALL x_err
        J    r_res
c_sd:   CALL x_init               ; tampon 1 noir, vue, etat, affichage de la carte en image F16
        CALL x_scene              ; 2. scene de test, controle
        LW   R1, V_ERR(R4)
        TST  R1
        BNE  r_res                ; le moteur 3D ne fait pas ce qu'on lui demande : inutile de continuer
        CALL x_show               ; 3. la scene de test est montree
        CALL x_anim               ; 4. demo animee

; ---- 6. resultat ----
r_res:  LW   R1, 19(R5)           ; GFX_LOST : aucun mot ne doit avoir ete perdu
        TST  R1
        BEQ  r_lost
        PUSH R1
        LI   R1, m_e_lost
        LLI  R2, 8
        CALL x_err
        POP  R1
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
r_lost: LW   R1, V_ERR(R4)
        TST  R1
        BNE  r_ko
        LI   R1, m_ok
        LI   R3, 0x0A00           ; vert clair
        J    r_aff
r_ko:   CALL x_why                ; la liste des echecs sur l'UART
        LI   R1, m_ko
        LI   R3, 0x0C00           ; rouge clair
r_aff:  PUSH R1
        LI   R2, VRAM+2320        ; ligne 29
        CALL vput
        LI   R1, m_touche
        LI   R3, 0x0F00
        CALL vput
        POP  R1
        CALL uputs
        LI   R1, m_touche
        CALL uputs
        LI   R1, m_cr
        CALL uputs

; ---- une touche : la carte redevient un ecran de texte, retour au moniteur ----
        CALL getc
x_exit: SW   R0, 9(R5)            ; GFX_DISP = 0 : modes herites (texte)
        SW   R0, 10(R5)           ; DISP_BASE_H = 0
        SW   R0, 11(R5)
        LI   R1, 640
        SW   R1, 12(R5)           ; DISP_W, DISP_H : valeurs du reset
        LW   R1, V_P720(R4)
        TST  R1
        BEQ  ex_480
        LI   R1, 360
        J    ex_h
ex_480: LI   R1, 480
ex_h:   SW   R1, 13(R5)
        CALL textscr              ; mode texte, ecran efface, curseur du moniteur en haut a gauche
        LW   R1, V_CSR(R4)
        LI   R2, CURCTL
        SW   R1, 0(R2)
        POP  R7
        RET
; =============================================================================
;  1. le tampon 1 est efface (noir), vue et etat du moteur 3D, puis la carte montre le tampon 1 en image F16 + texte par-dessus
; =============================================================================
x_init: PUSH R7
        LI   R1, m_s1
        CALL x_msg
        LI   R1, T_INIT           ; SET_TARGET couleur (tampon 1) et Z, SET_STATE 0x0F, SET_VIEW, CLEAR couleur + Z
        LI   R2, T_INITE-T_INIT
        CALL sendtab
        LI   R1, TIDLE
        CALL widle
        LW   R1, 16(R5)           ; GFX_REJ, GFX_PIX, GFX_CERR, GFX_LOST remis a 0 (la lecture les efface)
        LW   R1, 17(R5)
        LW   R1, 18(R5)
        LW   R1, 19(R5)
        LI   R1, 640
        SW   R1, 12(R5)           ; DISP_W
        LI   R1, 360
        SW   R1, 13(R5)           ; DISP_H
        SW   R0, 11(R5)           ; DISP_BASE_L
        LLI  R1, 4
        SW   R1, 10(R5)           ; DISP_BASE_H : tampon 1 (noir)
        LLI  R1, 9                ; GFX_DISP : image F16 x1 + texte par-dessus (480p : 640 x 360 au centre)
        LW   R2, V_P720(R4)
        TST  R2
        BEQ  xi_d
        LLI  R1, 13               ; 720p : x2 (640 x 360 devient 1280 x 720)
xi_d:   SW   R1, 9(R5)
        LLI  R1, 3
        CALL wvf                  ; la recopie des registres d'affichage se fait au blanking vertical
        POP  R7
        RET


; =============================================================================
;  2. la scene de controle : une image fixe dans le tampon 0, puis controle du moteur, des compteurs et de NCHK pixels relus
; =============================================================================
x_scene: PUSH R7
        LI   R1, m_s2
        CALL x_msg
        LI   R1, T_TEST
        LI   R2, T_TESTE-T_TEST
        CALL sendtab
        LI   R1, TIDLE
        CALL widle                ; GFX_STAT[1] = 0 : le moteur a fini
        LI   R1, m_ck1
        CALL uputs
        ; moteur au repos : GFX_STAT[1] = 0 et [2] = 1 (FIFO vide)
        LW   R1, 1(R5)
        LLI  R2, 6
        AND  R1, R1, R2
        LLI  R2, 4
        CMP  R1, R2
        BEQ  sc_s
        LI   R1, m_e_st
        LLI  R2, 8
        CALL x_err
sc_s:   LW   R1, 1(R5)            ; GFX_STAT[10] : aucun mot perdu
        LI   R2, 0x0400
        AND  R1, R1, R2
        BEQ  sc_l
        LI   R1, m_e_st10
        LLI  R2, 8
        CALL x_err
sc_l:   LW   R1, 16(R5)           ; GFX_REJ : les trois lignes rejetees expres (la grille et le cube n'en rejettent aucune)
        LI   R2, RJT
        CMP  R1, R2
        BEQ  sc_p
        PUSH R1
        LI   R1, m_e_rej
        LLI  R2, 16
        CALL x_err
        POP  R1
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
sc_p:   LW   R1, 18(R5)           ; GFX_CERR : aucune commande inconnue (LINE_V est connu)
        TST  R1
        BEQ  sc_c
        PUSH R1
        LI   R1, m_e_cerr
        LLI  R2, 8
        CALL x_err
        POP  R1
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
sc_c:   ; les pixels
        LI   R1, CHK
        SW   R1, V_TMP2(R4)
        LI   R1, NCHK
        SW   R1, V_NCK(R4)
ck_lp:  LW   R3, V_TMP2(R4)
        LW   R1, 0(R3)            ; x
        LW   R2, 1(R3)            ; y
        CALL rdpix                ; R1 = pixel lu (tampon 0)
        LW   R3, V_TMP2(R4)
        LW   R2, 2(R3)            ; attendu
        CMP  R1, R2
        BEQ  ck_ok
        CALL ck_bad
ck_ok:  LW   R3, V_TMP2(R4)
        ADDI R3, R3, 3
        SW   R3, V_TMP2(R4)
        LW   R1, V_NCK(R4)
        ADDI R1, R1, -1
        SW   R1, V_NCK(R4)
        BNE  ck_lp
        LI   R1, m_ck2
        CALL uputs
        LW   R1, V_BAD(R4)
        CALL udec
        LI   R1, m_ck3
        CALL uputs
        LW   R1, 19(R5)           ; GFX_LOST : aucun mot perdu
        TST  R1
        BEQ  sc_e
        PUSH R1
        LI   R1, m_e_lost
        LLI  R2, 8
        CALL x_err
        POP  R1
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
sc_e:   POP  R7
        RET

; ck_bad : R1 = lu, R2 = attendu ; (x, y) = les 2 mots de CHK a V_TMP2 ; compte, et detaille les 4 premiers
ck_bad: PUSH R7
        PUSH R1
        PUSH R2
        LW   R1, V_ERR(R4)
        LLI  R2, 4
        OR   R1, R1, R2
        SW   R1, V_ERR(R4)
        LW   R1, V_BAD(R4)
        INC  R1
        SW   R1, V_BAD(R4)
        LLI  R2, 5
        CMP  R1, R2
        BGEU cb_end
        LI   R1, m_e_pix
        CALL uputs
        LW   R3, V_TMP2(R4)
        LW   R1, 0(R3)
        CALL udec
        LI   R1, m_virg
        CALL uputs
        LW   R3, V_TMP2(R4)
        LW   R1, 1(R3)
        CALL udec
        LI   R1, m_att
        CALL uputs
        LW   R3, V_TMP2(R4)
        LW   R1, 2(R3)
        CALL x_hx
        LI   R1, m_lu
        CALL uputs
        LW   R1, 1(R6)            ; lu (empile en premier : sous R2)
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
cb_end: POP  R2
        POP  R1
        POP  R7
        RET

; rdpix : R1 = x, R2 = y (tampon 0, 640 pixels par ligne) -> R1 = mot lu par la fenetre 0xE000 (page GWIN_BANK, 4 096 mots)
rdpix:  PUSH R7
        LI   R3, 640
        MULHU R7, R2, R3          ; y x 640 sur 32 bits : R7 = poids fort
        MUL  R2, R2, R3
        ADD  R2, R2, R1           ; + x
        CMP  R2, R1
        BGEU rp_nc
        INC  R7                   ; retenue
rp_nc:  LLI  R3, 12
        SRL  R1, R2, R3
        LLI  R3, 4
        SLL  R7, R7, R3
        OR   R1, R1, R7           ; numero de page = A16 >> 12
        SW   R1, 8(R5)            ; GWIN_BANK
        LI   R3, 0x0FFF
        AND  R2, R2, R3
        LI   R3, WIN
        ADD  R2, R2, R3
        LW   R1, 0(R2)
        POP  R7
        RET



; =============================================================================
;  3. la scene de test est montree : SWAP p[0] = 0 (tampon 0), TSHOW images de la carte
; =============================================================================
x_show: PUSH R7
        LI   R1, m_s3
        CALL x_msg
        LI   R1, T_SW0
        LI   R2, T_SW0E-T_SW0
        CALL sendtab
        LI   R1, 100
        CALL widle
        LI   R1, TSHOW
        CALL wvf
        POP  R7
        RET

; =============================================================================
;  4. la demo animee : NFR images en double tampon, un cube et une grille en fil de fer
; =============================================================================
x_anim: PUSH R7
        LI   R1, m_s4
        CALL x_msg
        LLI  R1, 4
        SW   R1, V_BK(R4)         ; on dessine dans le tampon 1 (le tampon 0 est montre)
        LW   R1, 16(R5)           ; GFX_REJ remis a 0
        LW   R1, 4(R5)
        SW   R1, V_N0(R4)
        LI   R2, TIMER
        LW   R1, 0(R2)
        SW   R1, V_T0(R4)
fr_lp:  CALL x_frame
        LW   R1, V_FR(R4)
        INC  R1
        SW   R1, V_FR(R4)
        LI   R2, NFR
        CMP  R1, R2
        BNE  fr_lp
        LI   R1, TIDLE
        CALL widle                ; la derniere image est montree
        LW   R1, 4(R5)
        LW   R2, V_N0(R4)
        SUB  R1, R1, R2
        SW   R1, V_VF1(R4)        ; images de la carte pendant la demo
        LI   R2, TIMER
        LW   R1, 0(R2)
        LW   R2, V_T0(R4)
        SUB  R1, R1, R2
        SW   R1, V_MS(R4)
        LW   R1, 16(R5)           ; GFX_REJ de la demo : 0 (tout est devant la camera et dans le format S12.4)
        SW   R1, V_RE(R4)
        TST  R1
        BEQ  xa_r
        LI   R1, m_e_rej2
        LLI  R2, 16
        CALL x_err
        LW   R1, V_RE(R4)
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
xa_r:   ; images/s x 10 = GFX_VFRAME x 10 x 1000 / ms ; lignes/s = NLINES x images x 1000 / ms
        LW   R1, V_VF1(R4)
        LLI  R2, 10
        MUL  R1, R1, R2
        LW   R2, V_MS(R4)
        CALL rate
        SW   R1, V_FPS(R4)
        LW   R1, V_NLN(R4)
        LW   R2, V_MS(R4)
        CALL rate
        SW   R1, V_LPS(R4)
        ; compte rendu sur l'UART
        LI   R1, m_a1
        CALL uputs
        LW   R1, V_FR(R4)
        CALL udec
        LI   R1, m_a2
        CALL uputs
        LW   R1, V_VF1(R4)
        CALL udec
        LI   R1, m_a3
        CALL uputs
        LW   R1, V_MS(R4)
        CALL udec
        LI   R1, m_a4
        CALL uputs
        LW   R1, V_FPS(R4)
        CALL udec1
        LI   R1, m_a5
        CALL uputs
        LW   R1, V_LPS(R4)
        CALL udec
        LI   R1, m_a6
        CALL uputs
        LW   R1, V_RE(R4)
        CALL udec
        LI   R1, m_a7
        CALL uputs
        LW   R1, V_VF1(R4)        ; une image de la carte par image dessinee : NFR <= VFRAME <= NFR + NFR/8 + 4
        LI   R2, NFR
        CMP  R1, R2
        BLTU xa_bad
        LLI  R3, 3
        SRL  R3, R2, R3
        ADD  R2, R2, R3
        ADDI R2, R2, 4
        CMP  R1, R2
        BGT  xa_bad
        LI   R1, m_a_ok
        CALL uputs
        POP  R7
        RET
xa_bad: LI   R1, m_e_fr
        LLI  R2, 32
        CALL x_err
        POP  R7
        RET

; x_frame : une image : commandes dans CB, envoyees d'un bloc (flux controle par GFX_FREE dans sendtab), SWAP p[0] = 1
;   SET_TARGET couleur (tampon V_BK), CLEAR couleur, grille (SET_MATRIX, 25 VERTEX, 20 LINE_V), cube (SET_MATRIX, 8 VERTEX, 6 LINE_V), SWAP  (254 mots)
x_frame: PUSH R7
        MOV  R1, R0
        LW   R2, V_BK(R4)
        CALL psett
        LI   R1, T_CLR
        LLI  R2, T_CLRE-T_CLR
        CALL pcopy
        LI   R1, T_MG             ; grille
        CALL pmat
        LI   R1, T_VG
        LI   R2, T_VGE-T_VG
        CALL pcopy
        LI   R1, T_LG
        LI   R2, T_LGE-T_LG
        CALL pcopy
        LI   R1, T_MC             ; cube
        CALL pmat
        LI   R1, T_VC
        LI   R2, T_VCE-T_VC
        CALL pcopy
        LI   R1, T_LC
        LI   R2, T_LCE-T_LC
        CALL pcopy
        LI   R1, 0x0701           ; SWAP p[0] = 1 : le moteur attend le blanking vertical
        CALL pw
        LW   R1, V_BK(R4)
        CALL pw
        MOV  R1, R0
        CALL pw
        CALL flush
        LW   R1, V_NLN(R4)        ; 52 lignes par image
        LI   R2, NLINES
        ADD  R1, R1, R2
        SW   R1, V_NLN(R4)
        LW   R1, V_BK(R4)
        LLI  R2, 4
        XOR  R1, R1, R2
        SW   R1, V_BK(R4)         ; l'autre tampon
        CALL nextidx              ; image suivante du cycle
        POP  R7
        RET

; nextidx : V_IDX = V_IDX + 1 (modulo NA)
nextidx: LW  R1, V_IDX(R4)
        INC  R1
        LLI  R2, NA
        CMP  R1, R2
        BNE  ni_s
        MOV  R1, R0
ni_s:   SW   R1, V_IDX(R4)
        RET

; pmat : R1 = table des matrices (13 mots par image) : le SET_MATRIX de l'image V_IDX dans CB
pmat:   PUSH R7
        LW   R2, V_IDX(R4)
        LLI  R3, 13
        MUL  R2, R2, R3
        ADD  R1, R1, R2           ; adresse de la ligne de l'image V_IDX
        LLI  R2, 13
        CALL pcopy
        POP  R7
        RET

; psett : R1 = 0 (cible couleur) ou 2 (source), R2 = DISP_BASE_H de la surface : SET_TARGET d'une surface de 640 x 360 dans CB
psett:  PUSH R7
        PUSH R2
        LI   R2, 0x0100
        OR   R1, R1, R2
        CALL pw
        POP  R1
        CALL pw
        MOV  R1, R0
        CALL pw
        LI   R1, 640
        CALL pw
        LI   R1, 360
        CALL pw
        POP  R7
        RET

; rate : R1 = n, R2 = ms -> R1 = n x 1000 / ms (65 535 au plus) ; ms ramene sous 6 000 par des demi-tours (n et ms divises par 2)
rate:   PUSH R7
rt_s:   LI   R3, 6000
        CMP  R2, R3
        BLTU rt_a
        LLI  R3, 1
        SRL  R1, R1, R3
        SRL  R2, R2, R3
        J    rt_s
rt_a:   TST  R2
        BNE  rt_b
        LLI  R2, 1
rt_b:   SW   R2, V_TMP(R4)        ; diviseur
        REMU R3, R1, R2           ; reste
        DIVU R1, R1, R2           ; quotient
        SW   R3, V_TMP2(R4)
        LLI  R2, 65
        CMP  R1, R2
        BGEU rt_sat               ; quotient > 64 : le resultat depasserait 65 535
        CALL rt_d                 ; trois chiffres apres la virgule : R1 = R1 x 10 + chiffre
        CALL rt_d
        CALL rt_d
        POP  R7
        RET
rt_sat: LI   R1, 0xFFFF
        POP  R7
        RET
rt_d:   PUSH R7
        LW   R3, V_TMP2(R4)       ; reste
        LLI  R2, 10
        MUL  R3, R3, R2           ; reste x 10
        LW   R2, V_TMP(R4)        ; diviseur
        REMU R7, R3, R2
        SW   R7, V_TMP2(R4)
        DIVU R3, R3, R2           ; chiffre
        LLI  R2, 10
        MUL  R1, R1, R2
        ADD  R1, R1, R3
        POP  R7
        RET

; udec1 : R1 = nombre x 10 -> « partie entiere , un chiffre » sur l'UART
udec1:  PUSH R7
        PUSH R1
        LLI  R2, 10
        DIVU R1, R1, R2
        CALL udec
        LI   R1, m_pt
        CALL uputs
        POP  R1
        LLI  R2, 10
        REMU R1, R1, R2
        CALL udec
        POP  R7
        RET

; =============================================================================
;  les commandes : tampon CB, envoi avec controle de flux
; =============================================================================
; pw : R1 = mot ajoute dans CB ; detruit R2
pw:     LW   R2, V_BP(R4)
        SW   R1, 0(R2)
        INC  R2
        SW   R2, V_BP(R4)
        RET

; pcopy : R1 = adresse, R2 = nombre de mots recopies dans CB
pcopy:  PUSH R7
        LW   R3, V_BP(R4)
pcp_l:  LW   R7, 0(R1)
        SW   R7, 0(R3)
        INC  R1
        INC  R3
        DEC  R2
        BNE  pcp_l
        SW   R3, V_BP(R4)
        POP  R7
        RET

; flush : envoie CB a la carte (jusqu'a V_BP), puis CB est vide
flush:  PUSH R7
        LI   R1, CB
        LW   R2, V_BP(R4)
        SUB  R2, R2, R1
        CALL sendtab
        LI   R1, CB
        SW   R1, V_BP(R4)
        POP  R7
        RET

; sendtab : R1 = adresse des mots, R2 = nombre de mots -> GFX_CMD, par paquets de 32 au plus ; avant chaque paquet on attend
; que GFX_FREE (places libres dans la FIFO de 1 024 mots) soit >= au paquet : aucun mot n'est jamais perdu
sendtab: PUSH R7
stb_lp: TST  R2
        BEQ  stb_end
        LLI  R3, 32
        CMP  R2, R3
        BGEU stb_c
        MOV  R3, R2
stb_c:  SUB  R2, R2, R3
        PUSH R1
        PUSH R2
        PUSH R3
        MOV  R1, R3
        CALL need
        POP  R3
        POP  R2
        POP  R1
stb_w:  LW   R7, 0(R1)
        SW   R7, 3(R5)            ; GFX_CMD
        INC  R1
        DEC  R3
        BNE  stb_w
        J    stb_lp
stb_end: POP R7
        RET

; need : attend que GFX_FREE >= R1 (au plus TLIMF ms : sinon le bit 128 de V_ERR et on continue)
need:   LW    R2, 2(R5)
        CMP   R2, R1
        BGEU  nd_r                ; assez de places (le cas courant)
        PUSH  R7
        SW    R1, V_TMP(R4)
        LI    R1, TLIMF
        CALL  tlim
nd_lp:  LW    R1, V_TMP(R4)
        LW    R2, 2(R5)
        CMP   R2, R1
        BGEU  nd_e
        CALL  tover
        TST   R1
        BEQ   nd_lp
        LW    R1, V_ERR(R4)
        LLI   R2, 128
        OR    R1, R1, R2
        SW    R1, V_ERR(R4)
nd_e:   POP   R7
nd_r:   RET

; widle : attend GFX_STAT[1] = 0 (moteur au repos) pendant R1 ms au plus ; R1 = 1 si au repos (sinon bit 128 de V_ERR)
widle:  PUSH R7
        CALL tlim
wi_lp:  LW   R1, 1(R5)
        LLI  R2, 2
        AND  R1, R1, R2
        BEQ  wi_ok
        CALL tover
        TST  R1
        BEQ  wi_lp
        LI   R1, m_e_idle
        LLI  R2, 128
        CALL x_err
        MOV  R1, R0
        POP  R7
        RET
wi_ok:  LLI  R1, 1
        POP  R7
        RET

; =============================================================================
;  temps et attentes
; =============================================================================
; tlim : limite = TIMER_MS + R1 ; tover : R1 = 1 si la limite est atteinte, 0 sinon
tlim:   LI   R2, TIMER
        LW   R2, 0(R2)
        ADD  R2, R2, R1
        SW   R2, V_LIM(R4)
        RET
tover:  LI   R2, TIMER
        LW   R1, 0(R2)
        LW   R3, V_LIM(R4)
        SUB  R1, R1, R3
        TST  R1                   ; V = 0 : le signe de l'ecart seul (juste aussi quand le compteur passe 0x8000)
        BLT  to_no
        LLI  R1, 1
        RET
to_no:  MOV  R1, R0
        RET

; waitfin : attend GFX_STAT[8] (auto-test fini) au plus TLIMV ms ; R1 = 1 si fini
waitfin: PUSH R7
        LI   R1, TLIMV
        CALL tlim
wf_lp:  LW   R1, 1(R5)
        LI   R2, 0x0100
        AND  R1, R1, R2
        BNE  wf_ok
        CALL tover
        TST  R1
        BEQ  wf_lp
        MOV  R1, R0
        POP  R7
        RET
wf_ok:  LLI  R1, 1
        POP  R7
        RET

; wvf : attend R1 images de la carte (GFX_VFRAME) ; au plus 17 ms par image + 100 ms
wvf:    PUSH R7
        PUSH R1
        LW   R3, 4(R5)
        ADD  R3, R3, R1
        SW   R3, V_TMP(R4)        ; GFX_VFRAME a atteindre
        POP  R1
        LLI  R3, 17
        MUL  R1, R1, R3
        LLI  R3, 100
        ADD  R1, R1, R3
        CALL tlim
wv_lp:  LW   R1, 4(R5)
        LW   R3, V_TMP(R4)
        SUB  R1, R1, R3
        TST  R1                   ; V = 0 : le signe de l'ecart seul (juste aussi quand le compteur passe 0x8000)
        BGE  wv_ok
        CALL tover
        TST  R1
        BEQ  wv_lp
        LI   R1, m_e_vf
        LLI  R2, 32
        CALL x_err
wv_ok:  POP  R7
        RET

; =============================================================================
;  sous-programmes communs (ecran, UART, moniteur)
; =============================================================================
; x_msg : R1 = message : sur l'UART, et ligne 28 de l'ecran (ligne effacee d'abord)
x_msg:  PUSH R7
        PUSH R1
        CALL uputs
        LI   R1, m_cr
        CALL uputs
        LI   R1, VRAM+2240
        LLI  R2, 80
        LI   R3, 0x0F20
xm_lp:  SW   R3, 0(R1)
        INC  R1
        DEC  R2
        BNE  xm_lp
        POP  R1
        LI   R2, VRAM+2240
        LI   R3, 0x0E00
        CALL vput
        POP  R7
        RET

; x_err : R1 = message, R2 = bit d'echec : « ERREUR : message » sur l'UART, V_ERR |= R2
x_err:  PUSH R7
        LW   R3, V_ERR(R4)
        OR   R3, R3, R2
        SW   R3, V_ERR(R4)
        PUSH R1
        LI   R1, m_err
        CALL uputs
        POP  R1
        CALL uputs
        POP  R7
        RET

; x_why : liste des echecs sur l'UART (selon V_ERR)
x_why:  PUSH R7
        LI   R1, m_w0
        CALL uputs
        LW   R1, V_ERR(R4)
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
        POP  R7
        RET

; x_hx : R1 en hexadecimal (4 chiffres) puis une espace sur l'UART
x_hx:   PUSH R7
        CALL tohex
        LI   R1, hbuf
        CALL uputs
        LI   R1, m_sp
        CALL uputs
        POP  R7
        RET

; vput : chaine R1 dans la VRAM a partir de R2, attribut R3 (octet haut) ; rend R2 apres le dernier caractere
vput:   LW   R5, 0(R1)
        TST  R5
        BEQ  vp_end
        OR   R5, R5, R3
        SW   R5, 0(R2)
        ADDI R1, R1, 1
        ADDI R2, R2, 1
        J    vput
vp_end: LI   R5, GFXB
        RET

; vdec : R1 en decimal dans la VRAM a partir de R2, attribut R3 ; rend R2 apres le dernier chiffre ; R5 = GFXB au retour
vdec:   PUSH R7
        SW   R3, V_TMP2(R4)       ; attribut
        MOV  R3, R0
        LLI  R5, 10
vd_lp:  REMU R7, R1, R5
        PUSH R7
        ADDI R3, R3, 1
        DIVU R1, R1, R5
        TST  R1
        BNE  vd_lp
        MOV  R7, R3               ; nombre de chiffres
vd_o:   POP  R1
        LLI  R3, 0x30
        ADD  R1, R1, R3
        LW   R3, V_TMP2(R4)
        OR   R1, R1, R3
        SW   R1, 0(R2)
        INC  R2
        DEC  R7
        BNE  vd_o
        POP  R7
        LI   R5, GFXB
        RET

; clrscr : 2 400 espaces blanc sur noir
clrscr: LI   R1, VRAM
        LI   R2, 2400
        LI   R3, 0x0F20
cs_lp:  SW   R3, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, -1
        BNE  cs_lp
        RET

; tohex : R1 -> hbuf (4 chiffres hexa + 0) ; detruit R1 a R3 (R7 est sauve : on s'en sert, sans appel)
tohex:  PUSH R7
        PUSH R5
        MOV  R2, R1
        LI   R3, hbuf
        LLI  R5, 12
th_lp:  SRL  R1, R2, R5
        LLI  R7, 15
        AND  R1, R1, R7
        LLI  R7, 10
        CMP  R1, R7
        BLTU th_d
        ADDI R1, R1, 7
th_d:   LLI  R7, 0x30
        ADD  R1, R1, R7
        SW   R1, 0(R3)
        ADDI R3, R3, 1
        ADDI R5, R5, -4
        BGE  th_lp
        POP  R5
        POP  R7
        RET

; uputs : chaine R1 sur l'UART (CR -> CR LF) ; detruit R1 a R3 ; garde R5
uputs:  PUSH R7
up_lp:  LW   R2, 0(R1)
        TST  R2
        BEQ  up_end
        PUSH R1
        CALL utx
        POP  R1
        LLI  R3, 13
        CMP  R2, R3
        BNE  up_nx
        PUSH R1
        LLI  R2, 10
        CALL utx
        POP  R1
up_nx:  ADDI R1, R1, 1
        J    up_lp
up_end: POP  R7
        RET
utx:    PUSH R5                   ; octet R2 sur l'UART quand l'emetteur est libre ; detruit R3, R4 (rechargee)
        LI   R3, UART
        LLI  R5, 2
ut_w:   LW   R4, 0(R3)
        AND  R4, R4, R5
        BEQ  ut_w
        SW   R2, 1(R3)
        LI   R4, VB
        POP  R5
        RET

; udec : R1 en decimal (non signe) sur l'UART ; detruit R1 a R3
udec:   PUSH R7
        MOV  R3, R0
        LLI  R2, 10
ud_lp:  REMU R7, R1, R2
        PUSH R7
        ADDI R3, R3, 1
        DIVU R1, R1, R2
        TST  R1
        BNE  ud_lp
ud_o:   POP  R2
        LLI  R1, 0x30
        ADD  R2, R2, R1
        PUSH R3
        CALL utx
        POP  R3
        ADDI R3, R3, -1
        BNE  ud_o
        POP  R7
        RET

; drain : vide les touches en attente (clavier USB et UART)
drain:  LI   R2, KBD
        LLI  R3, 1
dr_k:   LW   R1, 0(R2)
        AND  R1, R1, R3
        BEQ  dr_u
        LW   R1, 1(R2)
        J    dr_k
dr_u:   LI   R2, UART
dr_u2:  LW   R1, 0(R2)
        AND  R1, R1, R3
        BEQ  dr_end
        LW   R1, 1(R2)
        J    dr_u2
dr_end: RET

; appels au moniteur (table de saut) : getc 0x11, puts 0x12, phex 0x13 ; R4 et R5 sont rechargees
getc:   PUSH R7
        LLI  R2, 0x11
        JALR R7, R2, 0
        LI   R4, VB
        LI   R5, GFXB
        POP  R7
        RET
puts:   PUSH R7
        LLI  R2, 0x12
        JALR R7, R2, 0
        LI   R4, VB
        LI   R5, GFXB
        POP  R7
        RET
phex:   PUSH R7
        LLI  R2, 0x13
        JALR R7, R2, 0
        LI   R4, VB
        LI   R5, GFXB
        POP  R7
        RET

; textscr : retour au mode texte, ecran efface, curseur du moniteur en haut a gauche
textscr:
        LI   R2, IO
        SW   R0, 0x12(R2)         ; VID_MODE = texte
        LI   R1, VRAM
        LI   R2, VRAM+3072
        LI   R3, 0x0F20
ts_lp:  SW   R3, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  ts_lp
        LI   R1, VARS
        SW   R0, 0(R1)
        SW   R0, 2(R1)
        SW   R0, 3(R1)
        LI   R1, CURPOS
        SW   R0, 0(R1)
        RET


; ---- donnees ----
; init : SET_TARGET couleur (tampon 1), SET_VIEW, CLEAR couleur (noir)
T_INIT:
        .word 0x0100, 4, 0, 0x0280, 0x0168                         ; SET_TARGET
        .word 0x1200, 0x1400, 0x0B40, 0x0190, 0x0100, 1            ; SET_VIEW
        .word 0x0201, 0, 0                                         ; CLEAR
T_INITE:
; CLEAR couleur de chaque image (fond de la demo)
T_CLR:
        .word 0x0201, 8, 0                                         ; CLEAR
T_CLRE:
; SWAP p[0] = 0 : montre le tampon 0 (scene de controle)
T_SW0:
        .word 0x0700, 0, 0                                         ; SWAP
T_SW0E:
; scene de controle : image IT de la demo + 3 LINE_V (2 rejetees expres) dans le tampon 0
T_TEST:
        .word 0x0100, 0, 0, 0x0280, 0x0168                         ; SET_TARGET
        .word 0x0201, 8, 0                                         ; CLEAR
        .word 0x1100, 0x1090, 0, 0x3DD2, 0xEADB, 0x3C24, 0x05AA, 0xC5E9, 0xEA1C, 0x0F91, 0, 0xFF10, 0x0320 ; SET_MATRIX
        .word 0x1310, 0xFF24, 0, 0xFF24, 0x3618                    ; VERTEX 16
        .word 0x1311, 0xFF92, 0, 0xFF24, 0x3618                    ; VERTEX 17
        .word 0x1312, 0, 0, 0xFF24, 0x3618                         ; VERTEX 18
        .word 0x1313, 0x006E, 0, 0xFF24, 0x3618                    ; VERTEX 19
        .word 0x1314, 0x00DC, 0, 0xFF24, 0x3618                    ; VERTEX 20
        .word 0x1315, 0xFF24, 0, 0xFF92, 0x3618                    ; VERTEX 21
        .word 0x1316, 0xFF92, 0, 0xFF92, 0x3618                    ; VERTEX 22
        .word 0x1317, 0, 0, 0xFF92, 0x3618                         ; VERTEX 23
        .word 0x1318, 0x006E, 0, 0xFF92, 0x3618                    ; VERTEX 24
        .word 0x1319, 0x00DC, 0, 0xFF92, 0x3618                    ; VERTEX 25
        .word 0x131A, 0xFF24, 0, 0, 0x3618                         ; VERTEX 26
        .word 0x131B, 0xFF92, 0, 0, 0x3618                         ; VERTEX 27
        .word 0x131C, 0, 0, 0, 0x3618                              ; VERTEX 28
        .word 0x131D, 0x006E, 0, 0, 0x3618                         ; VERTEX 29
        .word 0x131E, 0x00DC, 0, 0, 0x3618                         ; VERTEX 30
        .word 0x131F, 0xFF24, 0, 0x006E, 0x3618                    ; VERTEX 31
        .word 0x1320, 0xFF92, 0, 0x006E, 0x3618                    ; VERTEX 32
        .word 0x1321, 0, 0, 0x006E, 0x3618                         ; VERTEX 33
        .word 0x1322, 0x006E, 0, 0x006E, 0x3618                    ; VERTEX 34
        .word 0x1323, 0x00DC, 0, 0x006E, 0x3618                    ; VERTEX 35
        .word 0x1324, 0xFF24, 0, 0x00DC, 0x3618                    ; VERTEX 36
        .word 0x1325, 0xFF92, 0, 0x00DC, 0x3618                    ; VERTEX 37
        .word 0x1326, 0, 0, 0x00DC, 0x3618                         ; VERTEX 38
        .word 0x1327, 0x006E, 0, 0x00DC, 0x3618                    ; VERTEX 39
        .word 0x1328, 0x00DC, 0, 0x00DC, 0x3618                    ; VERTEX 40
        .word 0x1710, 0x1112                                       ; LINE_V 16 17 18
        .word 0x1715, 0x1617                                       ; LINE_V 21 22 23
        .word 0x171A, 0x1B1C                                       ; LINE_V 26 27 28
        .word 0x171F, 0x2021                                       ; LINE_V 31 32 33
        .word 0x1724, 0x2526                                       ; LINE_V 36 37 38
        .word 0x1712, 0x1314                                       ; LINE_V 18 19 20
        .word 0x1717, 0x1819                                       ; LINE_V 23 24 25
        .word 0x171C, 0x1D1E                                       ; LINE_V 28 29 30
        .word 0x1721, 0x2223                                       ; LINE_V 33 34 35
        .word 0x1726, 0x2728                                       ; LINE_V 38 39 40
        .word 0x1710, 0x151A                                       ; LINE_V 16 21 26
        .word 0x1711, 0x161B                                       ; LINE_V 17 22 27
        .word 0x1712, 0x171C                                       ; LINE_V 18 23 28
        .word 0x1713, 0x181D                                       ; LINE_V 19 24 29
        .word 0x1714, 0x191E                                       ; LINE_V 20 25 30
        .word 0x171A, 0x1F24                                       ; LINE_V 26 31 36
        .word 0x171B, 0x2025                                       ; LINE_V 27 32 37
        .word 0x171C, 0x2126                                       ; LINE_V 28 33 38
        .word 0x171D, 0x2227                                       ; LINE_V 29 34 39
        .word 0x171E, 0x2328                                       ; LINE_V 30 35 40
        .word 0x1100, 0xF44A, 0x2FAE, 0x290E, 0xD44A, 0xDBCC, 0x1D93, 0x2D41, 0xE95F, 0x2731, 0, 0, 0x02BC ; SET_MATRIX
        .word 0x1300, 0xFF6A, 0xFF6A, 0xFF6A, 0x41C8               ; VERTEX 0
        .word 0x1301, 0xFF6A, 0xFF6A, 0x0096, 0x41DF               ; VERTEX 1
        .word 0x1302, 0xFF6A, 0x0096, 0xFF6A, 0x47A8               ; VERTEX 2
        .word 0x1303, 0xFF6A, 0x0096, 0x0096, 0x47BF               ; VERTEX 3
        .word 0x1304, 0x0096, 0xFF6A, 0xFF6A, 0xF9C8               ; VERTEX 4
        .word 0x1305, 0x0096, 0xFF6A, 0x0096, 0xF9DF               ; VERTEX 5
        .word 0x1306, 0x0096, 0x0096, 0xFF6A, 0xFFA8               ; VERTEX 6
        .word 0x1307, 0x0096, 0x0096, 0x0096, 0xFFBF               ; VERTEX 7
        .word 0x1701, 2                                            ; LINE_V 1 0 2
        .word 0x1700, 0x0406                                       ; LINE_V 0 4 6
        .word 0x1704, 0x0507                                       ; LINE_V 4 5 7
        .word 0x1705, 0x0103                                       ; LINE_V 5 1 3
        .word 0x1702, 0x0607                                       ; LINE_V 2 6 7
        .word 0x1707, 0x0302                                       ; LINE_V 7 3 2
        .word 0x1100, 0x4000, 0, 0, 0, 0x4000, 0, 0, 0, 0x4000, 0, 0, 0 ; SET_MATRIX
        .word 0x1364, 0xFF88, 0x0064, 0x0190, 0xFFFF               ; VERTEX 100
        .word 0x1365, 0x0096, 0x0064, 0x0190, 0xFFE0               ; VERTEX 101
        .word 0x1366, 0, 0xFF9C, 0xFFCE, 0xF800                    ; VERTEX 102
        .word 0x1367, 0x7530, 0, 0x0064, 0x07E0                    ; VERTEX 103
        .word 0x1764, 0x6566                                       ; LINE_V 100 101 102
        .word 0x1766, 0x6464                                       ; LINE_V 102 100 100
        .word 0x1764, 0x6767                                       ; LINE_V 100 103 103
T_TESTE:
; sommets et LINE_V constants de la grille (25 VERTEX, 20 LINE_V) et du cube (8 VERTEX, 6 LINE_V)
T_VG:
        .word 0x1310, 0xFF24, 0, 0xFF24, 0x3618                    ; VERTEX 16
        .word 0x1311, 0xFF92, 0, 0xFF24, 0x3618                    ; VERTEX 17
        .word 0x1312, 0, 0, 0xFF24, 0x3618                         ; VERTEX 18
        .word 0x1313, 0x006E, 0, 0xFF24, 0x3618                    ; VERTEX 19
        .word 0x1314, 0x00DC, 0, 0xFF24, 0x3618                    ; VERTEX 20
        .word 0x1315, 0xFF24, 0, 0xFF92, 0x3618                    ; VERTEX 21
        .word 0x1316, 0xFF92, 0, 0xFF92, 0x3618                    ; VERTEX 22
        .word 0x1317, 0, 0, 0xFF92, 0x3618                         ; VERTEX 23
        .word 0x1318, 0x006E, 0, 0xFF92, 0x3618                    ; VERTEX 24
        .word 0x1319, 0x00DC, 0, 0xFF92, 0x3618                    ; VERTEX 25
        .word 0x131A, 0xFF24, 0, 0, 0x3618                         ; VERTEX 26
        .word 0x131B, 0xFF92, 0, 0, 0x3618                         ; VERTEX 27
        .word 0x131C, 0, 0, 0, 0x3618                              ; VERTEX 28
        .word 0x131D, 0x006E, 0, 0, 0x3618                         ; VERTEX 29
        .word 0x131E, 0x00DC, 0, 0, 0x3618                         ; VERTEX 30
        .word 0x131F, 0xFF24, 0, 0x006E, 0x3618                    ; VERTEX 31
        .word 0x1320, 0xFF92, 0, 0x006E, 0x3618                    ; VERTEX 32
        .word 0x1321, 0, 0, 0x006E, 0x3618                         ; VERTEX 33
        .word 0x1322, 0x006E, 0, 0x006E, 0x3618                    ; VERTEX 34
        .word 0x1323, 0x00DC, 0, 0x006E, 0x3618                    ; VERTEX 35
        .word 0x1324, 0xFF24, 0, 0x00DC, 0x3618                    ; VERTEX 36
        .word 0x1325, 0xFF92, 0, 0x00DC, 0x3618                    ; VERTEX 37
        .word 0x1326, 0, 0, 0x00DC, 0x3618                         ; VERTEX 38
        .word 0x1327, 0x006E, 0, 0x00DC, 0x3618                    ; VERTEX 39
        .word 0x1328, 0x00DC, 0, 0x00DC, 0x3618                    ; VERTEX 40
T_VGE:
T_LG:
        .word 0x1710, 0x1112                                       ; LINE_V 16 17 18
        .word 0x1715, 0x1617                                       ; LINE_V 21 22 23
        .word 0x171A, 0x1B1C                                       ; LINE_V 26 27 28
        .word 0x171F, 0x2021                                       ; LINE_V 31 32 33
        .word 0x1724, 0x2526                                       ; LINE_V 36 37 38
        .word 0x1712, 0x1314                                       ; LINE_V 18 19 20
        .word 0x1717, 0x1819                                       ; LINE_V 23 24 25
        .word 0x171C, 0x1D1E                                       ; LINE_V 28 29 30
        .word 0x1721, 0x2223                                       ; LINE_V 33 34 35
        .word 0x1726, 0x2728                                       ; LINE_V 38 39 40
        .word 0x1710, 0x151A                                       ; LINE_V 16 21 26
        .word 0x1711, 0x161B                                       ; LINE_V 17 22 27
        .word 0x1712, 0x171C                                       ; LINE_V 18 23 28
        .word 0x1713, 0x181D                                       ; LINE_V 19 24 29
        .word 0x1714, 0x191E                                       ; LINE_V 20 25 30
        .word 0x171A, 0x1F24                                       ; LINE_V 26 31 36
        .word 0x171B, 0x2025                                       ; LINE_V 27 32 37
        .word 0x171C, 0x2126                                       ; LINE_V 28 33 38
        .word 0x171D, 0x2227                                       ; LINE_V 29 34 39
        .word 0x171E, 0x2328                                       ; LINE_V 30 35 40
T_LGE:
T_VC:
        .word 0x1300, 0xFF6A, 0xFF6A, 0xFF6A, 0x41C8               ; VERTEX 0
        .word 0x1301, 0xFF6A, 0xFF6A, 0x0096, 0x41DF               ; VERTEX 1
        .word 0x1302, 0xFF6A, 0x0096, 0xFF6A, 0x47A8               ; VERTEX 2
        .word 0x1303, 0xFF6A, 0x0096, 0x0096, 0x47BF               ; VERTEX 3
        .word 0x1304, 0x0096, 0xFF6A, 0xFF6A, 0xF9C8               ; VERTEX 4
        .word 0x1305, 0x0096, 0xFF6A, 0x0096, 0xF9DF               ; VERTEX 5
        .word 0x1306, 0x0096, 0x0096, 0xFF6A, 0xFFA8               ; VERTEX 6
        .word 0x1307, 0x0096, 0x0096, 0x0096, 0xFFBF               ; VERTEX 7
T_VCE:
T_LC:
        .word 0x1701, 2                                            ; LINE_V 1 0 2
        .word 0x1700, 0x0406                                       ; LINE_V 0 4 6
        .word 0x1704, 0x0507                                       ; LINE_V 4 5 7
        .word 0x1705, 0x0103                                       ; LINE_V 5 1 3
        .word 0x1702, 0x0607                                       ; LINE_V 2 6 7
        .word 0x1707, 0x0302                                       ; LINE_V 7 3 2
T_LCE:
; SET_MATRIX de la grille, une ligne de 13 mots par image
T_MG:
        .word 0x1100, 0x4000, 0x0000, 0x0000, 0x0000, 0x3C24, 0x15E4, 0x0000, 0xEA1C, 0x3C24, 0x0000, 0xFF10, 0x0320   ; image 0
        .word 0x1100, 0x3FEA, 0x0000, 0x0359, 0xFEDB, 0x3C24, 0x15DC, 0xFCDA, 0xEA1C, 0x3C0F, 0x0000, 0xFF10, 0x0320   ; image 1
        .word 0x1100, 0x3FA6, 0x0000, 0x06B1, 0xFDB6, 0x3C24, 0x15C5, 0xF9B7, 0xEA1C, 0x3BD0, 0x0000, 0xFF10, 0x0320   ; image 2
        .word 0x1100, 0x3F36, 0x0000, 0x0A03, 0xFC93, 0x3C24, 0x159F, 0xF698, 0xEA1C, 0x3B66, 0x0000, 0xFF10, 0x0320   ; image 3
        .word 0x1100, 0x3E9A, 0x0000, 0x0D4E, 0xFB73, 0x3C24, 0x1569, 0xF37F, 0xEA1C, 0x3AD3, 0x0000, 0xFF10, 0x0320   ; image 4
        .word 0x1100, 0x3DD2, 0x0000, 0x1090, 0xFA56, 0x3C24, 0x1525, 0xF06F, 0xEA1C, 0x3A17, 0x0000, 0xFF10, 0x0320   ; image 5
        .word 0x1100, 0x3CDE, 0x0000, 0x13C7, 0xF93C, 0x3C24, 0x14D1, 0xED6A, 0xEA1C, 0x3932, 0x0000, 0xFF10, 0x0320   ; image 6
        .word 0x1100, 0x3BC0, 0x0000, 0x16F0, 0xF828, 0x3C24, 0x146F, 0xEA73, 0xEA1C, 0x3825, 0x0000, 0xFF10, 0x0320   ; image 7
        .word 0x1100, 0x3A78, 0x0000, 0x1A08, 0xF719, 0x3C24, 0x13FF, 0xE78A, 0xEA1C, 0x36F1, 0x0000, 0xFF10, 0x0320   ; image 8
        .word 0x1100, 0x3906, 0x0000, 0x1D0E, 0xF610, 0x3C24, 0x1381, 0xE4B2, 0xEA1C, 0x3596, 0x0000, 0xFF10, 0x0320   ; image 9
        .word 0x1100, 0x376D, 0x0000, 0x2000, 0xF50E, 0x3C24, 0x12F5, 0xE1EE, 0xEA1C, 0x3415, 0x0000, 0xFF10, 0x0320   ; image 10
        .word 0x1100, 0x35AD, 0x0000, 0x22DB, 0xF414, 0x3C24, 0x125C, 0xDF3F, 0xEA1C, 0x3270, 0x0000, 0xFF10, 0x0320   ; image 11
        .word 0x1100, 0x33C7, 0x0000, 0x259E, 0xF322, 0x3C24, 0x11B5, 0xDCA7, 0xEA1C, 0x30A8, 0x0000, 0xFF10, 0x0320   ; image 12
        .word 0x1100, 0x31BD, 0x0000, 0x2847, 0xF23A, 0x3C24, 0x1103, 0xDA27, 0xEA1C, 0x2EBD, 0x0000, 0xFF10, 0x0320   ; image 13
        .word 0x1100, 0x2F90, 0x0000, 0x2AD3, 0xF15A, 0x3C24, 0x1044, 0xD7C2, 0xEA1C, 0x2CB1, 0x0000, 0xFF10, 0x0320   ; image 14
        .word 0x1100, 0x2D41, 0x0000, 0x2D41, 0xF086, 0x3C24, 0x0F7A, 0xD579, 0xEA1C, 0x2A87, 0x0000, 0xFF10, 0x0320   ; image 15
        .word 0x1100, 0x2AD3, 0x0000, 0x2F90, 0xEFBC, 0x3C24, 0x0EA6, 0xD34F, 0xEA1C, 0x283E, 0x0000, 0xFF10, 0x0320   ; image 16
        .word 0x1100, 0x2847, 0x0000, 0x31BD, 0xEEFD, 0x3C24, 0x0DC6, 0xD143, 0xEA1C, 0x25D9, 0x0000, 0xFF10, 0x0320   ; image 17
        .word 0x1100, 0x259E, 0x0000, 0x33C7, 0xEE4B, 0x3C24, 0x0CDE, 0xCF58, 0xEA1C, 0x2359, 0x0000, 0xFF10, 0x0320   ; image 18
        .word 0x1100, 0x22DB, 0x0000, 0x35AD, 0xEDA4, 0x3C24, 0x0BEC, 0xCD90, 0xEA1C, 0x20C1, 0x0000, 0xFF10, 0x0320   ; image 19
        .word 0x1100, 0x2000, 0x0000, 0x376D, 0xED0B, 0x3C24, 0x0AF2, 0xCBEB, 0xEA1C, 0x1E12, 0x0000, 0xFF10, 0x0320   ; image 20
        .word 0x1100, 0x1D0E, 0x0000, 0x3906, 0xEC7F, 0x3C24, 0x09F0, 0xCA6A, 0xEA1C, 0x1B4E, 0x0000, 0xFF10, 0x0320   ; image 21
        .word 0x1100, 0x1A08, 0x0000, 0x3A78, 0xEC01, 0x3C24, 0x08E7, 0xC90F, 0xEA1C, 0x1876, 0x0000, 0xFF10, 0x0320   ; image 22
        .word 0x1100, 0x16F0, 0x0000, 0x3BC0, 0xEB91, 0x3C24, 0x07D8, 0xC7DB, 0xEA1C, 0x158D, 0x0000, 0xFF10, 0x0320   ; image 23
        .word 0x1100, 0x13C7, 0x0000, 0x3CDE, 0xEB2F, 0x3C24, 0x06C4, 0xC6CE, 0xEA1C, 0x1296, 0x0000, 0xFF10, 0x0320   ; image 24
        .word 0x1100, 0x1090, 0x0000, 0x3DD2, 0xEADB, 0x3C24, 0x05AA, 0xC5E9, 0xEA1C, 0x0F91, 0x0000, 0xFF10, 0x0320   ; image 25
        .word 0x1100, 0x0D4E, 0x0000, 0x3E9A, 0xEA97, 0x3C24, 0x048D, 0xC52D, 0xEA1C, 0x0C81, 0x0000, 0xFF10, 0x0320   ; image 26
        .word 0x1100, 0x0A03, 0x0000, 0x3F36, 0xEA61, 0x3C24, 0x036D, 0xC49A, 0xEA1C, 0x0968, 0x0000, 0xFF10, 0x0320   ; image 27
        .word 0x1100, 0x06B1, 0x0000, 0x3FA6, 0xEA3B, 0x3C24, 0x024A, 0xC430, 0xEA1C, 0x0649, 0x0000, 0xFF10, 0x0320   ; image 28
        .word 0x1100, 0x0359, 0x0000, 0x3FEA, 0xEA24, 0x3C24, 0x0125, 0xC3F1, 0xEA1C, 0x0326, 0x0000, 0xFF10, 0x0320   ; image 29
        .word 0x1100, 0x0000, 0x0000, 0x4000, 0xEA1C, 0x3C24, 0x0000, 0xC3DC, 0xEA1C, 0x0000, 0x0000, 0xFF10, 0x0320   ; image 30
        .word 0x1100, 0xFCA7, 0x0000, 0x3FEA, 0xEA24, 0x3C24, 0xFEDB, 0xC3F1, 0xEA1C, 0xFCDA, 0x0000, 0xFF10, 0x0320   ; image 31
        .word 0x1100, 0xF94F, 0x0000, 0x3FA6, 0xEA3B, 0x3C24, 0xFDB6, 0xC430, 0xEA1C, 0xF9B7, 0x0000, 0xFF10, 0x0320   ; image 32
        .word 0x1100, 0xF5FD, 0x0000, 0x3F36, 0xEA61, 0x3C24, 0xFC93, 0xC49A, 0xEA1C, 0xF698, 0x0000, 0xFF10, 0x0320   ; image 33
        .word 0x1100, 0xF2B2, 0x0000, 0x3E9A, 0xEA97, 0x3C24, 0xFB73, 0xC52D, 0xEA1C, 0xF37F, 0x0000, 0xFF10, 0x0320   ; image 34
        .word 0x1100, 0xEF70, 0x0000, 0x3DD2, 0xEADB, 0x3C24, 0xFA56, 0xC5E9, 0xEA1C, 0xF06F, 0x0000, 0xFF10, 0x0320   ; image 35
        .word 0x1100, 0xEC39, 0x0000, 0x3CDE, 0xEB2F, 0x3C24, 0xF93C, 0xC6CE, 0xEA1C, 0xED6A, 0x0000, 0xFF10, 0x0320   ; image 36
        .word 0x1100, 0xE910, 0x0000, 0x3BC0, 0xEB91, 0x3C24, 0xF828, 0xC7DB, 0xEA1C, 0xEA73, 0x0000, 0xFF10, 0x0320   ; image 37
        .word 0x1100, 0xE5F8, 0x0000, 0x3A78, 0xEC01, 0x3C24, 0xF719, 0xC90F, 0xEA1C, 0xE78A, 0x0000, 0xFF10, 0x0320   ; image 38
        .word 0x1100, 0xE2F2, 0x0000, 0x3906, 0xEC7F, 0x3C24, 0xF610, 0xCA6A, 0xEA1C, 0xE4B2, 0x0000, 0xFF10, 0x0320   ; image 39
        .word 0x1100, 0xE000, 0x0000, 0x376D, 0xED0B, 0x3C24, 0xF50E, 0xCBEB, 0xEA1C, 0xE1EE, 0x0000, 0xFF10, 0x0320   ; image 40
        .word 0x1100, 0xDD25, 0x0000, 0x35AD, 0xEDA4, 0x3C24, 0xF414, 0xCD90, 0xEA1C, 0xDF3F, 0x0000, 0xFF10, 0x0320   ; image 41
        .word 0x1100, 0xDA62, 0x0000, 0x33C7, 0xEE4B, 0x3C24, 0xF322, 0xCF58, 0xEA1C, 0xDCA7, 0x0000, 0xFF10, 0x0320   ; image 42
        .word 0x1100, 0xD7B9, 0x0000, 0x31BD, 0xEEFD, 0x3C24, 0xF23A, 0xD143, 0xEA1C, 0xDA27, 0x0000, 0xFF10, 0x0320   ; image 43
        .word 0x1100, 0xD52D, 0x0000, 0x2F90, 0xEFBC, 0x3C24, 0xF15A, 0xD34F, 0xEA1C, 0xD7C2, 0x0000, 0xFF10, 0x0320   ; image 44
        .word 0x1100, 0xD2BF, 0x0000, 0x2D41, 0xF086, 0x3C24, 0xF086, 0xD579, 0xEA1C, 0xD579, 0x0000, 0xFF10, 0x0320   ; image 45
        .word 0x1100, 0xD070, 0x0000, 0x2AD3, 0xF15A, 0x3C24, 0xEFBC, 0xD7C2, 0xEA1C, 0xD34F, 0x0000, 0xFF10, 0x0320   ; image 46
        .word 0x1100, 0xCE43, 0x0000, 0x2847, 0xF23A, 0x3C24, 0xEEFD, 0xDA27, 0xEA1C, 0xD143, 0x0000, 0xFF10, 0x0320   ; image 47
        .word 0x1100, 0xCC39, 0x0000, 0x259E, 0xF322, 0x3C24, 0xEE4B, 0xDCA7, 0xEA1C, 0xCF58, 0x0000, 0xFF10, 0x0320   ; image 48
        .word 0x1100, 0xCA53, 0x0000, 0x22DB, 0xF414, 0x3C24, 0xEDA4, 0xDF3F, 0xEA1C, 0xCD90, 0x0000, 0xFF10, 0x0320   ; image 49
        .word 0x1100, 0xC893, 0x0000, 0x2000, 0xF50E, 0x3C24, 0xED0B, 0xE1EE, 0xEA1C, 0xCBEB, 0x0000, 0xFF10, 0x0320   ; image 50
        .word 0x1100, 0xC6FA, 0x0000, 0x1D0E, 0xF610, 0x3C24, 0xEC7F, 0xE4B2, 0xEA1C, 0xCA6A, 0x0000, 0xFF10, 0x0320   ; image 51
        .word 0x1100, 0xC588, 0x0000, 0x1A08, 0xF719, 0x3C24, 0xEC01, 0xE78A, 0xEA1C, 0xC90F, 0x0000, 0xFF10, 0x0320   ; image 52
        .word 0x1100, 0xC440, 0x0000, 0x16F0, 0xF828, 0x3C24, 0xEB91, 0xEA73, 0xEA1C, 0xC7DB, 0x0000, 0xFF10, 0x0320   ; image 53
        .word 0x1100, 0xC322, 0x0000, 0x13C7, 0xF93C, 0x3C24, 0xEB2F, 0xED6A, 0xEA1C, 0xC6CE, 0x0000, 0xFF10, 0x0320   ; image 54
        .word 0x1100, 0xC22E, 0x0000, 0x1090, 0xFA56, 0x3C24, 0xEADB, 0xF06F, 0xEA1C, 0xC5E9, 0x0000, 0xFF10, 0x0320   ; image 55
        .word 0x1100, 0xC166, 0x0000, 0x0D4E, 0xFB73, 0x3C24, 0xEA97, 0xF37F, 0xEA1C, 0xC52D, 0x0000, 0xFF10, 0x0320   ; image 56
        .word 0x1100, 0xC0CA, 0x0000, 0x0A03, 0xFC93, 0x3C24, 0xEA61, 0xF698, 0xEA1C, 0xC49A, 0x0000, 0xFF10, 0x0320   ; image 57
        .word 0x1100, 0xC05A, 0x0000, 0x06B1, 0xFDB6, 0x3C24, 0xEA3B, 0xF9B7, 0xEA1C, 0xC430, 0x0000, 0xFF10, 0x0320   ; image 58
        .word 0x1100, 0xC016, 0x0000, 0x0359, 0xFEDB, 0x3C24, 0xEA24, 0xFCDA, 0xEA1C, 0xC3F1, 0x0000, 0xFF10, 0x0320   ; image 59
        .word 0x1100, 0xC000, 0x0000, 0x0000, 0x0000, 0x3C24, 0xEA1C, 0x0000, 0xEA1C, 0xC3DC, 0x0000, 0xFF10, 0x0320   ; image 60
        .word 0x1100, 0xC016, 0x0000, 0xFCA7, 0x0125, 0x3C24, 0xEA24, 0x0326, 0xEA1C, 0xC3F1, 0x0000, 0xFF10, 0x0320   ; image 61
        .word 0x1100, 0xC05A, 0x0000, 0xF94F, 0x024A, 0x3C24, 0xEA3B, 0x0649, 0xEA1C, 0xC430, 0x0000, 0xFF10, 0x0320   ; image 62
        .word 0x1100, 0xC0CA, 0x0000, 0xF5FD, 0x036D, 0x3C24, 0xEA61, 0x0968, 0xEA1C, 0xC49A, 0x0000, 0xFF10, 0x0320   ; image 63
        .word 0x1100, 0xC166, 0x0000, 0xF2B2, 0x048D, 0x3C24, 0xEA97, 0x0C81, 0xEA1C, 0xC52D, 0x0000, 0xFF10, 0x0320   ; image 64
        .word 0x1100, 0xC22E, 0x0000, 0xEF70, 0x05AA, 0x3C24, 0xEADB, 0x0F91, 0xEA1C, 0xC5E9, 0x0000, 0xFF10, 0x0320   ; image 65
        .word 0x1100, 0xC322, 0x0000, 0xEC39, 0x06C4, 0x3C24, 0xEB2F, 0x1296, 0xEA1C, 0xC6CE, 0x0000, 0xFF10, 0x0320   ; image 66
        .word 0x1100, 0xC440, 0x0000, 0xE910, 0x07D8, 0x3C24, 0xEB91, 0x158D, 0xEA1C, 0xC7DB, 0x0000, 0xFF10, 0x0320   ; image 67
        .word 0x1100, 0xC588, 0x0000, 0xE5F8, 0x08E7, 0x3C24, 0xEC01, 0x1876, 0xEA1C, 0xC90F, 0x0000, 0xFF10, 0x0320   ; image 68
        .word 0x1100, 0xC6FA, 0x0000, 0xE2F2, 0x09F0, 0x3C24, 0xEC7F, 0x1B4E, 0xEA1C, 0xCA6A, 0x0000, 0xFF10, 0x0320   ; image 69
        .word 0x1100, 0xC893, 0x0000, 0xE000, 0x0AF2, 0x3C24, 0xED0B, 0x1E12, 0xEA1C, 0xCBEB, 0x0000, 0xFF10, 0x0320   ; image 70
        .word 0x1100, 0xCA53, 0x0000, 0xDD25, 0x0BEC, 0x3C24, 0xEDA4, 0x20C1, 0xEA1C, 0xCD90, 0x0000, 0xFF10, 0x0320   ; image 71
        .word 0x1100, 0xCC39, 0x0000, 0xDA62, 0x0CDE, 0x3C24, 0xEE4B, 0x2359, 0xEA1C, 0xCF58, 0x0000, 0xFF10, 0x0320   ; image 72
        .word 0x1100, 0xCE43, 0x0000, 0xD7B9, 0x0DC6, 0x3C24, 0xEEFD, 0x25D9, 0xEA1C, 0xD143, 0x0000, 0xFF10, 0x0320   ; image 73
        .word 0x1100, 0xD070, 0x0000, 0xD52D, 0x0EA6, 0x3C24, 0xEFBC, 0x283E, 0xEA1C, 0xD34F, 0x0000, 0xFF10, 0x0320   ; image 74
        .word 0x1100, 0xD2BF, 0x0000, 0xD2BF, 0x0F7A, 0x3C24, 0xF086, 0x2A87, 0xEA1C, 0xD579, 0x0000, 0xFF10, 0x0320   ; image 75
        .word 0x1100, 0xD52D, 0x0000, 0xD070, 0x1044, 0x3C24, 0xF15A, 0x2CB1, 0xEA1C, 0xD7C2, 0x0000, 0xFF10, 0x0320   ; image 76
        .word 0x1100, 0xD7B9, 0x0000, 0xCE43, 0x1103, 0x3C24, 0xF23A, 0x2EBD, 0xEA1C, 0xDA27, 0x0000, 0xFF10, 0x0320   ; image 77
        .word 0x1100, 0xDA62, 0x0000, 0xCC39, 0x11B5, 0x3C24, 0xF322, 0x30A8, 0xEA1C, 0xDCA7, 0x0000, 0xFF10, 0x0320   ; image 78
        .word 0x1100, 0xDD25, 0x0000, 0xCA53, 0x125C, 0x3C24, 0xF414, 0x3270, 0xEA1C, 0xDF3F, 0x0000, 0xFF10, 0x0320   ; image 79
        .word 0x1100, 0xE000, 0x0000, 0xC893, 0x12F5, 0x3C24, 0xF50E, 0x3415, 0xEA1C, 0xE1EE, 0x0000, 0xFF10, 0x0320   ; image 80
        .word 0x1100, 0xE2F2, 0x0000, 0xC6FA, 0x1381, 0x3C24, 0xF610, 0x3596, 0xEA1C, 0xE4B2, 0x0000, 0xFF10, 0x0320   ; image 81
        .word 0x1100, 0xE5F8, 0x0000, 0xC588, 0x13FF, 0x3C24, 0xF719, 0x36F1, 0xEA1C, 0xE78A, 0x0000, 0xFF10, 0x0320   ; image 82
        .word 0x1100, 0xE910, 0x0000, 0xC440, 0x146F, 0x3C24, 0xF828, 0x3825, 0xEA1C, 0xEA73, 0x0000, 0xFF10, 0x0320   ; image 83
        .word 0x1100, 0xEC39, 0x0000, 0xC322, 0x14D1, 0x3C24, 0xF93C, 0x3932, 0xEA1C, 0xED6A, 0x0000, 0xFF10, 0x0320   ; image 84
        .word 0x1100, 0xEF70, 0x0000, 0xC22E, 0x1525, 0x3C24, 0xFA56, 0x3A17, 0xEA1C, 0xF06F, 0x0000, 0xFF10, 0x0320   ; image 85
        .word 0x1100, 0xF2B2, 0x0000, 0xC166, 0x1569, 0x3C24, 0xFB73, 0x3AD3, 0xEA1C, 0xF37F, 0x0000, 0xFF10, 0x0320   ; image 86
        .word 0x1100, 0xF5FD, 0x0000, 0xC0CA, 0x159F, 0x3C24, 0xFC93, 0x3B66, 0xEA1C, 0xF698, 0x0000, 0xFF10, 0x0320   ; image 87
        .word 0x1100, 0xF94F, 0x0000, 0xC05A, 0x15C5, 0x3C24, 0xFDB6, 0x3BD0, 0xEA1C, 0xF9B7, 0x0000, 0xFF10, 0x0320   ; image 88
        .word 0x1100, 0xFCA7, 0x0000, 0xC016, 0x15DC, 0x3C24, 0xFEDB, 0x3C0F, 0xEA1C, 0xFCDA, 0x0000, 0xFF10, 0x0320   ; image 89
        .word 0x1100, 0x0000, 0x0000, 0xC000, 0x15E4, 0x3C24, 0x0000, 0x3C24, 0xEA1C, 0x0000, 0x0000, 0xFF10, 0x0320   ; image 90
        .word 0x1100, 0x0359, 0x0000, 0xC016, 0x15DC, 0x3C24, 0x0125, 0x3C0F, 0xEA1C, 0x0326, 0x0000, 0xFF10, 0x0320   ; image 91
        .word 0x1100, 0x06B1, 0x0000, 0xC05A, 0x15C5, 0x3C24, 0x024A, 0x3BD0, 0xEA1C, 0x0649, 0x0000, 0xFF10, 0x0320   ; image 92
        .word 0x1100, 0x0A03, 0x0000, 0xC0CA, 0x159F, 0x3C24, 0x036D, 0x3B66, 0xEA1C, 0x0968, 0x0000, 0xFF10, 0x0320   ; image 93
        .word 0x1100, 0x0D4E, 0x0000, 0xC166, 0x1569, 0x3C24, 0x048D, 0x3AD3, 0xEA1C, 0x0C81, 0x0000, 0xFF10, 0x0320   ; image 94
        .word 0x1100, 0x1090, 0x0000, 0xC22E, 0x1525, 0x3C24, 0x05AA, 0x3A17, 0xEA1C, 0x0F91, 0x0000, 0xFF10, 0x0320   ; image 95
        .word 0x1100, 0x13C7, 0x0000, 0xC322, 0x14D1, 0x3C24, 0x06C4, 0x3932, 0xEA1C, 0x1296, 0x0000, 0xFF10, 0x0320   ; image 96
        .word 0x1100, 0x16F0, 0x0000, 0xC440, 0x146F, 0x3C24, 0x07D8, 0x3825, 0xEA1C, 0x158D, 0x0000, 0xFF10, 0x0320   ; image 97
        .word 0x1100, 0x1A08, 0x0000, 0xC588, 0x13FF, 0x3C24, 0x08E7, 0x36F1, 0xEA1C, 0x1876, 0x0000, 0xFF10, 0x0320   ; image 98
        .word 0x1100, 0x1D0E, 0x0000, 0xC6FA, 0x1381, 0x3C24, 0x09F0, 0x3596, 0xEA1C, 0x1B4E, 0x0000, 0xFF10, 0x0320   ; image 99
        .word 0x1100, 0x2000, 0x0000, 0xC893, 0x12F5, 0x3C24, 0x0AF2, 0x3415, 0xEA1C, 0x1E12, 0x0000, 0xFF10, 0x0320   ; image 100
        .word 0x1100, 0x22DB, 0x0000, 0xCA53, 0x125C, 0x3C24, 0x0BEC, 0x3270, 0xEA1C, 0x20C1, 0x0000, 0xFF10, 0x0320   ; image 101
        .word 0x1100, 0x259E, 0x0000, 0xCC39, 0x11B5, 0x3C24, 0x0CDE, 0x30A8, 0xEA1C, 0x2359, 0x0000, 0xFF10, 0x0320   ; image 102
        .word 0x1100, 0x2847, 0x0000, 0xCE43, 0x1103, 0x3C24, 0x0DC6, 0x2EBD, 0xEA1C, 0x25D9, 0x0000, 0xFF10, 0x0320   ; image 103
        .word 0x1100, 0x2AD3, 0x0000, 0xD070, 0x1044, 0x3C24, 0x0EA6, 0x2CB1, 0xEA1C, 0x283E, 0x0000, 0xFF10, 0x0320   ; image 104
        .word 0x1100, 0x2D41, 0x0000, 0xD2BF, 0x0F7A, 0x3C24, 0x0F7A, 0x2A87, 0xEA1C, 0x2A87, 0x0000, 0xFF10, 0x0320   ; image 105
        .word 0x1100, 0x2F90, 0x0000, 0xD52D, 0x0EA6, 0x3C24, 0x1044, 0x283E, 0xEA1C, 0x2CB1, 0x0000, 0xFF10, 0x0320   ; image 106
        .word 0x1100, 0x31BD, 0x0000, 0xD7B9, 0x0DC6, 0x3C24, 0x1103, 0x25D9, 0xEA1C, 0x2EBD, 0x0000, 0xFF10, 0x0320   ; image 107
        .word 0x1100, 0x33C7, 0x0000, 0xDA62, 0x0CDE, 0x3C24, 0x11B5, 0x2359, 0xEA1C, 0x30A8, 0x0000, 0xFF10, 0x0320   ; image 108
        .word 0x1100, 0x35AD, 0x0000, 0xDD25, 0x0BEC, 0x3C24, 0x125C, 0x20C1, 0xEA1C, 0x3270, 0x0000, 0xFF10, 0x0320   ; image 109
        .word 0x1100, 0x376D, 0x0000, 0xE000, 0x0AF2, 0x3C24, 0x12F5, 0x1E12, 0xEA1C, 0x3415, 0x0000, 0xFF10, 0x0320   ; image 110
        .word 0x1100, 0x3906, 0x0000, 0xE2F2, 0x09F0, 0x3C24, 0x1381, 0x1B4E, 0xEA1C, 0x3596, 0x0000, 0xFF10, 0x0320   ; image 111
        .word 0x1100, 0x3A78, 0x0000, 0xE5F8, 0x08E7, 0x3C24, 0x13FF, 0x1876, 0xEA1C, 0x36F1, 0x0000, 0xFF10, 0x0320   ; image 112
        .word 0x1100, 0x3BC0, 0x0000, 0xE910, 0x07D8, 0x3C24, 0x146F, 0x158D, 0xEA1C, 0x3825, 0x0000, 0xFF10, 0x0320   ; image 113
        .word 0x1100, 0x3CDE, 0x0000, 0xEC39, 0x06C4, 0x3C24, 0x14D1, 0x1296, 0xEA1C, 0x3932, 0x0000, 0xFF10, 0x0320   ; image 114
        .word 0x1100, 0x3DD2, 0x0000, 0xEF70, 0x05AA, 0x3C24, 0x1525, 0x0F91, 0xEA1C, 0x3A17, 0x0000, 0xFF10, 0x0320   ; image 115
        .word 0x1100, 0x3E9A, 0x0000, 0xF2B2, 0x048D, 0x3C24, 0x1569, 0x0C81, 0xEA1C, 0x3AD3, 0x0000, 0xFF10, 0x0320   ; image 116
        .word 0x1100, 0x3F36, 0x0000, 0xF5FD, 0x036D, 0x3C24, 0x159F, 0x0968, 0xEA1C, 0x3B66, 0x0000, 0xFF10, 0x0320   ; image 117
        .word 0x1100, 0x3FA6, 0x0000, 0xF94F, 0x024A, 0x3C24, 0x15C5, 0x0649, 0xEA1C, 0x3BD0, 0x0000, 0xFF10, 0x0320   ; image 118
        .word 0x1100, 0x3FEA, 0x0000, 0xFCA7, 0x0125, 0x3C24, 0x15DC, 0x0326, 0xEA1C, 0x3C0F, 0x0000, 0xFF10, 0x0320   ; image 119
; SET_MATRIX du cube, une ligne de 13 mots par image
T_MC:
        .word 0x1100, 0x4000, 0x0000, 0x0000, 0x0000, 0x4000, 0x0000, 0x0000, 0x0000, 0x4000, 0x0000, 0x0000, 0x02BC   ; image 0
        .word 0x1100, 0x3F20, 0xFDB7, 0x0A4B, 0x034F, 0x3F9E, 0xF9D7, 0xF5FD, 0x069C, 0x3EDE, 0x0000, 0x0000, 0x02BC   ; image 1
        .word 0x1100, 0x3C89, 0xFD8C, 0x14A1, 0x065D, 0x3EB0, 0xF4CA, 0xEC39, 0x0CA8, 0x3B8A, 0x0000, 0x0000, 0x02BC   ; image 2
        .word 0x1100, 0x3853, 0xFF59, 0x1E63, 0x08EC, 0x3D86, 0xF0CA, 0xE2F2, 0x119F, 0x363C, 0x0000, 0x0000, 0x02BC   ; image 3
        .word 0x1100, 0x32A5, 0x02CF, 0x2707, 0x0AC4, 0x3C5F, 0xEDAF, 0xDA62, 0x150F, 0x2F4D, 0x0000, 0x0000, 0x02BC   ; image 4
        .word 0x1100, 0x2BB6, 0x0783, 0x2E23, 0x0BB6, 0x3B65, 0xEB3C, 0xD2BF, 0x16A1, 0x2731, 0x0000, 0x0000, 0x02BC   ; image 5
        .word 0x1100, 0x23C7, 0x0CF2, 0x3377, 0x0BA0, 0x3AA6, 0xE92B, 0xCC39, 0x161D, 0x1E6F, 0x0000, 0x0000, 0x02BC   ; image 6
        .word 0x1100, 0x1B20, 0x1294, 0x36E9, 0x0A6A, 0x3A14, 0xE735, 0xC6FA, 0x1371, 0x1598, 0x0000, 0x0000, 0x02BC   ; image 7
        .word 0x1100, 0x1211, 0x17E8, 0x388D, 0x080B, 0x3985, 0xE51E, 0xC322, 0x0EB2, 0x0D3C, 0x0000, 0x0000, 0x02BC   ; image 8
        .word 0x1100, 0x08EC, 0x1C7D, 0x389D, 0x048C, 0x38BC, 0xE2BC, 0xC0CA, 0x081A, 0x05E3, 0x0000, 0x0000, 0x02BC   ; image 9
        .word 0x1100, 0x0000, 0x2000, 0x376D, 0x0000, 0x376D, 0xE000, 0xC000, 0x0000, 0x0000, 0x0000, 0x0000, 0x02BC   ; image 10
        .word 0x1100, 0xF79A, 0x2241, 0x3568, 0xFA8C, 0x3548, 0xDCF8, 0xC0CA, 0xF6DB, 0xFBEE, 0x0000, 0x0000, 0x02BC   ; image 11
        .word 0x1100, 0xF000, 0x2335, 0x32FE, 0xF460, 0x3207, 0xD9D0, 0xC322, 0xED31, 0xF9E3, 0x0000, 0x0000, 0x02BC   ; image 12
        .word 0x1100, 0xE96B, 0x22F9, 0x309C, 0xEDB7, 0x2D72, 0xD6D0, 0xC6FA, 0xE394, 0xF9F6, 0x0000, 0x0000, 0x02BC   ; image 13
        .word 0x1100, 0xE40B, 0x21CA, 0x2E9D, 0xE6D4, 0x276D, 0xD452, 0xCC39, 0xDA96, 0xFC11, 0x0000, 0x0000, 0x02BC   ; image 14
        .word 0x1100, 0xE000, 0x2000, 0x2D41, 0xE000, 0x2000, 0xD2BF, 0xD2BF, 0xD2BF, 0x0000, 0x0000, 0x0000, 0x02BC   ; image 15
        .word 0x1100, 0xDD5B, 0x1E01, 0x2CAB, 0xD986, 0x1754, 0xD27D, 0xDA62, 0xCC82, 0x056A, 0x0000, 0x0000, 0x02BC   ; image 16
        .word 0x1100, 0xDC1D, 0x1C3A, 0x2CD9, 0xD3AF, 0x0DB7, 0xD3E9, 0xE2F2, 0xC839, 0x0BDB, 0x0000, 0x0000, 0x02BC   ; image 17
        .word 0x1100, 0xDC39, 0x1B0E, 0x2DA7, 0xCEC2, 0x0398, 0xD747, 0xEC39, 0xC61D, 0x12CF, 0x0000, 0x0000, 0x02BC   ; image 18
        .word 0x1100, 0xDD92, 0x1AD0, 0x2ED1, 0xCAFC, 0xF97E, 0xDCBE, 0xF5FD, 0xC641, 0x19B6, 0x0000, 0x0000, 0x02BC   ; image 19
        .word 0x1100, 0xE000, 0x1BB6, 0x3000, 0xC893, 0xF000, 0xE44A, 0x0000, 0xC893, 0x2000, 0x0000, 0x0000, 0x02BC   ; image 20
        .word 0x1100, 0xE34D, 0x1DD7, 0x30CE, 0xC7AD, 0xE7B4, 0xEDBD, 0x0A03, 0xCCDC, 0x2528, 0x0000, 0x0000, 0x02BC   ; image 21
        .word 0x1100, 0xE73E, 0x2125, 0x30D5, 0xC865, 0xE128, 0xF8BF, 0x13C7, 0xD2C4, 0x28BA, 0x0000, 0x0000, 0x02BC   ; image 22
        .word 0x1100, 0xEB90, 0x256F, 0x2FB8, 0xCAC3, 0xDCCE, 0x04D0, 0x1D0E, 0xD9D8, 0x2A61, 0x0000, 0x0000, 0x02BC   ; image 23
        .word 0x1100, 0xF000, 0x2A69, 0x2D2F, 0xCEC2, 0xDAF9, 0x1152, 0x259E, 0xE191, 0x29E3, 0x0000, 0x0000, 0x02BC   ; image 24
        .word 0x1100, 0xF44A, 0x2FAE, 0x290E, 0xD44A, 0xDBCC, 0x1D93, 0x2D41, 0xE95F, 0x2731, 0x0000, 0x0000, 0x02BC   ; image 25
        .word 0x1100, 0xF82E, 0x34D0, 0x234C, 0xDB34, 0xDF3F, 0x28DB, 0x33C7, 0xF0B3, 0x225E, 0x0000, 0x0000, 0x02BC   ; image 26
        .word 0x1100, 0xFB74, 0x395D, 0x1C05, 0xE34D, 0xE513, 0x3279, 0x3906, 0xF705, 0x1BA2, 0x0000, 0x0000, 0x02BC   ; image 27
        .word 0x1100, 0xFDEF, 0x3CF0, 0x1375, 0xEC55, 0xECDF, 0x39D2, 0x3CDE, 0xFBE3, 0x1358, 0x0000, 0x0000, 0x02BC   ; image 28
        .word 0x1100, 0xFF7A, 0x3F37, 0x09F9, 0xF600, 0xF612, 0x3E6E, 0x3F36, 0xFEF4, 0x09F5, 0x0000, 0x0000, 0x02BC   ; image 29
        .word 0x1100, 0x0000, 0x4000, 0x0000, 0x0000, 0x0000, 0x4000, 0x4000, 0x0000, 0x0000, 0x0000, 0x0000, 0x02BC   ; image 30
        .word 0x1100, 0xFF7A, 0x3F37, 0xF607, 0x0A00, 0x09EE, 0x3E6E, 0x3F36, 0xFEF4, 0xF60B, 0x0000, 0x0000, 0x02BC   ; image 31
        .word 0x1100, 0xFDEF, 0x3CF0, 0xEC8B, 0x13AB, 0x1321, 0x39D2, 0x3CDE, 0xFBE3, 0xECA8, 0x0000, 0x0000, 0x02BC   ; image 32
        .word 0x1100, 0xFB74, 0x395D, 0xE3FB, 0x1CB3, 0x1AED, 0x3279, 0x3906, 0xF705, 0xE45E, 0x0000, 0x0000, 0x02BC   ; image 33
        .word 0x1100, 0xF82E, 0x34D0, 0xDCB4, 0x24CC, 0x20C1, 0x28DB, 0x33C7, 0xF0B3, 0xDDA2, 0x0000, 0x0000, 0x02BC   ; image 34
        .word 0x1100, 0xF44A, 0x2FAE, 0xD6F2, 0x2BB6, 0x2434, 0x1D93, 0x2D41, 0xE95F, 0xD8CF, 0x0000, 0x0000, 0x02BC   ; image 35
        .word 0x1100, 0xF000, 0x2A69, 0xD2D1, 0x313E, 0x2507, 0x1152, 0x259E, 0xE191, 0xD61D, 0x0000, 0x0000, 0x02BC   ; image 36
        .word 0x1100, 0xEB90, 0x256F, 0xD048, 0x353D, 0x2332, 0x04D0, 0x1D0E, 0xD9D8, 0xD59F, 0x0000, 0x0000, 0x02BC   ; image 37
        .word 0x1100, 0xE73E, 0x2125, 0xCF2B, 0x379B, 0x1ED8, 0xF8BF, 0x13C7, 0xD2C4, 0xD746, 0x0000, 0x0000, 0x02BC   ; image 38
        .word 0x1100, 0xE34D, 0x1DD7, 0xCF32, 0x3853, 0x184C, 0xEDBD, 0x0A03, 0xCCDC, 0xDAD8, 0x0000, 0x0000, 0x02BC   ; image 39
        .word 0x1100, 0xE000, 0x1BB6, 0xD000, 0x376D, 0x1000, 0xE44A, 0x0000, 0xC893, 0xE000, 0x0000, 0x0000, 0x02BC   ; image 40
        .word 0x1100, 0xDD92, 0x1AD0, 0xD12F, 0x3504, 0x0682, 0xDCBE, 0xF5FD, 0xC641, 0xE64A, 0x0000, 0x0000, 0x02BC   ; image 41
        .word 0x1100, 0xDC39, 0x1B0E, 0xD259, 0x313E, 0xFC68, 0xD747, 0xEC39, 0xC61D, 0xED31, 0x0000, 0x0000, 0x02BC   ; image 42
        .word 0x1100, 0xDC1D, 0x1C3A, 0xD327, 0x2C51, 0xF249, 0xD3E9, 0xE2F2, 0xC839, 0xF425, 0x0000, 0x0000, 0x02BC   ; image 43
        .word 0x1100, 0xDD5B, 0x1E01, 0xD355, 0x267A, 0xE8AC, 0xD27D, 0xDA62, 0xCC82, 0xFA96, 0x0000, 0x0000, 0x02BC   ; image 44
        .word 0x1100, 0xE000, 0x2000, 0xD2BF, 0x2000, 0xE000, 0xD2BF, 0xD2BF, 0xD2BF, 0x0000, 0x0000, 0x0000, 0x02BC   ; image 45
        .word 0x1100, 0xE40B, 0x21CA, 0xD163, 0x192C, 0xD893, 0xD452, 0xCC39, 0xDA96, 0x03EF, 0x0000, 0x0000, 0x02BC   ; image 46
        .word 0x1100, 0xE96B, 0x22F9, 0xCF64, 0x1249, 0xD28E, 0xD6D0, 0xC6FA, 0xE394, 0x060A, 0x0000, 0x0000, 0x02BC   ; image 47
        .word 0x1100, 0xF000, 0x2335, 0xCD02, 0x0BA0, 0xCDF9, 0xD9D0, 0xC322, 0xED31, 0x061D, 0x0000, 0x0000, 0x02BC   ; image 48
        .word 0x1100, 0xF79A, 0x2241, 0xCA98, 0x0574, 0xCAB8, 0xDCF8, 0xC0CA, 0xF6DB, 0x0412, 0x0000, 0x0000, 0x02BC   ; image 49
        .word 0x1100, 0x0000, 0x2000, 0xC893, 0x0000, 0xC893, 0xE000, 0xC000, 0x0000, 0x0000, 0x0000, 0x0000, 0x02BC   ; image 50
        .word 0x1100, 0x08EC, 0x1C7D, 0xC763, 0xFB74, 0xC744, 0xE2BC, 0xC0CA, 0x081A, 0xFA1D, 0x0000, 0x0000, 0x02BC   ; image 51
        .word 0x1100, 0x1211, 0x17E8, 0xC773, 0xF7F5, 0xC67B, 0xE51E, 0xC322, 0x0EB2, 0xF2C4, 0x0000, 0x0000, 0x02BC   ; image 52
        .word 0x1100, 0x1B20, 0x1294, 0xC917, 0xF596, 0xC5EC, 0xE735, 0xC6FA, 0x1371, 0xEA68, 0x0000, 0x0000, 0x02BC   ; image 53
        .word 0x1100, 0x23C7, 0x0CF2, 0xCC89, 0xF460, 0xC55A, 0xE92B, 0xCC39, 0x161D, 0xE191, 0x0000, 0x0000, 0x02BC   ; image 54
        .word 0x1100, 0x2BB6, 0x0783, 0xD1DD, 0xF44A, 0xC49B, 0xEB3C, 0xD2BF, 0x16A1, 0xD8CF, 0x0000, 0x0000, 0x02BC   ; image 55
        .word 0x1100, 0x32A5, 0x02CF, 0xD8F9, 0xF53C, 0xC3A1, 0xEDAF, 0xDA62, 0x150F, 0xD0B3, 0x0000, 0x0000, 0x02BC   ; image 56
        .word 0x1100, 0x3853, 0xFF59, 0xE19D, 0xF714, 0xC27A, 0xF0CA, 0xE2F2, 0x119F, 0xC9C4, 0x0000, 0x0000, 0x02BC   ; image 57
        .word 0x1100, 0x3C89, 0xFD8C, 0xEB5F, 0xF9A3, 0xC150, 0xF4CA, 0xEC39, 0x0CA8, 0xC476, 0x0000, 0x0000, 0x02BC   ; image 58
        .word 0x1100, 0x3F20, 0xFDB7, 0xF5B5, 0xFCB1, 0xC062, 0xF9D7, 0xF5FD, 0x069C, 0xC122, 0x0000, 0x0000, 0x02BC   ; image 59
        .word 0x1100, 0x4000, 0x0000, 0x0000, 0x0000, 0xC000, 0x0000, 0x0000, 0x0000, 0xC000, 0x0000, 0x0000, 0x02BC   ; image 60
        .word 0x1100, 0x3F20, 0x0460, 0x0998, 0x034F, 0xC07E, 0x0734, 0x0A03, 0xF964, 0xC122, 0x0000, 0x0000, 0x02BC   ; image 61
        .word 0x1100, 0x3C89, 0x0AA2, 0x11D9, 0x065D, 0xC22C, 0x0F41, 0x13C7, 0xF358, 0xC476, 0x0000, 0x0000, 0x02BC   ; image 62
        .word 0x1100, 0x3853, 0x1264, 0x1833, 0x08EC, 0xC549, 0x17DB, 0x1D0E, 0xEE61, 0xC9C4, 0x0000, 0x0000, 0x02BC   ; image 63
        .word 0x1100, 0x32A5, 0x1B1F, 0x1C34, 0x0AC4, 0xC9FE, 0x209B, 0x259E, 0xEAF1, 0xD0B3, 0x0000, 0x0000, 0x02BC   ; image 64
        .word 0x1100, 0x2BB6, 0x2434, 0x1D93, 0x0BB6, 0xD052, 0x290E, 0x2D41, 0xE95F, 0xD8CF, 0x0000, 0x0000, 0x02BC   ; image 65
        .word 0x1100, 0x23C7, 0x2CF2, 0x1C37, 0x0BA0, 0xD829, 0x30B9, 0x33C7, 0xE9E3, 0xE191, 0x0000, 0x0000, 0x02BC   ; image 66
        .word 0x1100, 0x1B20, 0x34AB, 0x1837, 0x0A6A, 0xE146, 0x372B, 0x3906, 0xEC8F, 0xEA68, 0x0000, 0x0000, 0x02BC   ; image 67
        .word 0x1100, 0x1211, 0x3ABE, 0x11DD, 0x080B, 0xEB47, 0x3C04, 0x3CDE, 0xF14E, 0xF2C4, 0x0000, 0x0000, 0x02BC   ; image 68
        .word 0x1100, 0x08EC, 0x3EA5, 0x0999, 0x048C, 0xF5B3, 0x3F00, 0x3F36, 0xF7E6, 0xFA1D, 0x0000, 0x0000, 0x02BC   ; image 69
        .word 0x1100, 0x0000, 0x4000, 0x0000, 0x0000, 0x0000, 0x4000, 0x4000, 0x0000, 0x0000, 0x0000, 0x0000, 0x02BC   ; image 70
        .word 0x1100, 0xF79A, 0x3E9C, 0xF5B8, 0xFA8C, 0x099F, 0x3F0A, 0x3F36, 0x0925, 0x0412, 0x0000, 0x0000, 0x02BC   ; image 71
        .word 0x1100, 0xF000, 0x3A75, 0xEB71, 0xF460, 0x1207, 0x3C4C, 0x3CDE, 0x12CF, 0x061D, 0x0000, 0x0000, 0x02BC   ; image 72
        .word 0x1100, 0xE96B, 0x33B9, 0xE1D1, 0xEDB7, 0x18C3, 0x381D, 0x3906, 0x1C6C, 0x060A, 0x0000, 0x0000, 0x02BC   ; image 73
        .word 0x1100, 0xE40B, 0x2ABE, 0xD96F, 0xE6D4, 0x1D7C, 0x32EC, 0x33C7, 0x256A, 0x03EF, 0x0000, 0x0000, 0x02BC   ; image 74
        .word 0x1100, 0xE000, 0x2000, 0xD2BF, 0xE000, 0x2000, 0x2D41, 0x2D41, 0x2D41, 0x0000, 0x0000, 0x0000, 0x02BC   ; image 75
        .word 0x1100, 0xDD5B, 0x1410, 0xCE11, 0xD986, 0x2047, 0x27AB, 0x259E, 0x337E, 0xFA96, 0x0000, 0x0000, 0x02BC   ; image 76
        .word 0x1100, 0xDC1D, 0x078B, 0xCB8C, 0xD3AF, 0x1E76, 0x22B4, 0x1D0E, 0x37C7, 0xF425, 0x0000, 0x0000, 0x02BC   ; image 77
        .word 0x1100, 0xDC39, 0xFB0E, 0xCB2A, 0xCEC2, 0x1AD7, 0x1ED5, 0x13C7, 0x39E3, 0xED31, 0x0000, 0x0000, 0x02BC   ; image 78
        .word 0x1100, 0xDD92, 0xEF26, 0xCCBF, 0xCAFC, 0x15D9, 0x1C6E, 0x0A03, 0x39BF, 0xE64A, 0x0000, 0x0000, 0x02BC   ; image 79
        .word 0x1100, 0xE000, 0xE44A, 0xD000, 0xC893, 0x1000, 0x1BB6, 0x0000, 0x376D, 0xE000, 0x0000, 0x0000, 0x02BC   ; image 80
        .word 0x1100, 0xE34D, 0xDACE, 0xD48A, 0xC7AD, 0x09DD, 0x1CC0, 0xF5FD, 0x3324, 0xDAD8, 0x0000, 0x0000, 0x02BC   ; image 81
        .word 0x1100, 0xE73E, 0xD2E6, 0xD9EF, 0xC865, 0x03FE, 0x1F6F, 0xEC39, 0x2D3C, 0xD746, 0x0000, 0x0000, 0x02BC   ; image 82
        .word 0x1100, 0xEB90, 0xCCA1, 0xDFC2, 0xCAC3, 0xFEE5, 0x2381, 0xE2F2, 0x2628, 0xD59F, 0x0000, 0x0000, 0x02BC   ; image 83
        .word 0x1100, 0xF000, 0xC7ED, 0xE5A1, 0xCEC2, 0xFAF9, 0x2892, 0xDA62, 0x1E6F, 0xD61D, 0x0000, 0x0000, 0x02BC   ; image 84
        .word 0x1100, 0xF44A, 0xC49B, 0xEB3C, 0xD44A, 0xF87D, 0x2E23, 0xD2BF, 0x16A1, 0xD8CF, 0x0000, 0x0000, 0x02BC   ; image 85
        .word 0x1100, 0xF82E, 0xC26F, 0xF05F, 0xDB34, 0xF78E, 0x33AE, 0xCC39, 0x0F4D, 0xDDA2, 0x0000, 0x0000, 0x02BC   ; image 86
        .word 0x1100, 0xFB74, 0xC120, 0xF4F3, 0xE34D, 0xF81E, 0x38A9, 0xC6FA, 0x08FB, 0xE45E, 0x0000, 0x0000, 0x02BC   ; image 87
        .word 0x1100, 0xFDEF, 0xC06B, 0xF8FD, 0xEC55, 0xF9F5, 0x3C9A, 0xC322, 0x041D, 0xECA8, 0x0000, 0x0000, 0x02BC   ; image 88
        .word 0x1100, 0xFF7A, 0xC018, 0xFC9C, 0xF600, 0xFCBC, 0x3F21, 0xC0CA, 0x010C, 0xF60B, 0x0000, 0x0000, 0x02BC   ; image 89
        .word 0x1100, 0x0000, 0xC000, 0x0000, 0x0000, 0x0000, 0x4000, 0xC000, 0x0000, 0x0000, 0x0000, 0x0000, 0x02BC   ; image 90
        .word 0x1100, 0xFF7A, 0xC018, 0x0364, 0x0A00, 0x0344, 0x3F21, 0xC0CA, 0x010C, 0x09F5, 0x0000, 0x0000, 0x02BC   ; image 91
        .word 0x1100, 0xFDEF, 0xC06B, 0x0703, 0x13AB, 0x060B, 0x3C9A, 0xC322, 0x041D, 0x1358, 0x0000, 0x0000, 0x02BC   ; image 92
        .word 0x1100, 0xFB74, 0xC120, 0x0B0D, 0x1CB3, 0x07E2, 0x38A9, 0xC6FA, 0x08FB, 0x1BA2, 0x0000, 0x0000, 0x02BC   ; image 93
        .word 0x1100, 0xF82E, 0xC26F, 0x0FA1, 0x24CC, 0x0872, 0x33AE, 0xCC39, 0x0F4D, 0x225E, 0x0000, 0x0000, 0x02BC   ; image 94
        .word 0x1100, 0xF44A, 0xC49B, 0x14C4, 0x2BB6, 0x0783, 0x2E23, 0xD2BF, 0x16A1, 0x2731, 0x0000, 0x0000, 0x02BC   ; image 95
        .word 0x1100, 0xF000, 0xC7ED, 0x1A5F, 0x313E, 0x0507, 0x2892, 0xDA62, 0x1E6F, 0x29E3, 0x0000, 0x0000, 0x02BC   ; image 96
        .word 0x1100, 0xEB90, 0xCCA1, 0x203E, 0x353D, 0x011B, 0x2381, 0xE2F2, 0x2628, 0x2A61, 0x0000, 0x0000, 0x02BC   ; image 97
        .word 0x1100, 0xE73E, 0xD2E6, 0x2611, 0x379B, 0xFC02, 0x1F6F, 0xEC39, 0x2D3C, 0x28BA, 0x0000, 0x0000, 0x02BC   ; image 98
        .word 0x1100, 0xE34D, 0xDACE, 0x2B76, 0x3853, 0xF623, 0x1CC0, 0xF5FD, 0x3324, 0x2528, 0x0000, 0x0000, 0x02BC   ; image 99
        .word 0x1100, 0xE000, 0xE44A, 0x3000, 0x376D, 0xF000, 0x1BB6, 0x0000, 0x376D, 0x2000, 0x0000, 0x0000, 0x02BC   ; image 100
        .word 0x1100, 0xDD92, 0xEF26, 0x3341, 0x3504, 0xEA27, 0x1C6E, 0x0A03, 0x39BF, 0x19B6, 0x0000, 0x0000, 0x02BC   ; image 101
        .word 0x1100, 0xDC39, 0xFB0E, 0x34D6, 0x313E, 0xE529, 0x1ED5, 0x13C7, 0x39E3, 0x12CF, 0x0000, 0x0000, 0x02BC   ; image 102
        .word 0x1100, 0xDC1D, 0x078B, 0x3474, 0x2C51, 0xE18A, 0x22B4, 0x1D0E, 0x37C7, 0x0BDB, 0x0000, 0x0000, 0x02BC   ; image 103
        .word 0x1100, 0xDD5B, 0x1410, 0x31EF, 0x267A, 0xDFB9, 0x27AB, 0x259E, 0x337E, 0x056A, 0x0000, 0x0000, 0x02BC   ; image 104
        .word 0x1100, 0xE000, 0x2000, 0x2D41, 0x2000, 0xE000, 0x2D41, 0x2D41, 0x2D41, 0x0000, 0x0000, 0x0000, 0x02BC   ; image 105
        .word 0x1100, 0xE40B, 0x2ABE, 0x2691, 0x192C, 0xE284, 0x32EC, 0x33C7, 0x256A, 0xFC11, 0x0000, 0x0000, 0x02BC   ; image 106
        .word 0x1100, 0xE96B, 0x33B9, 0x1E2F, 0x1249, 0xE73D, 0x381D, 0x3906, 0x1C6C, 0xF9F6, 0x0000, 0x0000, 0x02BC   ; image 107
        .word 0x1100, 0xF000, 0x3A75, 0x148F, 0x0BA0, 0xEDF9, 0x3C4C, 0x3CDE, 0x12CF, 0xF9E3, 0x0000, 0x0000, 0x02BC   ; image 108
        .word 0x1100, 0xF79A, 0x3E9C, 0x0A48, 0x0574, 0xF661, 0x3F0A, 0x3F36, 0x0925, 0xFBEE, 0x0000, 0x0000, 0x02BC   ; image 109
        .word 0x1100, 0x0000, 0x4000, 0x0000, 0x0000, 0x0000, 0x4000, 0x4000, 0x0000, 0x0000, 0x0000, 0x0000, 0x02BC   ; image 110
        .word 0x1100, 0x08EC, 0x3EA5, 0xF667, 0xFB74, 0x0A4D, 0x3F00, 0x3F36, 0xF7E6, 0x05E3, 0x0000, 0x0000, 0x02BC   ; image 111
        .word 0x1100, 0x1211, 0x3ABE, 0xEE23, 0xF7F5, 0x14B9, 0x3C04, 0x3CDE, 0xF14E, 0x0D3C, 0x0000, 0x0000, 0x02BC   ; image 112
        .word 0x1100, 0x1B20, 0x34AB, 0xE7C9, 0xF596, 0x1EBA, 0x372B, 0x3906, 0xEC8F, 0x1598, 0x0000, 0x0000, 0x02BC   ; image 113
        .word 0x1100, 0x23C7, 0x2CF2, 0xE3C9, 0xF460, 0x27D7, 0x30B9, 0x33C7, 0xE9E3, 0x1E6F, 0x0000, 0x0000, 0x02BC   ; image 114
        .word 0x1100, 0x2BB6, 0x2434, 0xE26D, 0xF44A, 0x2FAE, 0x290E, 0x2D41, 0xE95F, 0x2731, 0x0000, 0x0000, 0x02BC   ; image 115
        .word 0x1100, 0x32A5, 0x1B1F, 0xE3CC, 0xF53C, 0x3602, 0x209B, 0x259E, 0xEAF1, 0x2F4D, 0x0000, 0x0000, 0x02BC   ; image 116
        .word 0x1100, 0x3853, 0x1264, 0xE7CD, 0xF714, 0x3AB7, 0x17DB, 0x1D0E, 0xEE61, 0x363C, 0x0000, 0x0000, 0x02BC   ; image 117
        .word 0x1100, 0x3C89, 0x0AA2, 0xEE27, 0xF9A3, 0x3DD4, 0x0F41, 0x13C7, 0xF358, 0x3B8A, 0x0000, 0x0000, 0x02BC   ; image 118
        .word 0x1100, 0x3F20, 0x0460, 0xF668, 0xFCB1, 0x3F82, 0x0734, 0x0A03, 0xF964, 0x3EDE, 0x0000, 0x0000, 0x02BC   ; image 119
; pixels de controle : x, y, couleur attendue (rendu independant de outils/mk_gfx_fil.py)
CHK:
        .word 0, 0, 0x0008
        .word 639, 0, 0x0008
        .word 0, 359, 0x0008
        .word 639, 359, 0x0008
        .word 319, 268, 0x3618
        .word 334, 298, 0x3618
        .word 290, 272, 0x3618
        .word 317, 268, 0x3618
        .word 417, 283, 0x3618
        .word 439, 306, 0x3618
        .word 248, 140, 0x41C8
        .word 243, 136, 0x41C8
        .word 410, 284, 0x3618
        .word 411, 274, 0x3618
        .word 389, 318, 0x3618
        .word 290, 314, 0xF9C8
        .word 305, 137, 0xF9DF
        .word 380, 80, 0xFFFF
        .word 355, 266, 0x3618
        .word 196, 209, 0x41C8
        .word 198, 101, 0x41C8
        .word 366, 80, 0xFFFF
        .word 352, 292, 0xFFA8
        .word 205, 339, 0x3618
        .word 433, 319, 0x3618
        .word 319, 73, 0xF9DF
        .word 266, 309, 0x3618
        .word 244, 253, 0x3618
        .word 322, 268, 0x3618
        .word 400, 325, 0x3618
        .word 414, 357, 0x3618
        .word 222, 315, 0x3618
        .word 403, 324, 0x3618
        .word 310, 114, 0xF9DF
        .word 205, 317, 0x3618
        .word 296, 52, 0x41DF
        .word 315, 289, 0x3618
        .word 253, 80, 0xFFFF
        .word 238, 80, 0xFFFF
        .word 372, 68, 0x41DF
        .word 136, 78, 0x0008
        .word 637, 99, 0x0008
        .word 21, 248, 0x0008
        .word 205, 12, 0x0008
        .word 536, 322, 0x0008
        .word 496, 191, 0x0008
        .word 524, 134, 0x0008
        .word 48, 182, 0x0008
hbuf:   .word 0, 0, 0, 0, 0

; ---- textes (ASCII : ils passent aussi par l'UART) ----
m_titre:  .string "gfx_fil : fil de fer avec LINE_V, la carte graphique trace les lignes entre sommets (rapport 04)"
m_abs:    .string "Carte graphique ABSENTE (LINK_STAT[2] = 0) : rien a montrer. Verifier : carte graphique programmee,\rmasse commune, CLK, RST_N, fil RDY_N. Sans carte graphique, le reste d'IM-1 marche comme avant.\rfin du test\r"
m_bad1:   .string "Carte graphique EN PANNE : GFX_ID = "
m_bad2:   .string " au lieu de 6F01 (lancer gfx_link_test)\rRESULTAT : ECHEC (liaison)\rfin du test\r"
m_nolv:   .string "La carte graphique ne connait pas LINE_V (GFX_STAT[11] = 0) : mettre a jour la carte (etape 10, rapport 04). Rien n'est envoye.\rfin du test\r"
m_id:     .string "carte graphique : GFX_ID = 6F01, GFX_STAT[11] = 1 (LINE_V connu)\r"
m_nofin:  .string "L'auto-test de la SDRAM ne finit pas (GFX_STAT[8] reste a 0 apres 300 ms) : lancer gfx_sdram\r"
m_f720:   .string "carte graphique en 1280x720 : image 640x360 montree en x2\r"
m_f480:   .string "carte graphique en 640x480 : image 640x360 montree au centre en x1\r"
m_sdko:   .string "SDRAM de la carte pas prete (GFX_STAT[4] = 0 ou [9] = 1) : lancer gfx_sdram\r"
m_s1:     .string "initialisation : tampon 1 efface, SET_VIEW, affichage de la carte en image F16"
m_s2:     .string "controle : une image fixe (cube + grille + 4 lignes dont 3 rejetees) dans le tampon 0, relue par la fenetre 0xE000"
m_s3:     .string "scene de controle montree (tampon 0) : cube et grille en fil de fer, une ligne blanche"
m_s4:     .string "demo animee en double tampon : cube et grille en fil de fer, SET_MATRIX + VERTEX + LINE_V seulement"
m_ck1:    .string "controle : GFX_STAT, GFX_REJ, GFX_CERR, puis les pixels relus\r"
m_ck2:    .string "pixels relus : "
m_ck3:    .string " points de controle faux\r"
m_e_st:   .string "apres la scene de controle GFX_STAT[1] devrait valoir 0 et [2] 1 (moteur au repos, FIFO vide)\r"
m_e_st10: .string "GFX_STAT[10] = 1 : un mot de commande a ete perdu (FIFO pleine)\r"
m_e_rej:  .string "GFX_REJ de la scene de controle n'a pas la valeur attendue (RJT : lignes rejetees expres) : lu "
m_e_rej2: .string "GFX_REJ de la demo devrait valoir 0 (tous les sommets sont devant la camera) : lu "
m_e_cerr: .string "GFX_CERR devrait valoir 0 (LINE_V, SET_MATRIX, VERTEX sont connus) : lu "
m_e_lost: .string "GFX_LOST : des mots de commande ont ete perdus : "
m_e_pix:  .string "ERREUR pixel ("
m_virg:   .string ","
m_att:    .string ") attendu "
m_lu:     .string "lu "
m_e_idle: .string "le moteur ne finit pas (GFX_STAT[1] reste a 1)\r"
m_e_vf:   .string "GFX_VFRAME n'avance pas (pas de blanking vertical)\r"
m_e_fr:   .string "la demo n'a pas tenu une image de la carte par image dessinee (voir GFX_VFRAME ci-dessus)\r"
m_a1:     .string "demo : "
m_a2:     .string " images dessinees, GFX_VFRAME + "
m_a3:     .string " en "
m_a4:     .string " ms : "
m_a5:     .string " images/s, "
m_a6:     .string " lignes/s tracees (52 par image), GFX_REJ = "
m_a7:     .string "\r"
m_a_ok:   .string "demo : une image de la carte par image dessinee, aucun mot de commande perdu\r"
m_pt:     .string ","
m_err:    .string "ERREUR : "
m_w0:     .string "bits d'echec (1 carte, 2 SDRAM, 4 pixels, 8 compteurs, 16 GFX_REJ, 32 images, 128 FIFO) : "
m_ok:     .string "RESULTAT : OK"
m_ko:     .string "RESULTAT : ECHEC (voir l'UART)"
m_touche: .string " - une touche : retour au moniteur"
m_cr:     .string "\r"
m_sp:     .string " "

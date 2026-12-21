; =============================================================================
;  gfx_tex.asm : DEMO DES TEXTURES ET DU TRAMAGE DE LA CARTE GRAPHIQUE (rapport 16, etape 9, §15) : un cube texture qui tourne
;  (aucun texte affiche ne contient « > » suivi d'une espace : im1send.py et l'emulateur y verraient l'invite du moniteur)
;
;  Le CPU ne calcule aucun pixel : il envoie, mot par mot dans GFX_CMD (0xF0A3), des commandes (§10, §15.2) :
;    FILL_RECT  (6 mots)  : dessine une texture de 32 x 32 pixels dans la SDRAM de la carte (damier de cases 4 x 4 + trois marqueurs) ;
;    LOAD_TEX   (3 mots)  : copie cette texture (W = H = 32) dans la memoire de texture de la carte (4 096 mots, 4 BSRAM) ;
;    TRI_TEX   (19 mots)  : un triangle en coordonnees d'ecran dont chaque sommet porte (x, y, z, couleur, u, v) : u et v sont les
;                           coordonnees dans la texture (1/256 de texel) ; la carte les interpole comme z, lit le texel au plus
;                           proche (la texture se repete), le MULTIPLIE par la couleur Gouraud du pixel, puis arrondit en RGB565
;                           avec le TRAMAGE de Bayer 4 x 4 (SET_STATE[4] = 1 : moins de bandes dans les degrades) ;
;    SET_STATE (0x17)     : test Z + ecriture Z + Gouraud + tramage.
;    TRI_2D    (13 mots)  : (etape 9e, §15.3) un petit carre jaune TRANSPARENT a 50 % pose par-dessus le cube a chaque image : SET_STATE 0x21
;                           (test Z + SET_STATE[5] = transparence), 2 TRI_2D plats (z = 65 535), puis SET_STATE 0x17. Chaque pixel du carre
;                           vaut la moyenne par composantes de sa couleur et de ce qu'il y avait dans l'image : ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1).
;  La geometrie (VERTEX, TRI) ne sait pas texturer (§15.2) : les sommets des 48 images du cycle (7,5 degres de rotation de base par
;  image) sont PROJETES HORS LIGNE par outils/mk_gfx_tex.py avec le modele gfx_model.py ; on n'envoie que les faces tournees vers la
;  camera (de 2 a 6 triangles par image, plus le carre transparent), le CPU recopie une ligne de la table T_FRM par image.
;  Surfaces (A16 = adresse de mot de 16 bits ; DISP_BASE_H = A16 >> 16) :
;    tampon 0 : A16 0x000000 (DISP_BASE_H 0) ; tampon 1 : 0x040000 (4) : 640 x 360 pixels RGB565, montres en x2 (1280 x 720) ;
;    plan Z : 0x080200 ; texture : 0x0C0000 (32 x 32 mots, 32 par ligne).
;
;  Ce que fait le programme :
;    1. carte presente ? (LINK_STAT[2], GFX_ID 0x6F01), auto-test de la SDRAM fini (GFX_STAT[8]) ; sinon message et fin ;
;    2. initialisation : tampon 1 efface, SET_STATE, la texture est dessinee puis chargee (LOAD_TEX), la carte montre le tampon 1 ;
;    3. controle : une image fixe (image IT du cycle) dans le tampon 0 + 2 TRI_TEX rejetes expres (D = 0 ; face arriere avec
;       SET_STATE[3]) ; le programme attend GFX_STAT[1] = 0, verifie GFX_PIX, GFX_CERR (0 : LOAD_TEX et TRI_TEX sont connus), GFX_LOST (0)
;       et GFX_REJ (RJT = 2), puis RELIT par la fenetre 0xE000 (GWIN_BANK) NCHK pixels dont la valeur vient du modele ;
;    4. la scene de test est montree (SWAP p[0] = 0) pendant TSHOW images ;
;    5. DEMO ANIMEE en double tampon (NFR images) : chaque image = SET_TARGET, CLEAR couleur + Z, les TRI_TEX des faces avant, SWAP p[0] = 1
;       (un seul echange par image, au blanking vertical). Le CPU consulte GFX_FREE avant d'ecrire (controle de flux, §10.1). On compte
;       GFX_VFRAME : une image de la carte par image dessinee (60 images par seconde) ; GFX_REJ en fin de demo doit valoir 0 ;
;    6. « RESULTAT : OK » ou « RESULTAT : ECHEC (...) » a l'ecran (ligne 29) et sur l'UART ; une touche : GFX_DISP = 0
;       (la carte redevient un ecran de texte), ecran efface, retour au moniteur.
;
;  Ce que Teo voit sur l'ecran de la carte graphique (720p) : un message par phase (ligne 28), la scene de test (un cube vu avec
;  2 ou 3 faces texturees en damier, colorees et sombres vers un coin, et un petit carre jaune transparent par-dessus) pendant 2 s, puis 5 s
;  de demo : fond bleu sombre, un cube qui tourne sur ses trois axes avec le carre transparent fixe devant (a travers lui, le fond devient
;  gris-vert sombre et le cube se voit a moitie jaune). Les cases de la texture sont deformees par l'AFFINITE (pas de correction de perspective : etape 9c).
;  Sur une carte SANS la transparence (RTL de 9a et 9b seulement) le carre serait opaque et les points de controle du carre (ligne 3) echoueraient.
;
;  Carte graphique absente (LINK_STAT[2] = 0) : message, fin (rien ne se bloque). Carte de l'etape 8 (sans textures) : GFX_CERR != 0, ECHEC.
;  Lancer : python3 outils/im1send.py exemples/gfx_tex.asm --follow     (ou « run gfx_tex.imx »)
;  Fabriquer GFX_TEX.IMX :  python3 outils/mkimx.py exemples/gfx_tex.asm exemples/GFX_TEX.IMX
;  Fabriquer ce fichier : python3 outils/mk_gfx_tex.py  (gabarit outils/gfx_tex.tpl + tables du modele ; --check pour verifier)
;
;  Registres : R4 = VB (variables), R5 = 0xF0A0 (GFX_ID ; GFX_STAT = 1(R5), GFX_FREE = 2(R5), GFX_CMD = 3(R5), GFX_VFRAME = 4(R5),
;  GWIN_BANK = 8(R5), GFX_DISP = 9(R5), DISP_BASE_H = 10(R5), DISP_BASE_L = 11(R5), DISP_W = 12(R5), DISP_H = 13(R5),
;  GFX_REJ = 16(R5), GFX_PIX = 17(R5), GFX_CERR = 18(R5), GFX_LOST = 19(R5)) ; R1-R3 : calculs ; R6 = pile ; R7 = adresse de retour.
;  Memoire : programme des 0x1100 (tables comprises : environ 0x3400) ; tampon de commandes CB 0x4000-0x41FF ; variables 0x6000-0x602F.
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
; durees et nombres (modifiables : le test de l'emulateur les raccourcit)
.equ NFR,     300             ; images de la demo animee (5 s)
.equ TSHOW,   120             ; images de la scene de test montree
.equ TLIMV,   300             ; ms : delai maximum de l'auto-test de la SDRAM
.equ TIDLE,   3000            ; ms : delai maximum pour qu'une serie de commandes finisse
.equ TLIMF,   400             ; ms : delai maximum d'attente d'une place dans la FIFO
;@@EQU@@
; variables : decalages par rapport a R4 (de -32 a 31)
.equ V_ERR,  -16              ; bits d'echec : 1 carte, 2 SDRAM, 4 pixels faux, 8 compteurs, 16 GFX_REJ, 32 images, 64 debit, 128 FIFO
.equ V_P720, -15              ; 1 = carte en 720p
.equ V_BP,   -14              ; ou ecrire le prochain mot dans CB
.equ V_FR,   -13              ; images dessinees
.equ V_BK,   -12              ; DISP_BASE_H du tampon ou l'on dessine (0 ou 4)
.equ V_LIM,  -11              ; limite d'attente (TIMER_MS)
.equ V_T0,   -10              ; TIMER_MS au depart d'une mesure
.equ V_N0,   -9               ; GFX_VFRAME au depart d'une mesure
.equ V_REXP, -8               ; GFX_REJ attendu (somme des faces arriere de la table T_REJ)
.equ V_BAD,  -7               ; pixels faux
.equ V_TMP,  -6               ; temporaire
.equ V_TMP2, -5               ; temporaire (pointeur dans CHK ; reste de la division de rate)
.equ V_CSR,  -4               ; CURSOR_CTRL du moniteur
.equ V_NCK,  -3               ; points restant a controler
.equ V_STAT, -2               ; GFX_STAT au depart
.equ V_I,    -1               ; indice de boucle
.equ V_IDX,  0                ; numero d'image du cycle (0 a NA-1)
.equ V_VF1,  1                ; images de la carte pendant la demo
.equ V_MS,   2                ; duree d'une mesure (ms)
.equ V_BW,   3                ; mesure : mots d'un tour dans CB
.equ V_BR,   4                ; mesure : tours restants
.equ V_BN,   5                ; mesure : nombre de tours
.equ V_BE,   6                ; mesure : GFX_REJ attendu par tour
.equ V_NTRI, 7                ; triangles envoyes pendant la demo
.equ V_FPS,  8                ; demo : images/s x 10
.equ V_TPS,  9                ; demo : triangles/s
.equ V_UA,   10               ; mesure A : microsecondes par image
.equ V_UB,   11               ; mesure B : microsecondes par paire de cubes
.equ V_UC,   12               ; mesure C : microsecondes par petit cube
.equ V_KB,   13               ; mesure B : milliers de triangles/s x 10
.equ V_KC,   14               ; mesure C : milliers de triangles/s x 10
.equ V_FA,   15               ; mesure A : images/s x 10
.equ V_RE,   16               ; GFX_REJ lu
.equ V_VPS,  17               ; mesure C : milliers de sommets/s x 10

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
c_id:   LI   R2, CURCTL           ; le curseur de texte est cache (il se verrait par-dessus l'image)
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
        CALL x_anim               ; 5. demo animee
        LW   R1, V_ERR(R4)
        TST  R1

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
        LI   R1, T_INIT           ; SET_TARGET couleur (tampon 1) et Z, SET_STATE 0x17, CLEAR couleur
        LI   R2, T_INITE-T_INIT
        CALL sendtab
        LI   R1, T_TEX            ; la texture : SET_TARGET 32 x 32, CLEAR, FILL_RECT (damier, marqueurs), puis LOAD_TEX 32 x 32
        LI   R2, T_TEXE-T_TEX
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
;  2. la scene de test : une image fixe dans le tampon 0, puis controle du moteur, des compteurs et de NCHK pixels relus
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
sc_l:   LW   R1, 17(R5)           ; GFX_PIX = pixels ecrits / 256
        LI   R2, EXPPIX           ; EXPPIX ou EXPPIX + 1 : la carte garde le reste (pixels mod 256) de ce qui a ete dessine
        SUB  R2, R1, R2           ; avant, donc du programme precedent s'il n'y a pas eu de reset
        LLI  R3, 2
        CMP  R2, R3
        BLTU sc_r
        PUSH R1
        LI   R1, m_e_px
        LLI  R2, 8
        CALL x_err
        POP  R1
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
sc_r:   LW   R1, 16(R5)           ; GFX_REJ : les faces arriere de deux cubes + 5 triangles rejetes expres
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
sc_p:   LW   R1, 18(R5)           ; GFX_CERR : aucune commande inconnue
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
;  4. la demo animee : NFR images en double tampon, deux cubes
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
        ; GFX_REJ = somme des faces arriere et rejets de toutes les images (table T_REJ, calculee par le modele)
        LW   R1, 16(R5)
        SW   R1, V_RE(R4)
        LW   R2, V_REXP(R4)
        CMP  R1, R2
        BEQ  xa_r
        LI   R1, m_e_rej2
        LLI  R2, 16
        CALL x_err
        LW   R1, V_RE(R4)
        CALL x_hx
        LI   R1, m_att
        CALL uputs
        LW   R1, V_REXP(R4)
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
xa_r:   ; images/s x 10 = GFX_VFRAME x 10 x 1000 / ms ; triangles/s = 24 x images x 1000 / ms
        LW   R1, V_VF1(R4)
        LLI  R2, 10
        MUL  R1, R1, R2
        LW   R2, V_MS(R4)
        CALL rate
        SW   R1, V_FPS(R4)
        LW   R1, V_NTRI(R4)
        LW   R2, V_MS(R4)
        CALL rate
        SW   R1, V_TPS(R4)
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
        LW   R1, V_TPS(R4)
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
;   SET_TARGET couleur (tampon V_BK), CLEAR couleur + Z, les TRI_TEX de l'image V_IDX (19 mots chacun), SWAP
x_frame: PUSH R7
        MOV  R1, R0
        LW   R2, V_BK(R4)
        CALL psett
        LI   R1, T_CLR
        LI   R2, T_CLRE-T_CLR
        CALL pcopy
        CALL ptris
        LI   R1, 0x0701           ; SWAP p[0] = 1 : le moteur attend le blanking vertical
        CALL pw
        LW   R1, V_BK(R4)
        CALL pw
        MOV  R1, R0
        CALL pw
        CALL flush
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

; ptris : les TRI_TEX de l'image V_IDX dans CB : la ligne V_IDX de T_FRM = (decalage dans T_TRIS, nombre de mots, nombre de triangles)
ptris:  PUSH R7
        LW   R1, V_IDX(R4)
        LLI  R2, 3
        MUL  R1, R1, R2
        LI   R2, T_FRM
        ADD  R2, R2, R1           ; adresse de la ligne
        LW   R3, 2(R2)            ; triangles de l'image
        LW   R1, V_NTRI(R4)
        ADD  R1, R1, R3
        SW   R1, V_NTRI(R4)       ; triangles envoyes pendant la demo (on les compte seulement ici)
        LW   R1, 0(R2)
        LI   R3, T_TRIS
        ADD  R1, R1, R3           ; adresse des mots
        LW   R2, 1(R2)            ; nombre de mots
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
;@@DATA@@
hbuf:   .word 0, 0, 0, 0, 0

; ---- textes (ASCII : ils passent aussi par l'UART) ----
m_titre:  .string "gfx_tex : textures et tramage de la carte graphique (rapport 16, etape 9)"
m_abs:    .string "Carte graphique ABSENTE (LINK_STAT[2] = 0) : rien a montrer. Verifier : carte graphique programmee,\rmasse commune, CLK, RST_N, fil RDY_N. Sans carte graphique, le reste d'IM-1 marche comme avant.\rfin du test\r"
m_bad1:   .string "Carte graphique EN PANNE : GFX_ID = "
m_bad2:   .string " au lieu de 6F01 (lancer gfx_link_test)\rRESULTAT : ECHEC (liaison)\rfin du test\r"
m_id:     .string "carte graphique : GFX_ID = 6F01\r"
m_nofin:  .string "L'auto-test de la SDRAM ne finit pas (GFX_STAT[8] reste a 0 apres 300 ms) : lancer gfx_sdram\r"
m_f720:   .string "carte graphique en 1280x720 : image 640x360 montree en x2\r"
m_f480:   .string "carte graphique en 640x480 : image 640x360 montree au centre en x1\r"
m_sdko:   .string "SDRAM de la carte pas prete (GFX_STAT[4] = 0 ou [9] = 1) : lancer gfx_sdram\r"
m_s1:     .string "initialisation : tampon 1 efface, SET_STATE, texture 32 x 32 dessinee puis chargee (LOAD_TEX), affichage de la carte"
m_s2:     .string "controle : une image fixe (cube texture + 2 TRI_TEX rejetes) dans le tampon 0, relue par la fenetre 0xE000"
m_s3:     .string "scene de test montree (tampon 0) : un cube a faces texturees (damier), couleur et sombre vers un coin"
m_s4:     .string "demo animee en double tampon : cube texture (TRI_TEX), Gouraud, tramage de Bayer, test Z"
m_ck1:    .string "controle : GFX_STAT, GFX_PIX, GFX_REJ, GFX_CERR, puis les pixels relus\r"
m_ck2:    .string "pixels relus : "
m_ck3:    .string " points de controle faux\r"
m_e_st:   .string "apres la scene de test GFX_STAT[1] devrait valoir 0 et [2] 1 (moteur au repos, FIFO vide)\r"
m_e_st10: .string "GFX_STAT[10] = 1 : un mot de commande a ete perdu (FIFO pleine)\r"
m_e_px:   .string "GFX_PIX n'a pas la valeur du modele (EXPPIX = pixels ecrits / 256) : lu "
m_e_rej:  .string "GFX_REJ de la scene de test n'a pas la valeur du modele (RJT : 2 TRI_TEX rejetes expres) : lu "
m_e_rej2: .string "GFX_REJ de la demo devrait valoir 0 (seulement des faces avant) : lu "
m_e_cerr: .string "GFX_CERR devrait valoir 0 (LOAD_TEX et TRI_TEX sont connus a l'etape 9 : une carte plus ancienne les saute) : lu "
m_e_lost: .string "GFX_LOST : des mots de commande ont ete perdus : "
m_e_pix:  .string "ERREUR pixel ("
m_virg:   .string ","
m_att:    .string ") attendu "
m_att2:   .string "attendu "
m_lu:     .string "lu "
m_e_idle: .string "le moteur ne finit pas (GFX_STAT[1] reste a 1)\r"
m_e_vf:   .string "GFX_VFRAME n'avance pas (pas de blanking vertical)\r"
m_e_fr:   .string "la demo n'a pas tenu une image de la carte par image dessinee (voir GFX_VFRAME ci-dessus)\r"
m_a1:     .string "demo : "
m_a2:     .string " images dessinees, GFX_VFRAME + "
m_a3:     .string " en "
m_a4:     .string " ms : "
m_a5:     .string " images/s, "
m_a6:     .string " triangles/s envoyes, GFX_REJ = "
m_a7:     .string " (aucun triangle rejete attendu)\r"
m_a_ok:   .string "demo : une image de la carte par image dessinee, aucun mot de commande perdu\r"
m_pt:     .string ","
m_err:    .string "ERREUR : "
m_w0:     .string "bits d'echec (1 carte, 2 SDRAM, 4 pixels, 8 compteurs, 16 GFX_REJ, 32 images, 64 debit, 128 FIFO) : "
m_ok:     .string "RESULTAT : OK"
m_ko:     .string "RESULTAT : ECHEC (voir l'UART)"
m_touche: .string " - une touche : retour au moniteur"
m_cr:     .string "\r"
m_sp:     .string " "

; =============================================================================
;  gfx_cube.asm : DEMO 3D DE LA CARTE GRAPHIQUE (rapport 16, etape 7) : deux cubes pleins, colores en Gouraud
;  (aucun texte affiche ne contient « > » suivi d'une espace : im1send.py et l'emulateur y verraient l'invite du moniteur)
;
;  Le CPU ne calcule plus aucun pixel ni aucune projection : il envoie, mot par mot dans GFX_CMD (0xF0A3), des commandes 3D (§10.3) :
;    SET_VIEW   (6 mots)  : centre de l'ecran (cx = 320 pixels, cy = 180), focale f = 400, K = 256 (profondeur Z = K x 65 536 / ze),
;                           NEAR = 1 (tout sommet dont ze <= 1 est derriere le plan proche) ;
;    SET_MATRIX (13 mots) : matrice 3 x 3 en Q2.14 (16 384 = 1,0) et translation (tx, ty, tz) : la rotation et la position d'un objet ;
;    VERTEX     (5 mots)  : x, y, z et couleur d'un sommet dans le repere de l'objet : la carte le transforme (matrice), le projette
;                           (une division par ze) et le garde dans son CACHE de 256 sommets ;
;    TRI        (2 mots)  : un triangle = 3 numeros de sommets du cache : un cube = 8 VERTEX + 12 TRI au lieu de 36 sommets ;
;    SET_STATE (0x0F)     : test Z + ecriture Z + Gouraud + ELIMINATION DES FACES ARRIERE (un triangle dont le sens de rotation est
;                           inverse a l'ecran, D < 0, est rejete et compte dans GFX_REJ, 0xF0B0).
;  Les matrices (120 images = 1 tour, 3 degres de rotation de base par image) sont calculees par outils/mk_gfx_cube.py avec le
;  modele de reference gfx_model.py : le CPU ne fait que les recopier (un cycle de 120 images, puis on recommence).
;  Surfaces (A16 = adresse de mot de 16 bits ; DISP_BASE_H = A16 >> 16) :
;    tampon 0 : A16 0x000000 (DISP_BASE_H 0) ; tampon 1 : 0x040000 (4) : 640 x 360 pixels RGB565, montres en x2 (1280 x 720) ;
;    plan Z : 0x080200 (8 / 0x0200) ; surface cachee des mesures de debit : 0x0C0000 (12).
;
;  Ce que fait le programme :
;    1. carte presente ? (LINK_STAT[2], GFX_ID 0x6F01), auto-test de la SDRAM fini (GFX_STAT[8]) ; sinon message et fin ;
;    2. controle : une image fixe (image IT du cycle) dessinee dans le tampon 0 : CLEAR couleur + Z, gros cube (3 faces avant,
;       les faces arriere sont rejetees), petit cube qui passe derriere (test Z), puis 5 triangles rejetes expres (un sommet derriere
;       le plan proche, un sommet hors format S12.4, deux sommets confondus, un sommet pile sur le plan proche : ze = NEAR, 2 sens).
;       Le programme attend GFX_STAT[1] = 0, verifie GFX_PIX, GFX_CERR (0 : les 4 commandes 3D sont connues), GFX_LOST (0) et
;       GFX_REJ (RJT : faces arriere + 5), puis RELIT par la fenetre 0xE000 (GWIN_BANK) NCHK pixels dont la valeur vient du modele ;
;    3. la scene de test est montree (SWAP p[0] = 0) pendant TSHOW images ;
;    4. DEMO ANIMEE en double tampon (NFR images, 5 s) : chaque image = SET_TARGET, CLEAR couleur + Z, gros cube, petit cube qui
;       tourne autour, SWAP p[0] = 1 (un seul echange par image, au blanking vertical). Le CPU consulte GFX_FREE avant d'ecrire
;       (controle de flux, §10.1) et ne perd jamais un mot. On compte GFX_VFRAME : une image de la carte par image dessinee
;       (60 images par seconde) ; GFX_REJ en fin de demo doit valoir la somme des faces arriere et rejets calcules par le modele ;
;       on affiche les images/s et les triangles/s (24 TRI envoyes par image) ;
;    5. DEBIT du moteur 3D, dans la surface cachee, SANS attendre le blanking : A = NBA images completes (CLEAR + 2 cubes) :
;       images/s maximum ; B = NBB paires de cubes sans CLEAR (ni test Z) ; C = NBC petits cubes (9 pixels) : le debit de la
;       geometrie seule (VERTEX, TRI), en microsecondes par cube et en milliers de triangles par seconde (le CPU doit envoyer 77 mots
;       par cube : ce sont le CPU et la liaison, pas le moteur, qui limitent cette mesure) ;
;       (apres une erreur des phases 2 ou 4 le programme s'arrete : rien d'autre n'aurait de sens)
;    6. « RESULTAT : OK » ou « RESULTAT : ECHEC (...) » a l'ecran (ligne 29) et sur l'UART ; une touche : GFX_DISP = 0
;       (la carte redevient un ecran de texte), ecran efface, retour au moniteur.
;
;  Ce que Teo voit sur l'ecran de la carte graphique (720p) : un message par phase (ligne 28), la scene de test (un cube vu avec
;  3 faces, degradees du rouge au vert et au bleu entre les sommets, un petit cube qui sort de derriere) pendant 2 s, puis 5 s de
;  demo : fond bleu sombre, un gros cube qui tourne sur ses trois axes, un petit cube qui tourne vite autour de lui et passe devant
;  et derriere, sans dechirure (un echange par image, au blanking). Puis les mesures (lignes 24 a 27) et le resultat.
;  Duree : environ 0,4 s de controle, 2 s de scene fixe, 5 s de demo, 1 s de mesures, puis l'attente d'une touche.
;
;  Carte graphique absente (LINK_STAT[2] = 0) : message, fin (rien ne se bloque).
;  Lancer : python3 outils/im1send.py exemples/gfx_cube.asm --follow     (ou « run gfx_cube.imx »)
;  Fabriquer GFX_CUBE.IMX :  python3 outils/mkimx.py exemples/gfx_cube.asm exemples/GFX_CUBE.IMX
;  Fabriquer ce fichier : python3 outils/mk_gfx_cube.py  (gabarit outils/gfx_cube.tpl + tables du modele ; --check pour verifier)
;
;  Registres : R4 = VB (variables), R5 = 0xF0A0 (GFX_ID ; GFX_STAT = 1(R5), GFX_FREE = 2(R5), GFX_CMD = 3(R5), GFX_VFRAME = 4(R5),
;  GWIN_BANK = 8(R5), GFX_DISP = 9(R5), DISP_BASE_H = 10(R5), DISP_BASE_L = 11(R5), DISP_W = 12(R5), DISP_H = 13(R5),
;  GFX_REJ = 16(R5), GFX_PIX = 17(R5), GFX_CERR = 18(R5), GFX_LOST = 19(R5)) ; R1-R3 : calculs ; R6 = pile ; R7 = adresse de retour.
;  Memoire : programme des 0x1100 (tables comprises : environ 0x2800) ; tampon de commandes CB 0x4000-0x41FF ; variables 0x6000-0x602F.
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
.equ NFR,     300             ; images de la demo animee
.equ TSHOW,   120             ; images de la scene de test montree
.equ NBA,     100             ; mesure A : images completes
.equ NBB,     100             ; mesure B : paires de cubes
.equ NBC,     300             ; mesure C : petits cubes
.equ TLIMV,   300             ; ms : delai maximum de l'auto-test de la SDRAM
.equ TIDLE,   3000            ; ms : delai maximum pour qu'une serie de commandes finisse
.equ TLIMF,   400             ; ms : delai maximum d'attente d'une place dans la FIFO
; constantes calculees par outils/mk_gfx_cube.py (valeurs du modele gfx_model.py)
.equ NA,     120              ; images par cycle de rotation (3 degres par image)
.equ IT,     25               ; image de la scene de test et des mesures
.equ NCHK,   96               ; points de controle de la scene de test
.equ EXPPIX, 2217              ; GFX_PIX attendu apres la scene de test (pixels ecrits / 256)
.equ RJT,    17               ; GFX_REJ attendu apres la scene de test (faces arriere + 5 triangles rejetes expres)
.equ RJA,    12               ; GFX_REJ attendu par tour de la mesure A (= image IT)
.equ RJC,    10               ; GFX_REJ attendu par tour de la mesure C (1 petit cube)
.equ WA,     157              ; mots d'un tour de la mesure A (CLEAR + 2 cubes)
.equ WB,     154              ; mots d'un tour de la mesure B (2 cubes)
.equ WC,     77               ; mots d'un tour de la mesure C (1 petit cube)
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
        CALL x_anim               ; 4. demo animee
        LW   R1, V_ERR(R4)
        TST  R1
        BNE  r_res                ; (pas de mesure de debit sur un moteur en panne)
        CALL x_bench              ; 5. debit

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
;   SET_TARGET couleur (tampon V_BK), CLEAR couleur + Z, gros cube, petit cube, SWAP  (165 mots)
x_frame: PUSH R7
        MOV  R1, R0
        LW   R2, V_BK(R4)
        CALL psett
        LI   R1, T_CLR
        LI   R2, T_CLRE-T_CLR
        CALL pcopy
        CALL pcubes
        LI   R1, 0x0701           ; SWAP p[0] = 1 : le moteur attend le blanking vertical
        CALL pw
        LW   R1, V_BK(R4)
        CALL pw
        MOV  R1, R0
        CALL pw
        CALL flush
        LW   R1, V_NTRI(R4)       ; 24 TRI par image
        ADDI R1, R1, 24
        SW   R1, V_NTRI(R4)
        LW   R1, V_BK(R4)
        LLI  R2, 4
        XOR  R1, R1, R2
        SW   R1, V_BK(R4)         ; l'autre tampon
        CALL nextidx              ; GFX_REJ attendu : + T_REJ[image] ; image suivante du cycle
        POP  R7
        RET

; nextidx : V_REXP += T_REJ[V_IDX] ; V_IDX = V_IDX + 1 (modulo NA)
nextidx: LW  R1, V_IDX(R4)
        LI   R2, T_REJ
        ADD  R2, R2, R1
        LW   R2, 0(R2)
        LW   R3, V_REXP(R4)
        ADD  R3, R3, R2
        SW   R3, V_REXP(R4)
        INC  R1
        LLI  R2, NA
        CMP  R1, R2
        BNE  ni_s
        MOV  R1, R0
ni_s:   SW   R1, V_IDX(R4)
        RET

; pcubes : les deux cubes de l'image V_IDX dans CB : SET_MATRIX + 8 VERTEX + 12 TRI, deux fois (2 x 77 mots)
pcubes: PUSH R7
        LI   R1, T_M1
        LI   R2, T_V1
        LI   R3, T_TRI1
        CALL pobj
        LI   R1, T_M2
        LI   R2, T_V2
        LI   R3, T_TRI2
        CALL pobj
        POP  R7
        RET

; pobj : R1 = table des matrices (13 mots par image), R2 = table des 8 VERTEX, R3 = table des 12 TRI : un cube dans CB
pobj:   PUSH R7
        PUSH R3
        PUSH R2
        LW   R2, V_IDX(R4)
        LLI  R3, 13
        MUL  R2, R2, R3
        ADD  R1, R1, R2           ; adresse de la ligne de l'image V_IDX
        LLI  R2, 13
        CALL pcopy                ; SET_MATRIX
        POP  R1
        LLI  R2, 40
        CALL pcopy                ; 8 VERTEX
        POP  R1
        LLI  R2, 24
        CALL pcopy                ; 12 TRI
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

; =============================================================================
;  5. debit du moteur 3D dans la surface cachee (A16 0x0C0000), sans attendre le blanking
; =============================================================================
x_bench: PUSH R7
        LI   R1, m_s5
        CALL x_msg
        LI   R1, TIDLE
        CALL widle
        LI   R1, T_BSET           ; SET_TARGET couleur : surface cachee
        LLI  R2, 5
        CALL sendtab
        LLI  R1, IT
        SW   R1, V_IDX(R4)        ; toujours l'image IT du cycle
        ; ---- A : images completes (CLEAR + 2 cubes) ----
        LI   R1, CB
        SW   R1, V_BP(R4)
        LI   R1, T_CLR
        LI   R2, T_CLRE-T_CLR
        CALL pcopy
        CALL pcubes
        LI   R1, NBA
        LLI  R2, RJA
        CALL bench
        LW   R1, V_MS(R4)         ; microsecondes par image = ms x 1000 / NBA (rate : n x 1000 / diviseur)
        LI   R2, NBA
        CALL rate
        SW   R1, V_UA(R4)
        LI   R1, NBA              ; images/s x 10 = NBA x 10 x 1000 / ms
        LLI  R2, 10
        MUL  R1, R1, R2
        LW   R2, V_MS(R4)
        CALL rate
        SW   R1, V_FA(R4)
        ; ---- B : paires de cubes sans CLEAR ni test Z ----
        LI   R1, T_ST0C
        LI   R2, T_ST0CE-T_ST0C
        CALL sendtab
        LI   R1, CB
        SW   R1, V_BP(R4)
        CALL pcubes
        LI   R1, NBB
        LLI  R2, RJA
        CALL bench
        LW   R1, V_MS(R4)
        LI   R2, NBB
        CALL rate
        SW   R1, V_UB(R4)
        LI   R1, 240              ; milliers de triangles/s x 10 = 24 x 10 triangles x 1000 / (us par tour)
        LW   R2, V_UB(R4)
        CALL rate
        SW   R1, V_KB(R4)
        ; ---- C : un petit cube (la geometrie domine) ----
        LI   R1, CB
        SW   R1, V_BP(R4)
        LI   R1, T_MT
        LLI  R2, 13
        CALL pcopy
        LI   R1, T_V1
        LLI  R2, 40
        CALL pcopy
        LI   R1, T_TRI1
        LLI  R2, 24
        CALL pcopy
        LI   R1, NBC
        LLI  R2, RJC
        CALL bench
        LW   R1, V_MS(R4)
        LI   R2, NBC
        CALL rate
        SW   R1, V_UC(R4)
        LI   R1, 120              ; 12 triangles x 10
        LW   R2, V_UC(R4)
        CALL rate
        SW   R1, V_KC(R4)
        LLI  R1, 80               ; 8 sommets x 10
        LW   R2, V_UC(R4)
        CALL rate
        SW   R1, V_VPS(R4)
        LI   R1, T_ST0F           ; etat de la demo
        LI   R2, T_ST0FE-T_ST0F
        CALL sendtab
        LI   R1, TIDLE
        CALL widle
        ; ---- compte rendu : UART ----
        LI   R1, m_b1
        CALL uputs
        LW   R1, V_UA(R4)
        CALL udec
        LI   R1, m_b1b
        CALL uputs
        LW   R1, V_FA(R4)
        CALL udec1
        LI   R1, m_b1c
        CALL uputs
        LI   R1, m_b2
        CALL uputs
        LW   R1, V_UB(R4)
        CALL udec
        LI   R1, m_b2b
        CALL uputs
        LW   R1, V_KB(R4)
        CALL udec1
        LI   R1, m_b2c
        CALL uputs
        LI   R1, m_b3
        CALL uputs
        LW   R1, V_UC(R4)
        CALL udec
        LI   R1, m_b3b
        CALL uputs
        LW   R1, V_KC(R4)
        CALL udec1
        LI   R1, m_b3c
        CALL uputs
        LW   R1, V_VPS(R4)
        CALL udec1
        LI   R1, m_b3d
        CALL uputs
        ; ---- ecran : lignes 24 a 27 ----
        LI   R1, m_v0
        LI   R2, VRAM+1920
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_FR(R4)
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_v1
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_FPS(R4)
        LLI  R3, 10
        DIVU R1, R1, R3
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_v2
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_TPS(R4)
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_v3
        LI   R3, 0x0F00
        CALL vput
        LI   R1, m_v4
        LI   R2, VRAM+2000
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_UA(R4)
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_v5
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_FA(R4)
        LLI  R3, 10
        DIVU R1, R1, R3
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_v6
        LI   R3, 0x0F00
        CALL vput
        LI   R1, m_v7
        LI   R2, VRAM+2080
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_UB(R4)
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_v8
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_KB(R4)
        LLI  R3, 10
        DIVU R1, R1, R3
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_v9
        LI   R3, 0x0F00
        CALL vput
        LI   R1, m_va
        LI   R2, VRAM+2160
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_UC(R4)
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_vb
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_KC(R4)
        LLI  R3, 10
        DIVU R1, R1, R3
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_vc
        LI   R3, 0x0F00
        CALL vput
        ; seuils : la demo doit tenir 60 images/s (mesure A : images completes sans attendre le blanking, au moins 60 par seconde)
        LW   R1, V_FA(R4)
        LI   R2, 600
        CMP  R1, R2
        BGEU xb_ok
        LI   R1, m_e_deb
        LLI  R2, 64
        CALL x_err
xb_ok:  POP  R7
        RET

; bench : le tampon CB contient un tour (V_BP - CB mots) ; R1 = nombre de tours, R2 = GFX_REJ attendu par tour
;         -> V_MS = duree (ms) ; GFX_REJ lu = tours x attendu (sinon bit 16 de V_ERR)
bench:  PUSH R7
        SW   R1, V_BR(R4)
        SW   R1, V_BN(R4)
        SW   R2, V_BE(R4)
        LI   R1, CB
        LW   R2, V_BP(R4)
        SUB  R2, R2, R1
        SW   R2, V_BW(R4)
        LI   R1, TIDLE
        CALL widle
        LW   R1, 16(R5)           ; GFX_REJ remis a 0
        LI   R2, TIMER
        LW   R1, 0(R2)
        SW   R1, V_T0(R4)
bn_lp:  LI   R1, CB
        LW   R2, V_BW(R4)
        CALL sendtab
        LW   R1, V_BR(R4)
        ADDI R1, R1, -1
        SW   R1, V_BR(R4)
        BNE  bn_lp
        LI   R1, TIDLE
        CALL widle
        LI   R2, TIMER
        LW   R1, 0(R2)
        LW   R2, V_T0(R4)
        SUB  R1, R1, R2
        TST  R1
        BNE  bn_m
        LLI  R1, 1
bn_m:   SW   R1, V_MS(R4)
        LW   R1, 16(R5)           ; GFX_REJ lu
        SW   R1, V_RE(R4)
        LW   R2, V_BN(R4)
        LW   R3, V_BE(R4)
        MUL  R2, R2, R3           ; attendu = tours x attendu par tour
        CMP  R1, R2
        BEQ  bn_e
        LI   R1, m_e_rej3
        LLI  R2, 16
        CALL x_err
        LW   R1, V_RE(R4)
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
bn_e:   POP  R7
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
; ---- commandes (mots de GFX_CMD) : chaque ligne = une commande complete (rapport 16 §10.2, §10.3) ----
T_INIT:
        .word 0x0100, 4, 0, 0x0280, 0x0168                         ; SET_TARGET
        .word 0x0101, 8, 0x0200, 0x0280, 0x0168                    ; SET_TARGET
        .word 0x0900, 0x000F                                       ; SET_STATE
        .word 0x1200, 0x1400, 0x0B40, 0x0190, 0x0100, 1            ; SET_VIEW
        .word 0x0203, 0, 0                                         ; CLEAR
T_INITE:
T_TEST:
        .word 0x0100, 0, 0, 0x0280, 0x0168                         ; SET_TARGET
        .word 0x0203, 0x0010, 0                                    ; CLEAR
        .word 0x1100, 0xF44A, 0x2FAE, 0x290E, 0xD44A, 0xDBCC, 0x1D93, 0x2D41, 0xE95F, 0x2731, 0, 0, 0x02BC ; SET_MATRIX
        .word 0x1300, 0xFF6A, 0xFF6A, 0xFF6A, 0x41C8               ; VERTEX 0
        .word 0x1301, 0xFF6A, 0xFF6A, 0x0096, 0x41DF               ; VERTEX 1
        .word 0x1302, 0xFF6A, 0x0096, 0xFF6A, 0x47A8               ; VERTEX 2
        .word 0x1303, 0xFF6A, 0x0096, 0x0096, 0x47BF               ; VERTEX 3
        .word 0x1304, 0x0096, 0xFF6A, 0xFF6A, 0xF9C8               ; VERTEX 4
        .word 0x1305, 0x0096, 0xFF6A, 0x0096, 0xF9DF               ; VERTEX 5
        .word 0x1306, 0x0096, 0x0096, 0xFF6A, 0xFFA8               ; VERTEX 6
        .word 0x1307, 0x0096, 0x0096, 0x0096, 0xFFBF               ; VERTEX 7
        .word 0x1400, 0x0302                                       ; TRI 0 3 2
        .word 0x1400, 0x0103                                       ; TRI 0 1 3
        .word 0x1404, 0x0607                                       ; TRI 4 6 7
        .word 0x1404, 0x0705                                       ; TRI 4 7 5
        .word 0x1400, 0x0405                                       ; TRI 0 4 5
        .word 0x1400, 0x0501                                       ; TRI 0 5 1
        .word 0x1402, 0x0706                                       ; TRI 2 7 6
        .word 0x1402, 0x0307                                       ; TRI 2 3 7
        .word 0x1400, 0x0604                                       ; TRI 0 6 4
        .word 0x1400, 0x0206                                       ; TRI 0 2 6
        .word 0x1401, 0x0507                                       ; TRI 1 5 7
        .word 0x1401, 0x0703                                       ; TRI 1 7 3
        .word 0x1100, 0xFAFB, 0x0D40, 0xEEA7, 0xED43, 0xF440, 0xFC73, 0xF4CD, 0x0DB8, 0x0DB8, 0xFEE2, 0xFFA1, 0x0361 ; SET_MATRIX
        .word 0x1308, 0xFF6A, 0xFF6A, 0xFF6A, 0x41C8               ; VERTEX 8
        .word 0x1309, 0xFF6A, 0xFF6A, 0x0096, 0xF9C8               ; VERTEX 9
        .word 0x130A, 0xFF6A, 0x0096, 0xFF6A, 0x47A8               ; VERTEX 10
        .word 0x130B, 0xFF6A, 0x0096, 0x0096, 0xFFA8               ; VERTEX 11
        .word 0x130C, 0x0096, 0xFF6A, 0xFF6A, 0x41DF               ; VERTEX 12
        .word 0x130D, 0x0096, 0xFF6A, 0x0096, 0xF9DF               ; VERTEX 13
        .word 0x130E, 0x0096, 0x0096, 0xFF6A, 0x47BF               ; VERTEX 14
        .word 0x130F, 0x0096, 0x0096, 0x0096, 0xFFBF               ; VERTEX 15
        .word 0x1408, 0x0B0A                                       ; TRI 8 11 10
        .word 0x1408, 0x090B                                       ; TRI 8 9 11
        .word 0x140C, 0x0E0F                                       ; TRI 12 14 15
        .word 0x140C, 0x0F0D                                       ; TRI 12 15 13
        .word 0x1408, 0x0C0D                                       ; TRI 8 12 13
        .word 0x1408, 0x0D09                                       ; TRI 8 13 9
        .word 0x140A, 0x0F0E                                       ; TRI 10 15 14
        .word 0x140A, 0x0B0F                                       ; TRI 10 11 15
        .word 0x1408, 0x0E0C                                       ; TRI 8 14 12
        .word 0x1408, 0x0A0E                                       ; TRI 8 10 14
        .word 0x1409, 0x0D0F                                       ; TRI 9 13 15
        .word 0x1409, 0x0F0B                                       ; TRI 9 15 11
        .word 0x1100, 0x4000, 0, 0, 0, 0x4000, 0, 0, 0, 0x4000, 0, 0, 0 ; SET_MATRIX
        .word 0x1310, 0, 0, 0xFFCE, 0xFFFF                         ; VERTEX 16
        .word 0x1311, 0, 0, 0x0064, 0xF800                         ; VERTEX 17
        .word 0x1312, 0x0064, 0, 0x0064, 0x07E0                    ; VERTEX 18
        .word 0x1313, 0x07D0, 0, 2, 0x001F                         ; VERTEX 19
        .word 0x1314, 0, 0, 1, 0xFFE0                              ; VERTEX 20
        .word 0x1315, 0x0014, 0, 0x0064, 0xF81F                    ; VERTEX 21
        .word 0x1316, 0, 0x001E, 0x0064, 0x07FF                    ; VERTEX 22
        .word 0x1410, 0x1112                                       ; TRI 16 17 18
        .word 0x1411, 0x1213                                       ; TRI 17 18 19
        .word 0x1411, 0x1112                                       ; TRI 17 17 18
        .word 0x1414, 0x1516                                       ; TRI 20 21 22
        .word 0x1414, 0x1615                                       ; TRI 20 22 21
T_TESTE:
T_SW0:
        .word 0x0700, 0, 0                                         ; SWAP
T_SW0E:
T_CLR:
        .word 0x0203, 0x0010, 0                                    ; CLEAR
T_CLRE:
T_BSET:
        .word 0x0100, 0x000C, 0, 0x0280, 0x0168                    ; SET_TARGET
T_BSETE:
T_ST0C:
        .word 0x0900, 0x000C                                       ; SET_STATE
T_ST0CE:
T_ST0F:
        .word 0x0900, 0x000F                                       ; SET_STATE
T_ST0FE:
; ---- les deux cubes : 8 sommets de chaque (couleurs differentes) et les 12 triangles (le meme maillage, sommets n0 .. n0 + 7) ----
T_V1:
        .word 0x1300, 0xFF6A, 0xFF6A, 0xFF6A, 0x41C8               ; VERTEX 0
        .word 0x1301, 0xFF6A, 0xFF6A, 0x0096, 0x41DF               ; VERTEX 1
        .word 0x1302, 0xFF6A, 0x0096, 0xFF6A, 0x47A8               ; VERTEX 2
        .word 0x1303, 0xFF6A, 0x0096, 0x0096, 0x47BF               ; VERTEX 3
        .word 0x1304, 0x0096, 0xFF6A, 0xFF6A, 0xF9C8               ; VERTEX 4
        .word 0x1305, 0x0096, 0xFF6A, 0x0096, 0xF9DF               ; VERTEX 5
        .word 0x1306, 0x0096, 0x0096, 0xFF6A, 0xFFA8               ; VERTEX 6
        .word 0x1307, 0x0096, 0x0096, 0x0096, 0xFFBF               ; VERTEX 7
T_V1E:
T_V2:
        .word 0x1308, 0xFF6A, 0xFF6A, 0xFF6A, 0x41C8               ; VERTEX 8
        .word 0x1309, 0xFF6A, 0xFF6A, 0x0096, 0xF9C8               ; VERTEX 9
        .word 0x130A, 0xFF6A, 0x0096, 0xFF6A, 0x47A8               ; VERTEX 10
        .word 0x130B, 0xFF6A, 0x0096, 0x0096, 0xFFA8               ; VERTEX 11
        .word 0x130C, 0x0096, 0xFF6A, 0xFF6A, 0x41DF               ; VERTEX 12
        .word 0x130D, 0x0096, 0xFF6A, 0x0096, 0xF9DF               ; VERTEX 13
        .word 0x130E, 0x0096, 0x0096, 0xFF6A, 0x47BF               ; VERTEX 14
        .word 0x130F, 0x0096, 0x0096, 0x0096, 0xFFBF               ; VERTEX 15
T_V2E:
T_TRI1:
        .word 0x1400, 0x0302                                       ; TRI 0 3 2
        .word 0x1400, 0x0103                                       ; TRI 0 1 3
        .word 0x1404, 0x0607                                       ; TRI 4 6 7
        .word 0x1404, 0x0705                                       ; TRI 4 7 5
        .word 0x1400, 0x0405                                       ; TRI 0 4 5
        .word 0x1400, 0x0501                                       ; TRI 0 5 1
        .word 0x1402, 0x0706                                       ; TRI 2 7 6
        .word 0x1402, 0x0307                                       ; TRI 2 3 7
        .word 0x1400, 0x0604                                       ; TRI 0 6 4
        .word 0x1400, 0x0206                                       ; TRI 0 2 6
        .word 0x1401, 0x0507                                       ; TRI 1 5 7
        .word 0x1401, 0x0703                                       ; TRI 1 7 3
T_TRI1E:
T_TRI2:
        .word 0x1408, 0x0B0A                                       ; TRI 8 11 10
        .word 0x1408, 0x090B                                       ; TRI 8 9 11
        .word 0x140C, 0x0E0F                                       ; TRI 12 14 15
        .word 0x140C, 0x0F0D                                       ; TRI 12 15 13
        .word 0x1408, 0x0C0D                                       ; TRI 8 12 13
        .word 0x1408, 0x0D09                                       ; TRI 8 13 9
        .word 0x140A, 0x0F0E                                       ; TRI 10 15 14
        .word 0x140A, 0x0B0F                                       ; TRI 10 11 15
        .word 0x1408, 0x0E0C                                       ; TRI 8 14 12
        .word 0x1408, 0x0A0E                                       ; TRI 8 10 14
        .word 0x1409, 0x0D0F                                       ; TRI 9 13 15
        .word 0x1409, 0x0F0B                                       ; TRI 9 15 11
T_TRI2E:
; ---- un petit cube (mesure C) ----
T_MT:
        .word 0x1100, 0, 0x0333, 0x058B, 0, 0x058B, 0xFCCD, 0xF99A, 0, 0, 0, 0, 0x02BC ; SET_MATRIX
T_MTE:
; ---- faces arriere et triangles rejetes par image du cycle (GFX_REJ attendu, calcule par le modele) ----
T_REJ:   ; 120 images
        .word 0x0012, 0x0010, 0x000E, 0x000C, 0x000C, 0x000C, 0x000C, 0x000C, 0x000E, 0x0010, 0x0012, 0x0010
        .word 0x000E, 0x000E, 0x000E, 0x0012, 0x000E, 0x000E, 0x000C, 0x000E, 0x000E, 0x0010, 0x000C, 0x000C
        .word 0x000C, 0x000C, 0x000C, 0x000E, 0x000E, 0x0012, 0x0012, 0x0012, 0x000F, 0x0010, 0x000C, 0x000C
        .word 0x000C, 0x000C, 0x000C, 0x000E, 0x000E, 0x0010, 0x000E, 0x0010, 0x0010, 0x0012, 0x000F, 0x000E
        .word 0x000E, 0x0012, 0x0012, 0x0010, 0x000E, 0x000C, 0x000C, 0x000E, 0x000D, 0x000C, 0x000E, 0x0010
        .word 0x0012, 0x0010, 0x000E, 0x000C, 0x000C, 0x000C, 0x000C, 0x000C, 0x000E, 0x0010, 0x0012, 0x0012
        .word 0x000E, 0x000E, 0x0011, 0x0012, 0x0010, 0x0010, 0x000E, 0x0010, 0x000E, 0x000E, 0x000C, 0x000C
        .word 0x000C, 0x000C, 0x000C, 0x000E, 0x000E, 0x0010, 0x0012, 0x0010, 0x000E, 0x000E, 0x000C, 0x000C
        .word 0x000E, 0x000C, 0x000C, 0x000E, 0x000E, 0x0010, 0x0010, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012
        .word 0x0012, 0x0014, 0x0014, 0x0012, 0x0010, 0x000C, 0x000C, 0x000C, 0x000C, 0x000C, 0x000E, 0x0010
T_REJE:
; ---- SET_MATRIX de chaque image du cycle : cube 1 (rotation seule), puis cube 2 (rotation, echelle 0,35, position sur le cercle) ----
T_M1:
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
T_M1E:
T_M2:
        .word 0x1100, 0x1666, 0x0000, 0x0000, 0x0000, 0x1666, 0x0000, 0x0000, 0x0000, 0x1666, 0x014A, 0x0000, 0x02BC   ; image 0
        .word 0x1100, 0x163F, 0xFF35, 0x027E, 0x012A, 0x161D, 0xFC9F, 0xFDA9, 0x037C, 0x1601, 0x0148, 0x0017, 0x02DE   ; image 1
        .word 0x1100, 0x15CA, 0xFF34, 0x0521, 0x024A, 0x1556, 0xF994, 0xFB58, 0x06C5, 0x14D7, 0x0143, 0x002D, 0x0301   ; image 2
        .word 0x1100, 0x150B, 0xFFFB, 0x07AF, 0x0355, 0x1434, 0xF6EC, 0xF914, 0x09AC, 0x12FB, 0x013A, 0x0041, 0x0322   ; image 3
        .word 0x1100, 0x1404, 0x0178, 0x09F2, 0x0441, 0x12D7, 0xF4A7, 0xF6E4, 0x0C07, 0x108E, 0x012D, 0x0052, 0x0342   ; image 4
        .word 0x1100, 0x12BD, 0x038D, 0x0BC0, 0x0505, 0x1159, 0xF2C0, 0xF4CD, 0x0DB8, 0x0DB8, 0x011E, 0x005F, 0x0361   ; image 5
        .word 0x1100, 0x113C, 0x0610, 0x0CF6, 0x059A, 0x0FD0, 0xF128, 0xF2D5, 0x0EA9, 0x0AA7, 0x010B, 0x0069, 0x037E   ; image 6
        .word 0x1100, 0x0F8A, 0x08D3, 0x0D81, 0x05F7, 0x0E48, 0xEFCE, 0xF103, 0x0ED5, 0x078F, 0x00F5, 0x006D, 0x0399   ; image 7
        .word 0x1100, 0x0DB1, 0x0BA6, 0x0D5D, 0x0619, 0x0CC3, 0xEEA1, 0xEF5B, 0x0E41, 0x04A2, 0x00DD, 0x006D, 0x03B1   ; image 8
        .word 0x1100, 0x0BBB, 0x0E5B, 0x0C92, 0x05FA, 0x0B40, 0xED93, 0xEDE1, 0x0D01, 0x020F, 0x00C2, 0x0069, 0x03C7   ; image 9
        .word 0x1100, 0x09B3, 0x10CD, 0x0B33, 0x059A, 0x09B3, 0xEC9A, 0xEC9A, 0x0B33, 0x0000, 0x00A5, 0x005F, 0x03DA   ; image 10
        .word 0x1100, 0x07A4, 0x12DC, 0x095D, 0x04F6, 0x0812, 0xEBB4, 0xEB89, 0x0900, 0xFE93, 0x0086, 0x0052, 0x03E9   ; image 11
        .word 0x1100, 0x059A, 0x1476, 0x0732, 0x0412, 0x064F, 0xEAE5, 0xEAB2, 0x0695, 0xFDDC, 0x0066, 0x0041, 0x03F6   ; image 12
        .word 0x1100, 0x039F, 0x1592, 0x04D4, 0x02EE, 0x0462, 0xEA3B, 0xEA17, 0x0426, 0xFDE3, 0x0045, 0x002D, 0x03FF   ; image 13
        .word 0x1100, 0x01BD, 0x1634, 0x0265, 0x0191, 0x0246, 0xE9C5, 0xE9B9, 0x01E5, 0xFEA0, 0x0022, 0x0017, 0x0404   ; image 14
        .word 0x1100, 0x0000, 0x1666, 0x0000, 0x0000, 0x0000, 0xE99A, 0xE99A, 0x0000, 0x0000, 0x0000, 0x0000, 0x0406   ; image 15
        .word 0x1100, 0xFE6F, 0x163B, 0xFDBA, 0xFE43, 0xFD9B, 0xE9CC, 0xE9B9, 0xFEA0, 0x01E5, 0xFFDE, 0xFFE9, 0x0404   ; image 16
        .word 0x1100, 0xFD12, 0x15C5, 0xFB9E, 0xFC61, 0xFB2C, 0xEA6E, 0xEA17, 0xFDE3, 0x0426, 0xFFBB, 0xFFD3, 0x03FF   ; image 17
        .word 0x1100, 0xFBEE, 0x151B, 0xF9B1, 0xFA66, 0xF8CE, 0xEB8A, 0xEAB2, 0xFDDC, 0x0695, 0xFF9A, 0xFFBF, 0x03F6   ; image 18
        .word 0x1100, 0xFB0A, 0x144C, 0xF7EE, 0xF85C, 0xF6A3, 0xED24, 0xEB89, 0xFE93, 0x0900, 0xFF7A, 0xFFAE, 0x03E9   ; image 19
        .word 0x1100, 0xFA66, 0x1366, 0xF64D, 0xF64D, 0xF4CD, 0xEF33, 0xEC9A, 0x0000, 0x0B33, 0xFF5B, 0xFFA1, 0x03DA   ; image 20
        .word 0x1100, 0xFA06, 0x126D, 0xF4C0, 0xF445, 0xF36E, 0xF1A5, 0xEDE1, 0x020F, 0x0D01, 0xFF3E, 0xFF97, 0x03C7   ; image 21
        .word 0x1100, 0xF9E7, 0x115F, 0xF33D, 0xF24F, 0xF2A3, 0xF45A, 0xEF5B, 0x04A2, 0x0E41, 0xFF23, 0xFF93, 0x03B1   ; image 22
        .word 0x1100, 0xFA09, 0x1032, 0xF1B8, 0xF076, 0xF27F, 0xF72D, 0xF103, 0x078F, 0x0ED5, 0xFF0B, 0xFF93, 0x0399   ; image 23
        .word 0x1100, 0xFA66, 0x0ED8, 0xF030, 0xEEC4, 0xF30A, 0xF9F0, 0xF2D5, 0x0AA7, 0x0EA9, 0xFEF5, 0xFF97, 0x037E   ; image 24
        .word 0x1100, 0xFAFB, 0x0D40, 0xEEA7, 0xED43, 0xF440, 0xFC73, 0xF4CD, 0x0DB8, 0x0DB8, 0xFEE2, 0xFFA1, 0x0361   ; image 25
        .word 0x1100, 0xFBBF, 0x0B59, 0xED29, 0xEBFC, 0xF60E, 0xFE88, 0xF6E4, 0x108E, 0x0C07, 0xFED3, 0xFFAE, 0x0342   ; image 26
        .word 0x1100, 0xFCAB, 0x0914, 0xEBCC, 0xEAF5, 0xF851, 0x0005, 0xF914, 0x12FB, 0x09AC, 0xFEC6, 0xFFBF, 0x0322   ; image 27
        .word 0x1100, 0xFDB6, 0x066C, 0xEAAA, 0xEA36, 0xFADF, 0x00CC, 0xFB58, 0x14D7, 0x06C5, 0xFEBD, 0xFFD3, 0x0301   ; image 28
        .word 0x1100, 0xFED6, 0x0361, 0xE9E3, 0xE9C1, 0xFD82, 0x00CB, 0xFDA9, 0x1601, 0x037C, 0xFEB8, 0xFFE9, 0x02DE   ; image 29
        .word 0x1100, 0x0000, 0x0000, 0xE99A, 0xE99A, 0x0000, 0x0000, 0x0000, 0x1666, 0x0000, 0xFEB6, 0x0000, 0x02BC   ; image 30
        .word 0x1100, 0x012A, 0xFC61, 0xE9ED, 0xE9C1, 0x0220, 0xFE7A, 0x0257, 0x1601, 0xFC84, 0xFEB8, 0x0017, 0x029A   ; image 31
        .word 0x1100, 0x024A, 0xF8A7, 0xEAF7, 0xEA36, 0x03AE, 0xFC58, 0x04A8, 0x14D7, 0xF93B, 0xFEBD, 0x002D, 0x0277   ; image 32
        .word 0x1100, 0x0355, 0xF4FE, 0xECC7, 0xEAF5, 0x0480, 0xF9C6, 0x06EC, 0x12FB, 0xF654, 0xFEC6, 0x0041, 0x0256   ; image 33
        .word 0x1100, 0x0441, 0xF197, 0xEF63, 0xEBFC, 0x0479, 0xF6FE, 0x091C, 0x108E, 0xF3F9, 0xFED3, 0x0052, 0x0236   ; image 34
        .word 0x1100, 0x0505, 0xEEA7, 0xF2C0, 0xED43, 0x038D, 0xF440, 0x0B33, 0x0DB8, 0xF248, 0xFEE2, 0x005F, 0x0217   ; image 35
        .word 0x1100, 0x059A, 0xEC60, 0xF6C5, 0xEEC4, 0x01C3, 0xF1CD, 0x0D2B, 0x0AA7, 0xF157, 0xFEF5, 0x0069, 0x01FA   ; image 36
        .word 0x1100, 0x05F7, 0xEAEE, 0xFB4B, 0xF076, 0xFF33, 0xEFE3, 0x0EFD, 0x078F, 0xF12B, 0xFF0B, 0x006D, 0x01DF   ; image 37
        .word 0x1100, 0x0619, 0xEA72, 0x001E, 0xF24F, 0xFC09, 0xEEB9, 0x10A5, 0x04A2, 0xF1BF, 0xFF23, 0x006D, 0x01C7   ; image 38
        .word 0x1100, 0x05FA, 0xEB00, 0x0501, 0xF445, 0xF87B, 0xEE76, 0x121F, 0x020F, 0xF2FF, 0xFF3E, 0x0069, 0x01B1   ; image 39
        .word 0x1100, 0x059A, 0xEC9A, 0x09B3, 0xF64D, 0xF4CD, 0xEF33, 0x1366, 0x0000, 0xF4CD, 0xFF5B, 0x005F, 0x019E   ; image 40
        .word 0x1100, 0x04F6, 0xEF30, 0x0DF2, 0xF85C, 0xF144, 0xF0F5, 0x1477, 0xFE93, 0xF700, 0xFF7A, 0x0052, 0x018F   ; image 41
        .word 0x1100, 0x0412, 0xF2A2, 0x1182, 0xFA66, 0xEE27, 0xF3AD, 0x154E, 0xFDDC, 0xF96B, 0xFF9A, 0x0041, 0x0182   ; image 42
        .word 0x1100, 0x02EE, 0xF6C0, 0x1430, 0xFC61, 0xEBB6, 0xF73A, 0x15E9, 0xFDE3, 0xFBDA, 0xFFBB, 0x002D, 0x0179   ; image 43
        .word 0x1100, 0x0191, 0xFB4B, 0x15D8, 0xFE43, 0xEA25, 0xFB6B, 0x1647, 0xFEA0, 0xFE1B, 0xFFDE, 0x0017, 0x0174   ; image 44
        .word 0x1100, 0x0000, 0x0000, 0x1666, 0x0000, 0xE99A, 0x0000, 0x1666, 0x0000, 0x0000, 0x0000, 0x0000, 0x0172   ; image 45
        .word 0x1100, 0xFE43, 0x0495, 0x15DB, 0x0191, 0xEA28, 0x04B5, 0x1647, 0x01E5, 0x0160, 0x0022, 0xFFE9, 0x0174   ; image 46
        .word 0x1100, 0xFC61, 0x08C6, 0x144A, 0x02EE, 0xEBD0, 0x0940, 0x15E9, 0x0426, 0x021D, 0x0045, 0xFFD3, 0x0179   ; image 47
        .word 0x1100, 0xFA66, 0x0C53, 0x11D9, 0x0412, 0xEE7E, 0x0D5E, 0x154E, 0x0695, 0x0224, 0x0066, 0xFFBF, 0x0182   ; image 48
        .word 0x1100, 0xF85C, 0x0F0B, 0x0EBC, 0x04F6, 0xF20E, 0x10D0, 0x1477, 0x0900, 0x016D, 0x0086, 0xFFAE, 0x018F   ; image 49
        .word 0x1100, 0xF64D, 0x10CD, 0x0B33, 0x059A, 0xF64D, 0x1366, 0x1366, 0x0B33, 0x0000, 0x00A5, 0xFFA1, 0x019E   ; image 50
        .word 0x1100, 0xF445, 0x118A, 0x0785, 0x05FA, 0xFAFF, 0x1500, 0x121F, 0x0D01, 0xFDF1, 0x00C2, 0xFF97, 0x01B1   ; image 51
        .word 0x1100, 0xF24F, 0x1147, 0x03F7, 0x0619, 0xFFE2, 0x158E, 0x10A5, 0x0E41, 0xFB5E, 0x00DD, 0xFF93, 0x01C7   ; image 52
        .word 0x1100, 0xF076, 0x101D, 0x00CD, 0x05F7, 0x04B5, 0x1512, 0x0EFD, 0x0ED5, 0xF871, 0x00F5, 0xFF93, 0x01DF   ; image 53
        .word 0x1100, 0xEEC4, 0x0E33, 0xFE3D, 0x059A, 0x093B, 0x13A0, 0x0D2B, 0x0EA9, 0xF559, 0x010B, 0xFF97, 0x01FA   ; image 54
        .word 0x1100, 0xED43, 0x0BC0, 0xFC73, 0x0505, 0x0D40, 0x1159, 0x0B33, 0x0DB8, 0xF248, 0x011E, 0xFFA1, 0x0217   ; image 55
        .word 0x1100, 0xEBFC, 0x0902, 0xFB87, 0x0441, 0x109D, 0x0E69, 0x091C, 0x0C07, 0xEF72, 0x012D, 0xFFAE, 0x0236   ; image 56
        .word 0x1100, 0xEAF5, 0x063A, 0xFB80, 0x0355, 0x1339, 0x0B02, 0x06EC, 0x09AC, 0xED05, 0x013A, 0xFFBF, 0x0256   ; image 57
        .word 0x1100, 0xEA36, 0x03A8, 0xFC52, 0x024A, 0x1509, 0x0759, 0x04A8, 0x06C5, 0xEB29, 0x0143, 0xFFD3, 0x0277   ; image 58
        .word 0x1100, 0xE9C1, 0x0186, 0xFDE0, 0x012A, 0x1613, 0x039F, 0x0257, 0x037C, 0xE9FF, 0x0148, 0xFFE9, 0x029A   ; image 59
        .word 0x1100, 0xE99A, 0x0000, 0x0000, 0x0000, 0x1666, 0x0000, 0x0000, 0x0000, 0xE99A, 0x014A, 0x0000, 0x02BC   ; image 60
        .word 0x1100, 0xE9C1, 0xFF35, 0x027E, 0xFED6, 0x161D, 0xFC9F, 0xFDA9, 0xFC84, 0xE9FF, 0x0148, 0x0017, 0x02DE   ; image 61
        .word 0x1100, 0xEA36, 0xFF34, 0x0521, 0xFDB6, 0x1556, 0xF994, 0xFB58, 0xF93B, 0xEB29, 0x0143, 0x002D, 0x0301   ; image 62
        .word 0x1100, 0xEAF5, 0xFFFB, 0x07AF, 0xFCAB, 0x1434, 0xF6EC, 0xF914, 0xF654, 0xED05, 0x013A, 0x0041, 0x0322   ; image 63
        .word 0x1100, 0xEBFC, 0x0178, 0x09F2, 0xFBBF, 0x12D7, 0xF4A7, 0xF6E4, 0xF3F9, 0xEF72, 0x012D, 0x0052, 0x0342   ; image 64
        .word 0x1100, 0xED43, 0x038D, 0x0BC0, 0xFAFB, 0x1159, 0xF2C0, 0xF4CD, 0xF248, 0xF248, 0x011E, 0x005F, 0x0361   ; image 65
        .word 0x1100, 0xEEC4, 0x0610, 0x0CF6, 0xFA66, 0x0FD0, 0xF128, 0xF2D5, 0xF157, 0xF559, 0x010B, 0x0069, 0x037E   ; image 66
        .word 0x1100, 0xF076, 0x08D3, 0x0D81, 0xFA09, 0x0E48, 0xEFCE, 0xF103, 0xF12B, 0xF871, 0x00F5, 0x006D, 0x0399   ; image 67
        .word 0x1100, 0xF24F, 0x0BA6, 0x0D5D, 0xF9E7, 0x0CC3, 0xEEA1, 0xEF5B, 0xF1BF, 0xFB5E, 0x00DD, 0x006D, 0x03B1   ; image 68
        .word 0x1100, 0xF445, 0x0E5B, 0x0C92, 0xFA06, 0x0B40, 0xED93, 0xEDE1, 0xF2FF, 0xFDF1, 0x00C2, 0x0069, 0x03C7   ; image 69
        .word 0x1100, 0xF64D, 0x10CD, 0x0B33, 0xFA66, 0x09B3, 0xEC9A, 0xEC9A, 0xF4CD, 0x0000, 0x00A5, 0x005F, 0x03DA   ; image 70
        .word 0x1100, 0xF85C, 0x12DC, 0x095D, 0xFB0A, 0x0812, 0xEBB4, 0xEB89, 0xF700, 0x016D, 0x0086, 0x0052, 0x03E9   ; image 71
        .word 0x1100, 0xFA66, 0x1476, 0x0732, 0xFBEE, 0x064F, 0xEAE5, 0xEAB2, 0xF96B, 0x0224, 0x0066, 0x0041, 0x03F6   ; image 72
        .word 0x1100, 0xFC61, 0x1592, 0x04D4, 0xFD12, 0x0462, 0xEA3B, 0xEA17, 0xFBDA, 0x021D, 0x0045, 0x002D, 0x03FF   ; image 73
        .word 0x1100, 0xFE43, 0x1634, 0x0265, 0xFE6F, 0x0246, 0xE9C5, 0xE9B9, 0xFE1B, 0x0160, 0x0022, 0x0017, 0x0404   ; image 74
        .word 0x1100, 0x0000, 0x1666, 0x0000, 0x0000, 0x0000, 0xE99A, 0xE99A, 0x0000, 0x0000, 0x0000, 0x0000, 0x0406   ; image 75
        .word 0x1100, 0x0191, 0x163B, 0xFDBA, 0x01BD, 0xFD9B, 0xE9CC, 0xE9B9, 0x0160, 0xFE1B, 0xFFDE, 0xFFE9, 0x0404   ; image 76
        .word 0x1100, 0x02EE, 0x15C5, 0xFB9E, 0x039F, 0xFB2C, 0xEA6E, 0xEA17, 0x021D, 0xFBDA, 0xFFBB, 0xFFD3, 0x03FF   ; image 77
        .word 0x1100, 0x0412, 0x151B, 0xF9B1, 0x059A, 0xF8CE, 0xEB8A, 0xEAB2, 0x0224, 0xF96B, 0xFF9A, 0xFFBF, 0x03F6   ; image 78
        .word 0x1100, 0x04F6, 0x144C, 0xF7EE, 0x07A4, 0xF6A3, 0xED24, 0xEB89, 0x016D, 0xF700, 0xFF7A, 0xFFAE, 0x03E9   ; image 79
        .word 0x1100, 0x059A, 0x1366, 0xF64D, 0x09B3, 0xF4CD, 0xEF33, 0xEC9A, 0x0000, 0xF4CD, 0xFF5B, 0xFFA1, 0x03DA   ; image 80
        .word 0x1100, 0x05FA, 0x126D, 0xF4C0, 0x0BBB, 0xF36E, 0xF1A5, 0xEDE1, 0xFDF1, 0xF2FF, 0xFF3E, 0xFF97, 0x03C7   ; image 81
        .word 0x1100, 0x0619, 0x115F, 0xF33D, 0x0DB1, 0xF2A3, 0xF45A, 0xEF5B, 0xFB5E, 0xF1BF, 0xFF23, 0xFF93, 0x03B1   ; image 82
        .word 0x1100, 0x05F7, 0x1032, 0xF1B8, 0x0F8A, 0xF27F, 0xF72D, 0xF103, 0xF871, 0xF12B, 0xFF0B, 0xFF93, 0x0399   ; image 83
        .word 0x1100, 0x059A, 0x0ED8, 0xF030, 0x113C, 0xF30A, 0xF9F0, 0xF2D5, 0xF559, 0xF157, 0xFEF5, 0xFF97, 0x037E   ; image 84
        .word 0x1100, 0x0505, 0x0D40, 0xEEA7, 0x12BD, 0xF440, 0xFC73, 0xF4CD, 0xF248, 0xF248, 0xFEE2, 0xFFA1, 0x0361   ; image 85
        .word 0x1100, 0x0441, 0x0B59, 0xED29, 0x1404, 0xF60E, 0xFE88, 0xF6E4, 0xEF72, 0xF3F9, 0xFED3, 0xFFAE, 0x0342   ; image 86
        .word 0x1100, 0x0355, 0x0914, 0xEBCC, 0x150B, 0xF851, 0x0005, 0xF914, 0xED05, 0xF654, 0xFEC6, 0xFFBF, 0x0322   ; image 87
        .word 0x1100, 0x024A, 0x066C, 0xEAAA, 0x15CA, 0xFADF, 0x00CC, 0xFB58, 0xEB29, 0xF93B, 0xFEBD, 0xFFD3, 0x0301   ; image 88
        .word 0x1100, 0x012A, 0x0361, 0xE9E3, 0x163F, 0xFD82, 0x00CB, 0xFDA9, 0xE9FF, 0xFC84, 0xFEB8, 0xFFE9, 0x02DE   ; image 89
        .word 0x1100, 0x0000, 0x0000, 0xE99A, 0x1666, 0x0000, 0x0000, 0x0000, 0xE99A, 0x0000, 0xFEB6, 0x0000, 0x02BC   ; image 90
        .word 0x1100, 0xFED6, 0xFC61, 0xE9ED, 0x163F, 0x0220, 0xFE7A, 0x0257, 0xE9FF, 0x037C, 0xFEB8, 0x0017, 0x029A   ; image 91
        .word 0x1100, 0xFDB6, 0xF8A7, 0xEAF7, 0x15CA, 0x03AE, 0xFC58, 0x04A8, 0xEB29, 0x06C5, 0xFEBD, 0x002D, 0x0277   ; image 92
        .word 0x1100, 0xFCAB, 0xF4FE, 0xECC7, 0x150B, 0x0480, 0xF9C6, 0x06EC, 0xED05, 0x09AC, 0xFEC6, 0x0041, 0x0256   ; image 93
        .word 0x1100, 0xFBBF, 0xF197, 0xEF63, 0x1404, 0x0479, 0xF6FE, 0x091C, 0xEF72, 0x0C07, 0xFED3, 0x0052, 0x0236   ; image 94
        .word 0x1100, 0xFAFB, 0xEEA7, 0xF2C0, 0x12BD, 0x038D, 0xF440, 0x0B33, 0xF248, 0x0DB8, 0xFEE2, 0x005F, 0x0217   ; image 95
        .word 0x1100, 0xFA66, 0xEC60, 0xF6C5, 0x113C, 0x01C3, 0xF1CD, 0x0D2B, 0xF559, 0x0EA9, 0xFEF5, 0x0069, 0x01FA   ; image 96
        .word 0x1100, 0xFA09, 0xEAEE, 0xFB4B, 0x0F8A, 0xFF33, 0xEFE3, 0x0EFD, 0xF871, 0x0ED5, 0xFF0B, 0x006D, 0x01DF   ; image 97
        .word 0x1100, 0xF9E7, 0xEA72, 0x001E, 0x0DB1, 0xFC09, 0xEEB9, 0x10A5, 0xFB5E, 0x0E41, 0xFF23, 0x006D, 0x01C7   ; image 98
        .word 0x1100, 0xFA06, 0xEB00, 0x0501, 0x0BBB, 0xF87B, 0xEE76, 0x121F, 0xFDF1, 0x0D01, 0xFF3E, 0x0069, 0x01B1   ; image 99
        .word 0x1100, 0xFA66, 0xEC9A, 0x09B3, 0x09B3, 0xF4CD, 0xEF33, 0x1366, 0x0000, 0x0B33, 0xFF5B, 0x005F, 0x019E   ; image 100
        .word 0x1100, 0xFB0A, 0xEF30, 0x0DF2, 0x07A4, 0xF144, 0xF0F5, 0x1477, 0x016D, 0x0900, 0xFF7A, 0x0052, 0x018F   ; image 101
        .word 0x1100, 0xFBEE, 0xF2A2, 0x1182, 0x059A, 0xEE27, 0xF3AD, 0x154E, 0x0224, 0x0695, 0xFF9A, 0x0041, 0x0182   ; image 102
        .word 0x1100, 0xFD12, 0xF6C0, 0x1430, 0x039F, 0xEBB6, 0xF73A, 0x15E9, 0x021D, 0x0426, 0xFFBB, 0x002D, 0x0179   ; image 103
        .word 0x1100, 0xFE6F, 0xFB4B, 0x15D8, 0x01BD, 0xEA25, 0xFB6B, 0x1647, 0x0160, 0x01E5, 0xFFDE, 0x0017, 0x0174   ; image 104
        .word 0x1100, 0x0000, 0x0000, 0x1666, 0x0000, 0xE99A, 0x0000, 0x1666, 0x0000, 0x0000, 0x0000, 0x0000, 0x0172   ; image 105
        .word 0x1100, 0x01BD, 0x0495, 0x15DB, 0xFE6F, 0xEA28, 0x04B5, 0x1647, 0xFE1B, 0xFEA0, 0x0022, 0xFFE9, 0x0174   ; image 106
        .word 0x1100, 0x039F, 0x08C6, 0x144A, 0xFD12, 0xEBD0, 0x0940, 0x15E9, 0xFBDA, 0xFDE3, 0x0045, 0xFFD3, 0x0179   ; image 107
        .word 0x1100, 0x059A, 0x0C53, 0x11D9, 0xFBEE, 0xEE7E, 0x0D5E, 0x154E, 0xF96B, 0xFDDC, 0x0066, 0xFFBF, 0x0182   ; image 108
        .word 0x1100, 0x07A4, 0x0F0B, 0x0EBC, 0xFB0A, 0xF20E, 0x10D0, 0x1477, 0xF700, 0xFE93, 0x0086, 0xFFAE, 0x018F   ; image 109
        .word 0x1100, 0x09B3, 0x10CD, 0x0B33, 0xFA66, 0xF64D, 0x1366, 0x1366, 0xF4CD, 0x0000, 0x00A5, 0xFFA1, 0x019E   ; image 110
        .word 0x1100, 0x0BBB, 0x118A, 0x0785, 0xFA06, 0xFAFF, 0x1500, 0x121F, 0xF2FF, 0x020F, 0x00C2, 0xFF97, 0x01B1   ; image 111
        .word 0x1100, 0x0DB1, 0x1147, 0x03F7, 0xF9E7, 0xFFE2, 0x158E, 0x10A5, 0xF1BF, 0x04A2, 0x00DD, 0xFF93, 0x01C7   ; image 112
        .word 0x1100, 0x0F8A, 0x101D, 0x00CD, 0xFA09, 0x04B5, 0x1512, 0x0EFD, 0xF12B, 0x078F, 0x00F5, 0xFF93, 0x01DF   ; image 113
        .word 0x1100, 0x113C, 0x0E33, 0xFE3D, 0xFA66, 0x093B, 0x13A0, 0x0D2B, 0xF157, 0x0AA7, 0x010B, 0xFF97, 0x01FA   ; image 114
        .word 0x1100, 0x12BD, 0x0BC0, 0xFC73, 0xFAFB, 0x0D40, 0x1159, 0x0B33, 0xF248, 0x0DB8, 0x011E, 0xFFA1, 0x0217   ; image 115
        .word 0x1100, 0x1404, 0x0902, 0xFB87, 0xFBBF, 0x109D, 0x0E69, 0x091C, 0xF3F9, 0x108E, 0x012D, 0xFFAE, 0x0236   ; image 116
        .word 0x1100, 0x150B, 0x063A, 0xFB80, 0xFCAB, 0x1339, 0x0B02, 0x06EC, 0xF654, 0x12FB, 0x013A, 0xFFBF, 0x0256   ; image 117
        .word 0x1100, 0x15CA, 0x03A8, 0xFC52, 0xFDB6, 0x1509, 0x0759, 0x04A8, 0xF93B, 0x14D7, 0x0143, 0xFFD3, 0x0277   ; image 118
        .word 0x1100, 0x163F, 0x0186, 0xFDE0, 0xFED6, 0x1613, 0x039F, 0x0257, 0xFC84, 0x1601, 0x0148, 0xFFE9, 0x029A   ; image 119
T_M2E:
; ---- points de controle de la scene de test : x, y, couleur attendue (valeurs de gfx_model.py ; verifiees a la main dans test_gfx_geo_emu.py) ----
CHK:
        .word 0x0000, 0x0000, 0x0010, 0x027F, 0x0000, 0x0010
        .word 0x0000, 0x0167, 0x0010, 0x027F, 0x0167, 0x0010
        .word 0x0140, 0x00B4, 0x460A, 0x018E, 0x0098, 0x46F5
        .word 0x011E, 0x006E, 0x43EF, 0x00DD, 0x00AB, 0x8B48
        .word 0x010C, 0x00EC, 0xAD68, 0x0145, 0x004F, 0x4379
        .word 0x010A, 0x0058, 0x42D1, 0x015A, 0x00CF, 0x4709
        .word 0x0192, 0x005E, 0x455E, 0x013D, 0x00A3, 0x45AC
        .word 0x0103, 0x00DB, 0x9D08, 0x0113, 0x0053, 0x42B3
        .word 0x014C, 0x00C8, 0x46A8, 0x00DC, 0x007E, 0x4AE8
        .word 0x017E, 0x004A, 0x441F, 0x0137, 0x005C, 0x43B5
        .word 0x013A, 0x00B5, 0x45E9, 0x0110, 0x00B1, 0x5CE8
        .word 0x0128, 0x0057, 0x4334, 0x0114, 0x0084, 0x442C
        .word 0x0192, 0x005D, 0x455E, 0x011C, 0x00D3, 0x7D88
        .word 0x00C9, 0x00B3, 0xB228, 0x015B, 0x0053, 0x43FA
        .word 0x00AF, 0x00D7, 0x59D6, 0x00F3, 0x0067, 0x42EC
        .word 0x00E5, 0x0080, 0x4328, 0x00F6, 0x00E7, 0xC468
        .word 0x012B, 0x00E6, 0x8628, 0x0111, 0x00DB, 0x8D68
        .word 0x015A, 0x0054, 0x43FA, 0x019D, 0x00D9, 0xD7BE
        .word 0x00B1, 0x00DC, 0x41D9, 0x0156, 0x00AB, 0x464D
        .word 0x00F4, 0x0050, 0x4210, 0x016A, 0x007F, 0x45B5
        .word 0x0176, 0x004E, 0x443E, 0x0185, 0x00D4, 0x77B2
        .word 0x0173, 0x0069, 0x4559, 0x00FE, 0x0090, 0x4408
        .word 0x014F, 0x00B1, 0x464C, 0x0163, 0x006C, 0x4517
        .word 0x018D, 0x00D0, 0x87B5, 0x0149, 0x0065, 0x4475
        .word 0x010E, 0x00D8, 0x8D48, 0x01B5, 0x0094, 0x4799
        .word 0x0169, 0x00D5, 0x478A, 0x0131, 0x00F4, 0x8E88
        .word 0x01B6, 0x0075, 0x46FE, 0x012D, 0x0061, 0x43B3
        .word 0x00B5, 0x00DB, 0x4237, 0x0121, 0x00D8, 0x7DC8
        .word 0x0109, 0x00E9, 0xAD48, 0x0202, 0x0052, 0x0010
        .word 0x0048, 0x00CF, 0x0010, 0x0244, 0x0027, 0x0010
        .word 0x0118, 0x0132, 0x0010, 0x01CB, 0x0019, 0x0010
        .word 0x0231, 0x0139, 0x0010, 0x0108, 0x0018, 0x0010
        .word 0x026E, 0x0150, 0x0010, 0x01AB, 0x005D, 0x0010
        .word 0x00D4, 0x011A, 0x0010, 0x0065, 0x012B, 0x0010
        .word 0x004E, 0x00F5, 0x0010, 0x00C0, 0x00CC, 0x42AF
        .word 0x00D9, 0x00EF, 0xF2C8, 0x0119, 0x011E, 0xE628
        .word 0x0130, 0x00EC, 0x8668, 0x018B, 0x00D7, 0x97B6
        .word 0x010B, 0x00C8, 0x7D08, 0x0108, 0x00B9, 0x6CC8
        .word 0x01B2, 0x009E, 0x4FB9, 0x0189, 0x00B7, 0x4791
        .word 0x00BF, 0x0074, 0x61C8, 0x00FE, 0x0117, 0xFCA8
        .word 0x013F, 0x00C8, 0x4668, 0x0161, 0x00FE, 0x8FAB
        .word 0x00DD, 0x00F6, 0xFB08, 0x010E, 0x00D3, 0x8528
        .word 0x0143, 0x00EB, 0x76E8, 0x00EE, 0x00C5, 0x9408
        .word 0x011B, 0x0133, 0xFE28, 0x014A, 0x006F, 0x44D4
        .word 0x0179, 0x0084, 0x4635, 0x016C, 0x00FA, 0xA7AF
        .word 0x0198, 0x00E4, 0xEFBF, 0x018B, 0x0098, 0x46F5
        .word 0x00B7, 0x00D3, 0x4214, 0x0114, 0x0093, 0x448A
        .word 0x016F, 0x00F4, 0x9FAF, 0x016B, 0x00E5, 0x5FAB
CHKE:
hbuf:   .word 0, 0, 0, 0, 0

; ---- textes (ASCII : ils passent aussi par l'UART) ----
m_titre:  .string "gfx_cube : geometrie 3D de la carte graphique (rapport 16, etape 7)"
m_abs:    .string "Carte graphique ABSENTE (LINK_STAT[2] = 0) : rien a montrer. Verifier : carte graphique programmee,\rmasse commune, CLK, RST_N, fil RDY_N. Sans carte graphique, le reste d'IM-1 marche comme avant.\rfin du test\r"
m_bad1:   .string "Carte graphique EN PANNE : GFX_ID = "
m_bad2:   .string " au lieu de 6F01 (lancer gfx_link_test)\rRESULTAT : ECHEC (liaison)\rfin du test\r"
m_id:     .string "carte graphique : GFX_ID = 6F01\r"
m_nofin:  .string "L'auto-test de la SDRAM ne finit pas (GFX_STAT[8] reste a 0 apres 300 ms) : lancer gfx_sdram\r"
m_f720:   .string "carte graphique en 1280x720 : image 640x360 montree en x2\r"
m_f480:   .string "carte graphique en 640x480 : image 640x360 montree au centre en x1\r"
m_sdko:   .string "SDRAM de la carte pas prete (GFX_STAT[4] = 0 ou [9] = 1) : lancer gfx_sdram\r"
m_s1:     .string "initialisation : tampon 1 efface, SET_VIEW, SET_STATE, affichage de la carte en image F16"
m_s2:     .string "controle : une image fixe (2 cubes + 5 triangles rejetes) dans le tampon 0, relue par la fenetre 0xE000"
m_s3:     .string "scene de test montree (tampon 0) : un gros cube, un petit cube qui passe derriere"
m_s4:     .string "demo animee en double tampon : 2 cubes en Gouraud, test Z, faces arriere eliminees"
m_s5:     .string "debit du moteur 3D : images completes, paires de cubes, petits cubes (surface cachee)"
m_ck1:    .string "controle : GFX_STAT, GFX_PIX, GFX_REJ, GFX_CERR, puis les pixels relus\r"
m_ck2:    .string "pixels relus : "
m_ck3:    .string " points de controle faux\r"
m_e_st:   .string "apres la scene de test GFX_STAT[1] devrait valoir 0 et [2] 1 (moteur au repos, FIFO vide)\r"
m_e_st10: .string "GFX_STAT[10] = 1 : un mot de commande a ete perdu (FIFO pleine)\r"
m_e_px:   .string "GFX_PIX n'a pas la valeur du modele (EXPPIX = pixels ecrits / 256) : lu "
m_e_rej:  .string "GFX_REJ de la scene de test n'a pas la valeur du modele (RJT : faces arriere + 5 triangles rejetes expres) : lu "
m_e_rej2: .string "GFX_REJ de la demo n'a pas la valeur du modele (somme de T_REJ) : lu "
m_e_rej3: .string "GFX_REJ d'une mesure de debit n'a pas la valeur du modele : lu "
m_e_cerr: .string "GFX_CERR devrait valoir 0 (SET_MATRIX, SET_VIEW, VERTEX, TRI sont connus) : lu "
m_e_lost: .string "GFX_LOST : des mots de commande ont ete perdus : "
m_e_pix:  .string "ERREUR pixel ("
m_virg:   .string ","
m_att:    .string ") attendu "
m_att2:   .string "attendu "
m_lu:     .string "lu "
m_e_idle: .string "le moteur ne finit pas (GFX_STAT[1] reste a 1)\r"
m_e_vf:   .string "GFX_VFRAME n'avance pas (pas de blanking vertical)\r"
m_e_fr:   .string "la demo n'a pas tenu une image de la carte par image dessinee (voir GFX_VFRAME ci-dessus)\r"
m_e_deb:  .string "mesure A : moins de 60 images completes par seconde : la demo ne tiendrait pas 60 images/s\r"
m_a1:     .string "demo : "
m_a2:     .string " images dessinees, GFX_VFRAME + "
m_a3:     .string " en "
m_a4:     .string " ms : "
m_a5:     .string " images/s, "
m_a6:     .string " triangles/s envoyes (24 par image), GFX_REJ = "
m_a7:     .string " (faces arriere et triangles rejetes)\r"
m_a_ok:   .string "demo : une image de la carte par image dessinee, aucun mot de commande perdu\r"
m_b1:     .string "mesure A : CLEAR + 2 cubes, sans attendre le blanking : "
m_b1b:    .string " us par image = "
m_b1c:    .string " images/s\r"
m_b2:     .string "mesure B : 2 cubes (24 TRI) sans CLEAR ni test Z : "
m_b2b:    .string " us par paire = "
m_b2c:    .string " milliers de triangles/s\r"
m_b3:     .string "mesure C : 1 petit cube (8 VERTEX, 12 TRI = 77 mots, limite par le CPU et la liaison) : "
m_b3b:    .string " us = "
m_b3c:    .string " milliers de triangles/s, "
m_b3d:    .string " milliers de sommets/s\r"
m_pt:     .string ","
m_v0:     .string "demo : "
m_v1:     .string " images, "
m_v2:     .string " images/s, "
m_v3:     .string " triangles/s"
m_v4:     .string "mesure A (CLEAR + 2 cubes, sans blanking) : "
m_v5:     .string " us par image = "
m_v6:     .string " images/s"
m_v7:     .string "mesure B (2 cubes sans CLEAR) : "
m_v8:     .string " us, "
m_v9:     .string " milliers de triangles/s"
m_va:     .string "mesure C (petit cube, 77 mots par cube) : "
m_vb:     .string " us, "
m_vc:     .string " milliers de triangles/s"
m_err:    .string "ERREUR : "
m_w0:     .string "bits d'echec (1 carte, 2 SDRAM, 4 pixels, 8 compteurs, 16 GFX_REJ, 32 images, 64 debit, 128 FIFO) : "
m_ok:     .string "RESULTAT : OK"
m_ko:     .string "RESULTAT : ECHEC (voir l'UART)"
m_touche: .string " - une touche : retour au moniteur"
m_cr:     .string "\r"
m_sp:     .string " "

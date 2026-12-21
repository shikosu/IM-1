; =============================================================================
;  gfx_2d.asm : ESSAI DU MOTEUR 2D DE LA CARTE GRAPHIQUE (rapport 16, etape 5)
;  (aucun texte affiche ne contient « > » suivi d'une espace : im1send.py et l'emulateur y verraient l'invite du moniteur)
;
;  Le CPU n'ecrit plus de pixels : il envoie des COMMANDES, mot par mot, dans GFX_CMD (0xF0A3). La carte les range dans une FIFO de
;  1 024 mots (GFX_FREE, 0xF0A2, dit combien de places sont libres : si on ecrit quand elle est pleine, le mot est PERDU et
;  GFX_LOST, 0xF0B3, le compte) et son moteur les execute dans sa SDRAM (§10). Commandes utilisees ici :
;    SET_TARGET (surface couleur, surface source), CLEAR, FILL_RECT, LINE (Bresenham), BLIT (avec recouvrement et transparence),
;    SET_KEY, SWAP (double tampon), plus des codes inconnus et des codes 3D (sautes) pour GFX_CERR.
;  Surfaces (A16 = adresse de mot de 16 bits ; DISP_BASE_H = A16 >> 16) :
;    tampon 0 : A16 0x000000 (DISP_BASE_H 0) ; tampon 1 : 0x040000 (4) : 640 x 360 pixels RGB565, montres en x2 (1280 x 720) ;
;    feuille de sprites : 0x080000 (8) : 128 x 32 = 4 sprites de 32 x 32, fond = couleur transparente KEY (0xF81F) ;
;    surface d'essai de debit : 0x0C0000 (12).
;
;  Ce que fait le programme :
;    1. carte presente ? (LINK_STAT[2], GFX_ID 0x6F01), auto-test de la SDRAM fini (GFX_STAT[8]) ; sinon message et fin ;
;    2. controle des commandes : dessine une scene de test dans le tampon 0 (rectangles coupes par la cible, w = 0 ou h negatif,
;       lignes dans les 8 octants, point isole, ligne coupee, 4 BLIT qui se recouvrent dans les 4 sens, sprites transparents, BLIT
;       coupe par la source et par la cible, codes inconnus, codes 3D), attend GFX_STAT[1] = 0 (moteur au repos), puis RELIT par
;       la fenetre 0xE000 (GWIN_BANK + 0xE000) 93 pixels dont la valeur est connue, et verifie GFX_PIX (pixels / 256, ici 995),
;       GFX_CERR (2 : les 2 codes inconnus ; les 5 codes 3D sautes ne comptent pas), GFX_LOST (0), GFX_STAT[1] et [2] ;
;    3. SWAP : avec p[0] = 0 le moteur n'attend pas le blanking (GFX_VFRAME ne bouge pas), avec p[0] = 1 il l'attend
;       (GFX_STAT[1] = 1 et [3] = 1 jusqu'au blanking, puis GFX_VFRAME + 1 exactement) ; la scene de test s'affiche 2 s ;
;    4. DEMO ANIMEE en double tampon (NFR images, 5 s) : chaque image = CLEAR, decor, etoile de 16 rayons qui rebondit (rayons coupes
;       par les bords), 4 bandes qui se recouvrent elles-memes en BLIT (droite, gauche, bas, haut), 7 sprites transparents qui
;       rebondissent (dont des parties hors de l'ecran), puis SWAP p[0] = 1 : un seul echange par image, jamais zero. Le CPU
;       consulte GFX_FREE avant d'ecrire (contrôle de flux, §10.1) et ne depasse jamais la FIFO. On compte GFX_VFRAME : il doit
;       avancer d'une image par image dessinee (60 images par seconde) ; GFX_PIX donne le nombre de pixels par image ;
;    5. DEBIT du moteur : 50 CLEAR de 640 x 360, 50 BLIT de 320 x 180 qui se recouvrent, 500 LINE de 640 pixels, dans une
;       surface cachee ; debit = GFX_PIX / duree (TIMER_MS) ;
;       (apres une erreur des phases 2 ou 3 le programme s'arrete la : rien d'autre n'aurait de sens)
;    6. « RESULTAT : OK » ou « RESULTAT : ECHEC (...) » a l'ecran (ligne 29) et sur l'UART ; une touche : GFX_DISP = 0
;       (la carte redevient un ecran de texte), ecran efface, retour au moniteur.
;
;  Ce que Teo voit sur l'ecran de la carte graphique (720p) : un message par phase (ligne 28), la scene de test (rectangles,
;  etoile de lignes blanches, copies jaunes et cyan, sprites) pendant 2 s, puis 5 s de demo : fond bleu sombre, cadre gris,
;  etoile multicolore qui roule dans le decor et dont les rayons sortent de l'ecran, 4 bandes de couleur qui se « bavent » en bas
;  de l'ecran, 7 sprites carres qui rebondissent ; sans dechirure (un echange par image, au blanking). Puis les debits mesures.
;  Duree : environ 0,3 s de controle, 2 s de scene fixe, 5 s de demo, 0,3 s de debit, puis l'attente d'une touche.
;
;  Carte graphique absente (LINK_STAT[2] = 0) : message, fin (rien ne se bloque).
;  Lancer : python3 outils/im1send.py exemples/gfx_2d.asm --follow     (ou « run gfx_2d.imx »)
;  Fabriquer GFX_2D.IMX :  python3 outils/mkimx.py exemples/gfx_2d.asm exemples/GFX_2D.IMX
;
;  Registres : R4 = VB (variables), R5 = 0xF0A0 (GFX_ID ; GFX_STAT = 1(R5), GFX_FREE = 2(R5), GFX_CMD = 3(R5), GFX_VFRAME = 4(R5),
;  GWIN_BANK = 8(R5), GFX_DISP = 9(R5), DISP_BASE_H = 10(R5), DISP_BASE_L = 11(R5), DISP_W = 12(R5), DISP_H = 13(R5),
;  GFX_PIX = 17(R5), GFX_CERR = 18(R5), GFX_LOST = 19(R5)) ; R1-R3 : calculs ; R6 = pile ; R7 = adresse de retour.
;  Memoire : programme des 0x1100 ; tampon de commandes CB 0x4000-0x41FF ; variables 0x6000-0x602F ; objets 0x6200-0x6226.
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
.equ CB,      0x4000          ; tampon de commandes (400 mots au plus)
.equ OBJ,     0x6200          ; objets : etoile (x, vx, y, vy) puis 7 sprites de 5 mots
; durees et nombres (modifiables : le test de l'emulateur les raccourcit)
.equ NFR,     300             ; images de la demo animee
.equ TSHOW,   120             ; images de la scene de test montree
.equ NSPR,    7               ; sprites
.equ NCHK,    93              ; points de controle de la scene de test
.equ EXPPIX,  995             ; GFX_PIX attendu apres la scene de test (pixels ecrits / 256, voir gfx_model.py)
.equ EXPCERR, 2               ; commandes inconnues de la scene de test
.equ TLIMV,   300             ; ms : delai maximum de l'auto-test de la SDRAM
.equ TIDLE,   3000            ; ms : delai maximum pour qu'une serie de commandes finisse
.equ TLIMF,   400             ; ms : delai maximum d'attente d'une place dans la FIFO
; variables : decalages par rapport a R4 (de -32 a 31)
.equ V_ERR,  -16              ; bits d'echec : 1 carte, 2 SDRAM, 4 pixels faux, 8 compteurs, 16 SWAP, 32 images, 64 debit, 128 FIFO
.equ V_P720, -15              ; 1 = carte en 720p
.equ V_BP,   -14              ; ou ecrire le prochain mot dans CB
.equ V_FR,   -13              ; images dessinees
.equ V_BK,   -12              ; DISP_BASE_H du tampon ou l'on dessine (0 ou 4)
.equ V_LIM,  -11              ; limite d'attente (TIMER_MS)
.equ V_T0,   -10              ; TIMER_MS au depart d'une mesure
.equ V_N0,   -9               ; GFX_VFRAME au depart d'une mesure
.equ V_PXS,  -8               ; somme des GFX_PIX / 16 pendant la demo
.equ V_BAD,  -7               ; pixels faux
.equ V_TMP,  -6               ; temporaire
.equ V_TMP2, -5               ; temporaire (pointeur dans CHK)
.equ V_CSR,  -4               ; CURSOR_CTRL du moniteur
.equ V_NCK,  -3               ; points restant a controler
.equ V_STAT, -2               ; GFX_STAT au depart
.equ V_I,    -1               ; indice de boucle
.equ V_S,    0                ; decalage des bandes (1 a 8)
.equ V_VF1,  1                ; images de la carte pendant la demo
.equ V_MS,   2                ; duree de la demo (ms)
.equ V_BT,   3                ; debit : table
.equ V_BW,   4                ; debit : nombre de mots
.equ V_BR,   5                ; debit : repetitions
.equ V_BU,   6                ; debit : GFX_PIX lu
.equ V_R1,   7                ; debit CLEAR (Mpixels/s)
.equ V_R2,   8                ; debit BLIT
.equ V_R3,   9                ; debit LINE
.equ V_M1,   10               ; ms CLEAR
.equ V_M2,   11               ; ms BLIT
.equ V_M3,   12               ; ms LINE
.equ V_AVG,  13               ; milliers de pixels par image (demo)
.equ V_N1,   14               ; GFX_VFRAME apres un SWAP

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
c_sd:   CALL x_init               ; tampon 1 noir, affichage de la carte en image F16
        CALL x_scene              ; 2. scene de test, controle
        LW   R1, V_ERR(R4)
        TST  R1
        BNE  r_res                ; le moteur ne fait pas ce qu'on lui demande : inutile de continuer
        CALL x_swap               ; 3. SWAP
        LW   R1, V_ERR(R4)
        TST  R1
        BNE  r_res
        LI   R1, m_s3b
        CALL x_msg
        LI   R1, TSHOW
        CALL wvf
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
;  1. le tampon 1 est efface (noir), puis la carte montre le tampon 1 en image F16 + texte par-dessus
; =============================================================================
x_init: PUSH R7
        LI   R1, m_s1
        CALL x_msg
        LI   R1, T_INIT
        LI   R2, T_INITE-T_INIT
        CALL sendtab
        LI   R1, TIDLE
        CALL widle
        LW   R1, 17(R5)           ; GFX_PIX, GFX_CERR, GFX_LOST remis a 0 (la lecture les efface)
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
;  2. la scene de test : feuille de sprites, scene, puis controle du moteur, des compteurs et de 93 pixels relus
; =============================================================================
x_scene: PUSH R7
        LI   R1, m_s2
        CALL x_msg
        LI   R1, T_SHEET
        LI   R2, T_SHEETE-T_SHEET
        CALL sendtab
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
        BLTU sc_p
        PUSH R1
        LI   R1, m_e_px
        LLI  R2, 8
        CALL x_err
        POP  R1
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
sc_p:   LW   R1, 18(R5)           ; GFX_CERR
        LLI  R2, EXPCERR
        CMP  R1, R2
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
        LLI  R1, NCHK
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
        POP  R7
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
;  3. SWAP : p[0] = 0 n'attend pas le blanking, p[0] = 1 l'attend
; =============================================================================
x_swap: PUSH R7
        LI   R1, m_s3
        CALL x_msg
        CALL wbe                  ; debut de l'image active : le prochain blanking est a 15 ms
        LW   R1, 4(R5)
        SW   R1, V_N0(R4)
        LI   R1, T_SW0
        LI   R2, T_SW0E-T_SW0
        CALL sendtab              ; SWAP p[0] = 0, tampon 1 (celui qui est deja montre)
        LI   R1, 100
        CALL widle
        LW   R1, 4(R5)
        LW   R2, V_N0(R4)
        CMP  R1, R2
        BEQ  sw_a
        LI   R1, m_e_sw0
        LLI  R2, 16
        CALL x_err
sw_a:   CALL wbe
        LW   R1, 4(R5)
        SW   R1, V_N0(R4)
        LI   R1, T_SW1
        LI   R2, T_SW1E-T_SW1
        CALL sendtab              ; SWAP p[0] = 1, tampon 0 (la scene de test)
        LW   R1, 1(R5)
        LLI  R2, 0x0A
        AND  R1, R1, R2
        CMP  R1, R2
        BEQ  sw_b
        LI   R1, m_e_sw1a         ; [1] = moteur occupe et [3] = echange en attente
        LLI  R2, 16
        CALL x_err
sw_b:   LI   R1, 100
        CALL widle
        LW   R1, 4(R5)
        LW   R2, V_N0(R4)
        SUB  R1, R1, R2
        LLI  R2, 1
        CMP  R1, R2
        BEQ  sw_c
        LI   R1, m_e_sw1b         ; GFX_VFRAME doit avoir avance d'une image exactement
        LLI  R2, 16
        CALL x_err
sw_c:   LW   R1, 10(R5)           ; DISP_BASE_H = 0 : le SWAP a ecrit la base
        TST  R1
        BEQ  sw_d
        LI   R1, m_e_sw1c
        LLI  R2, 16
        CALL x_err
sw_d:   LW   R1, 1(R5)
        LLI  R2, 8
        AND  R1, R1, R2           ; [3] retombe apres l'echange
        BEQ  sw_e
        LI   R1, m_e_sw1d
        LLI  R2, 16
        CALL x_err
sw_e:   LI   R1, m_sw_ok
        CALL uputs
        POP  R7
        RET

; wbe : attend la FIN du prochain blanking vertical (GFX_VFRAME change, puis GFX_STAT[6] = 0)
wbe:    PUSH R7
        LW   R1, 4(R5)
        SW   R1, V_TMP(R4)
        LLI  R1, 40
        CALL tlim
wb1:    LW   R1, 4(R5)
        LW   R2, V_TMP(R4)
        CMP  R1, R2
        BNE  wb2
        CALL tover
        TST  R1
        BEQ  wb1
wb2:    LW   R1, 1(R5)
        LLI  R2, 0x40
        AND  R1, R1, R2
        BEQ  wb3
        CALL tover
        TST  R1
        BEQ  wb2
wb3:    POP  R7
        RET

; =============================================================================
;  4. la demo animee : NFR images en double tampon
; =============================================================================
x_anim: PUSH R7
        LI   R1, m_s4
        CALL x_msg
        LI   R1, T_OBJ            ; objets
        LI   R2, OBJ
        LLI  R3, 39
xa_c:   LW   R7, 0(R1)
        SW   R7, 0(R2)
        INC  R1
        INC  R2
        DEC  R3
        BNE  xa_c
        LLI  R1, 4
        SW   R1, V_BK(R4)         ; on dessine dans le tampon 1 (le tampon 0 est montre)
        LW   R1, 17(R5)           ; GFX_PIX remis a 0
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
        CALL acc_pix
        LW   R1, 4(R5)
        LW   R2, V_N0(R4)
        SUB  R1, R1, R2
        SW   R1, V_VF1(R4)        ; images de la carte pendant la demo
        LI   R2, TIMER
        LW   R1, 0(R2)
        LW   R2, V_T0(R4)
        SUB  R1, R1, R2
        SW   R1, V_MS(R4)
        ; milliers de pixels par image = (somme / 16 / NFR) x 16 x 256 / 1000 = moyenne x 4,096 ~ moyenne x 128 / 31
        LW   R1, V_PXS(R4)
        LI   R2, NFR
        DIVU R1, R1, R2
        LI   R2, 128
        MUL  R1, R1, R2
        LLI  R2, 31
        DIVU R1, R1, R2
        SW   R1, V_AVG(R4)
        ; compte rendu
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
        LW   R1, V_AVG(R4)
        CALL udec
        LI   R1, m_a5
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

; acc_pix : V_PXS += GFX_PIX / 16
acc_pix: LW  R1, 17(R5)
        LLI  R2, 4
        SRL  R1, R1, R2
        LW   R2, V_PXS(R4)
        ADD  R2, R2, R1
        SW   R2, V_PXS(R4)
        RET

; x_frame : une image : commandes dans CB, envoyees par morceaux (flux controle par GFX_FREE), SWAP p[0] = 1
x_frame: PUSH R7
        ; ---- cible couleur = tampon de dessin, effacement, decor ----
        MOV  R1, R0
        LW   R2, V_BK(R4)
        CALL psett
        LI   R1, T_CLR
        LI   R2, T_CLRE-T_CLR
        CALL pcopy
        LI   R1, T_SCENE
        LI   R2, T_SCENEE-T_SCENE
        CALL pcopy
        CALL flush
        ; ---- l'etoile : 16 LINE (centre qui rebondit) ----
        LI   R1, OBJ
        LI   R2, 640
        CALL mv
        LI   R1, OBJ+2
        LI   R2, 360
        CALL mv
        SW   R0, V_I(R4)
sk_lp:  LI   R1, 0x0400           ; LINE
        CALL pw
        LI   R3, OBJ
        LW   R1, 0(R3)
        CALL pw                   ; x0 = centre
        LI   R3, OBJ
        LW   R1, 2(R3)
        CALL pw                   ; y0
        LW   R2, V_I(R4)
        LLI  R3, 1
        SLL  R2, R2, R3
        LI   R3, STAR
        ADD  R3, R3, R2           ; &STAR[k]
        SW   R3, V_TMP(R4)
        LW   R1, 0(R3)
        LI   R2, OBJ
        LW   R2, 0(R2)
        ADD  R1, R1, R2
        CALL pw                   ; x1 = centre + dx
        LW   R3, V_TMP(R4)
        LW   R1, 1(R3)
        LI   R2, OBJ
        LW   R2, 2(R2)
        ADD  R1, R1, R2
        CALL pw                   ; y1
        LW   R2, V_I(R4)
        LW   R3, V_FR(R4)
        ADD  R2, R2, R3
        LLI  R3, 15
        AND  R2, R2, R3
        LI   R3, PAL16
        ADD  R2, R2, R3
        LW   R1, 0(R2)
        CALL pw                   ; couleur (la palette tourne)
        LW   R1, V_I(R4)
        INC  R1
        SW   R1, V_I(R4)
        LLI  R2, 16
        CMP  R1, R2
        BNE  sk_lp
        CALL flush
        ; ---- 4 bandes recopiees sur elles-memes (BLIT recouvrants) : source = cible = tampon de dessin ----
        LLI  R1, 2
        LW   R2, V_BK(R4)
        CALL psett
        LW   R1, V_FR(R4)
        LLI  R2, 7
        AND  R1, R1, R2
        INC  R1
        SW   R1, V_S(R4)          ; decalage 1 a 8
        LI   R1, T_AR1
        LLI  R2, 29
        LW   R3, V_S(R4)
        CALL parea                ; vers la droite
        LI   R1, T_AR2
        LLI  R2, 29
        LW   R3, V_S(R4)
        NEG  R3, R3
        CALL parea                ; vers la gauche
        LI   R1, T_AR3
        LLI  R2, 30
        LW   R3, V_S(R4)
        CALL parea                ; vers le bas
        LI   R1, T_AR4
        LLI  R2, 30
        LW   R3, V_S(R4)
        NEG  R3, R3
        CALL parea                ; vers le haut
        CALL flush
        ; ---- les sprites : source = la feuille ----
        LI   R1, T_SRCSH
        LI   R2, T_SRCSHE-T_SRCSH
        CALL pcopy
        LI   R1, T_KEY
        LLI  R2, 2
        CALL pcopy
        SW   R0, V_I(R4)
sp_lp:  LW   R1, V_I(R4)
        LLI  R2, 5
        MUL  R1, R1, R2
        LI   R2, OBJ+4
        ADD  R1, R1, R2
        SW   R1, V_TMP(R4)        ; &sprite
        LI   R2, 672
        CALL mv                   ; x
        LW   R1, V_TMP(R4)
        ADDI R1, R1, 2
        LI   R2, 392
        CALL mv                   ; y
        LI   R1, 0x0501           ; BLIT transparent
        CALL pw
        LW   R2, V_FR(R4)
        LLI  R3, 3
        SRL  R2, R2, R3
        LW   R3, V_I(R4)
        ADD  R2, R2, R3
        LLI  R3, 3
        AND  R2, R2, R3
        LLI  R3, 5
        SLL  R1, R2, R3           ; sx = 32 x (sprite de l'image)
        CALL pw
        MOV  R1, R0
        CALL pw                   ; sy = 0
        LLI  R1, 32
        CALL pw                   ; w
        LLI  R1, 32
        CALL pw                   ; h
        LW   R3, V_TMP(R4)
        LW   R1, 0(R3)
        ADDI R1, R1, -32
        CALL pw                   ; dx
        LW   R3, V_TMP(R4)
        LW   R1, 2(R3)
        ADDI R1, R1, -32
        CALL pw                   ; dy
        LW   R1, V_I(R4)
        INC  R1
        SW   R1, V_I(R4)
        LLI  R2, NSPR
        CMP  R1, R2
        BNE  sp_lp
        ; ---- SWAP p[0] = 1 : cette image sera montree au prochain blanking ; le moteur attend, le CPU prepare la suivante ----
        LI   R1, 0x0701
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
        CALL acc_pix
        POP  R7
        RET

; mv : R1 = adresse de (position, vitesse), R2 = limite : position += vitesse ; hors de [0, limite) : rebond (la vitesse change de signe)
mv:     PUSH R7
        LW   R3, 0(R1)
        LW   R7, 1(R1)
        ADD  R3, R3, R7
        CMP  R3, R2
        BLTU mv_ok                ; (non signe : une position negative est « trop grande »)
        NEG  R7, R7
        SW   R7, 1(R1)
        ADD  R3, R3, R7
        ADD  R3, R3, R7
mv_ok:  SW   R3, 0(R1)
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

; parea : R1 = modele de 31 mots (4 FILL_RECT puis 1 BLIT), R2 = rang du mot a corriger, R3 = valeur a lui ajouter
parea:  PUSH R7
        SW   R2, V_TMP(R4)
        SW   R3, V_TMP2(R4)
        LW   R7, V_BP(R4)         ; ou le modele sera copie
        PUSH R7
        LLI  R2, 31
        CALL pcopy
        POP  R7
        LW   R2, V_TMP(R4)
        ADD  R7, R7, R2
        LW   R1, 0(R7)
        LW   R3, V_TMP2(R4)
        ADD  R1, R1, R3
        SW   R1, 0(R7)
        POP  R7
        RET

; =============================================================================
;  5. debit du moteur dans la surface cachee (A16 0x0C0000)
; =============================================================================
x_bench: PUSH R7
        LI   R1, m_s5
        CALL x_msg
        LI   R1, T_BSET
        LI   R2, T_BSETE-T_BSET
        CALL sendtab
        LI   R1, T_B1
        LI   R2, T_B1E-T_B1
        LLI  R3, 50
        CALL bench                ; 50 CLEAR de 640 x 360
        SW   R1, V_R1(R4)
        LW   R1, V_MS(R4)
        SW   R1, V_M1(R4)
        LI   R1, T_B2
        LI   R2, T_B2E-T_B2
        LLI  R3, 50
        CALL bench                ; 50 BLIT de 320 x 180 qui se recouvrent
        SW   R1, V_R2(R4)
        LW   R1, V_MS(R4)
        SW   R1, V_M2(R4)
        LI   R1, T_B3
        LI   R2, T_B3E-T_B3
        LI   R3, 500
        CALL bench                ; 500 LINE de 640 pixels
        SW   R1, V_R3(R4)
        LW   R1, V_MS(R4)
        SW   R1, V_M3(R4)
        ; UART
        LI   R1, m_b1
        CALL uputs
        LW   R1, V_R1(R4)
        CALL udec
        LI   R1, m_bm
        CALL uputs
        LW   R1, V_M1(R4)
        CALL udec
        LI   R1, m_bf
        CALL uputs
        LI   R1, m_b2
        CALL uputs
        LW   R1, V_R2(R4)
        CALL udec
        LI   R1, m_bm
        CALL uputs
        LW   R1, V_M2(R4)
        CALL udec
        LI   R1, m_bf
        CALL uputs
        LI   R1, m_b3
        CALL uputs
        LW   R1, V_R3(R4)
        CALL udec
        LI   R1, m_bm
        CALL uputs
        LW   R1, V_M3(R4)
        CALL udec
        LI   R1, m_bf
        CALL uputs
        ; ecran : lignes 24 a 27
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
        LW   R1, V_VF1(R4)
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_v2
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_AVG(R4)
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_v3
        LI   R3, 0x0F00
        CALL vput
        LI   R1, m_v4
        LI   R2, VRAM+2000
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_R1(R4)
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_v5
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_R2(R4)
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_v6
        LI   R3, 0x0F00
        CALL vput
        LW   R1, V_R3(R4)
        LI   R3, 0x0E00
        CALL vdec
        LI   R1, m_v7
        LI   R3, 0x0F00
        CALL vput
        ; seuils : un moteur trop lent est une panne (valeurs mesurees sur le RTL : CLEAR 137, BLIT 67, LINE 12)
        LW   R1, V_R1(R4)
        LLI  R2, 30
        CMP  R1, R2
        BLTU xb_bad
        LW   R1, V_R2(R4)
        LLI  R2, 15
        CMP  R1, R2
        BLTU xb_bad
        LW   R1, V_R3(R4)
        LLI  R2, 2
        CMP  R1, R2
        BLTU xb_bad
        POP  R7
        RET
xb_bad: LI   R1, m_e_deb
        LLI  R2, 64
        CALL x_err
        POP  R7
        RET

; bench : R1 = table de commandes, R2 = nombre de mots, R3 = repetitions -> R1 = debit en Mpixels/s, V_MS = duree (ms)
bench:  PUSH R7
        SW   R1, V_BT(R4)
        SW   R2, V_BW(R4)
        SW   R3, V_BR(R4)
        LI   R1, TIDLE
        CALL widle
        LW   R1, 17(R5)           ; GFX_PIX remis a 0
        LI   R2, TIMER
        LW   R1, 0(R2)
        SW   R1, V_T0(R4)
bn_lp:  LW   R1, V_BT(R4)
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
        LW   R1, 17(R5)           ; pixels / 256
        LW   R2, V_MS(R4)
        DIVU R1, R1, R2           ; pixels / 256 par ms
        LI   R2, 1000
        CMP  R1, R2
        BLTU bn_c
        MOV  R1, R2
bn_c:   LLI  R2, 64
        MUL  R1, R1, R2
        LLI  R2, 250
        DIVU R1, R1, R2           ; x 256 / 1000 : Mpixels/s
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
; ---- commandes (mots de GFX_CMD) : chaque ligne = une commande complete (rapport 16 §10.2) ----
T_INIT:
        .word 0x0100, 4, 0, 640, 360                               ; SET_TARGET
        .word 0x0201, 0, 0                                         ; CLEAR
T_INITE:
T_SHEET:
        .word 0x0100, 8, 0, 128, 32                                ; SET_TARGET
        .word 0x0201, 0xF81F, 0                                    ; CLEAR
        .word 0x0300, 6, 0, 20, 32, 0xF800                         ; FILL_RECT
        .word 0x0300, 0, 6, 32, 20, 0xF800                         ; FILL_RECT
        .word 0x0300, 3, 3, 26, 26, 0xF800                         ; FILL_RECT
        .word 0x0300, 10, 10, 12, 12, 0xFFFF                       ; FILL_RECT
        .word 0x0300, 38, 0, 20, 32, 2016                          ; FILL_RECT
        .word 0x0300, 32, 6, 32, 20, 2016                          ; FILL_RECT
        .word 0x0300, 35, 3, 26, 26, 2016                          ; FILL_RECT
        .word 0x0400, 36, 4, 59, 27, 0                             ; LINE
        .word 0x0400, 59, 4, 36, 27, 0                             ; LINE
        .word 0x0300, 70, 0, 20, 32, 31                            ; FILL_RECT
        .word 0x0300, 64, 6, 32, 20, 31                            ; FILL_RECT
        .word 0x0300, 67, 3, 26, 26, 31                            ; FILL_RECT
        .word 0x0300, 72, 8, 16, 16, 2047                          ; FILL_RECT
        .word 0x0300, 77, 13, 6, 6, 0                              ; FILL_RECT
        .word 0x0300, 102, 0, 20, 32, 0xFFE0                       ; FILL_RECT
        .word 0x0300, 96, 6, 32, 20, 0xFFE0                        ; FILL_RECT
        .word 0x0300, 99, 3, 26, 26, 0xFFE0                        ; FILL_RECT
        .word 0x0400, 112, 4, 123, 15, 2047                        ; LINE
        .word 0x0400, 123, 15, 112, 27, 2047                       ; LINE
        .word 0x0400, 112, 27, 100, 15, 2047                       ; LINE
        .word 0x0400, 100, 15, 112, 4, 2047                        ; LINE
T_SHEETE:
T_TEST:
        .word 0x0100, 0, 0, 640, 360                               ; SET_TARGET
        .word 0x0600, 0xF81F                                       ; SET_KEY
        .word 0x0201, 8452, 0                                      ; CLEAR
        .word 0x0300, 10, 10, 100, 50, 0xF800                      ; FILL_RECT
        .word 0x0300, 0xFFEC, 0xFFEC, 40, 40, 2016                 ; FILL_RECT
        .word 0x0300, 620, 340, 100, 100, 31                       ; FILL_RECT
        .word 0x0300, 200, 200, 0, 10, 0xFFFF                      ; FILL_RECT
        .word 0x0300, 210, 200, 10, 0xFFFB, 0xFFFF                 ; FILL_RECT
        .word 0x0400, 300, 20, 340, 20, 0xFFFF                     ; LINE
        .word 0x0400, 300, 30, 300, 70, 0xFFFF                     ; LINE
        .word 0x0400, 400, 20, 440, 60, 0xFFFF                     ; LINE
        .word 0x0400, 500, 20, 540, 30, 0xFFFF                     ; LINE
        .word 0x0400, 500, 50, 510, 90, 0xFFFF                     ; LINE
        .word 0x0400, 250, 250, 250, 250, 0xFFFF                   ; LINE
        .word 0x0400, 0xFFCE, 200, 50, 200, 0xFFFF                 ; LINE
        .word 0x0400, 450, 300, 490, 310, 0xFFFF                   ; LINE
        .word 0x0400, 450, 300, 460, 340, 0xFFFF                   ; LINE
        .word 0x0400, 450, 300, 440, 340, 0xFFFF                   ; LINE
        .word 0x0400, 450, 300, 410, 310, 0xFFFF                   ; LINE
        .word 0x0400, 450, 300, 410, 290, 0xFFFF                   ; LINE
        .word 0x0400, 450, 300, 440, 260, 0xFFFF                   ; LINE
        .word 0x0400, 450, 300, 460, 260, 0xFFFF                   ; LINE
        .word 0x0400, 450, 300, 490, 290, 0xFFFF                   ; LINE
        .word 0x0102, 0, 0, 640, 360                               ; SET_TARGET
        .word 0x0300, 100, 100, 20, 20, 0xFFE0                     ; FILL_RECT
        .word 0x0300, 110, 105, 5, 5, 2047                         ; FILL_RECT
        .word 0x0500, 100, 100, 20, 20, 104, 100                   ; BLIT
        .word 0x0300, 160, 100, 20, 20, 0xFFE0                     ; FILL_RECT
        .word 0x0300, 170, 105, 5, 5, 2047                         ; FILL_RECT
        .word 0x0500, 160, 100, 20, 20, 155, 100                   ; BLIT
        .word 0x0300, 220, 100, 20, 20, 0xFFE0                     ; FILL_RECT
        .word 0x0300, 230, 105, 5, 5, 2047                         ; FILL_RECT
        .word 0x0500, 220, 100, 20, 20, 220, 104                   ; BLIT
        .word 0x0300, 280, 100, 20, 20, 0xFFE0                     ; FILL_RECT
        .word 0x0300, 290, 105, 5, 5, 2047                         ; FILL_RECT
        .word 0x0500, 280, 100, 20, 20, 280, 95                    ; BLIT
        .word 0x0102, 8, 0, 128, 32                                ; SET_TARGET
        .word 0x0501, 0, 0, 32, 32, 300, 250                       ; BLIT
        .word 0x0500, 0, 0, 32, 32, 400, 250                       ; BLIT
        .word 0x0501, 32, 0, 32, 32, 0xFFF0, 0xFFF0                ; BLIT
        .word 0x0500, 0xFFF8, 0, 16, 8, 500, 300                   ; BLIT
        .word 0x0501, 64, 0, 32, 32, 630, 350                      ; BLIT
        .word 0x7F00                                               ; code inconnu 0x7F
        .word 0x0A55                                               ; code inconnu 0x0A
        .word 0x1405, 258                                          ; TRI
        .word 0x1300, 0, 0, 0, 0                                   ; VERTEX
        .word 0x1200, 0, 0, 0, 0, 0                                ; SET_VIEW
        .word 0x0900, 3                                            ; SET_STATE
        .word 0x0000                                               ; NOP
        .word 0x0300, 600, 10, 10, 10, 0xFFFF                      ; FILL_RECT
T_TESTE:
T_SW0:
        .word 0x0700, 4, 0                                         ; SWAP
T_SW0E:
T_SW1:
        .word 0x0701, 0, 0                                         ; SWAP
T_SW1E:
T_CLR:
        .word 0x0201, 16, 0                                        ; CLEAR
T_CLRE:
T_SCENE:
        .word 0x0300, 0, 0, 640, 4, 0xC618                         ; FILL_RECT
        .word 0x0300, 0, 356, 640, 4, 0xC618                       ; FILL_RECT
        .word 0x0300, 0, 0, 4, 360, 0xC618                         ; FILL_RECT
        .word 0x0300, 636, 0, 4, 360, 0xC618                       ; FILL_RECT
        .word 0x0300, 30, 30, 90, 50, 0xF800                       ; FILL_RECT
        .word 0x0300, 140, 30, 90, 50, 2016                        ; FILL_RECT
        .word 0x0300, 250, 30, 90, 50, 31                          ; FILL_RECT
        .word 0x0300, 0xFFF6, 0xFFF6, 40, 40, 0xFD20               ; FILL_RECT
        .word 0x0300, 610, 330, 60, 60, 2047                       ; FILL_RECT
        .word 0x0300, 400, 100, 0, 50, 0xFFFF                      ; FILL_RECT
        .word 0x0300, 420, 100, 30, 0xFFF6, 0xFFFF                 ; FILL_RECT
        .word 0x0400, 0xFF9C, 0xFFCE, 740, 410, 0x7BEF             ; LINE
        .word 0x0400, 639, 0, 0, 359, 0x7BEF                       ; LINE
        .word 0x0400, 0, 180, 639, 180, 0x39E7                     ; LINE
        .word 0x0400, 320, 0, 320, 359, 0x39E7                     ; LINE
T_SCENEE:
T_AR1:
        .word 0x0300, 20, 250, 20, 40, 0xF800                      ; FILL_RECT
        .word 0x0300, 40, 250, 20, 40, 2016                        ; FILL_RECT
        .word 0x0300, 60, 250, 20, 40, 0xFFE0                      ; FILL_RECT
        .word 0x0300, 80, 250, 20, 40, 2047                        ; FILL_RECT
        .word 0x0500, 20, 250, 80, 40, 20, 250                     ; BLIT
T_AR1E:
T_AR2:
        .word 0x0300, 120, 250, 20, 40, 0xF800                     ; FILL_RECT
        .word 0x0300, 140, 250, 20, 40, 2016                       ; FILL_RECT
        .word 0x0300, 160, 250, 20, 40, 0xFFE0                     ; FILL_RECT
        .word 0x0300, 180, 250, 20, 40, 2047                       ; FILL_RECT
        .word 0x0500, 120, 250, 80, 40, 120, 250                   ; BLIT
T_AR2E:
T_AR3:
        .word 0x0300, 220, 250, 80, 10, 0xF800                     ; FILL_RECT
        .word 0x0300, 220, 260, 80, 10, 2016                       ; FILL_RECT
        .word 0x0300, 220, 270, 80, 10, 0xFFE0                     ; FILL_RECT
        .word 0x0300, 220, 280, 80, 10, 2047                       ; FILL_RECT
        .word 0x0500, 220, 250, 80, 40, 220, 250                   ; BLIT
T_AR3E:
T_AR4:
        .word 0x0300, 320, 250, 80, 10, 0xF800                     ; FILL_RECT
        .word 0x0300, 320, 260, 80, 10, 2016                       ; FILL_RECT
        .word 0x0300, 320, 270, 80, 10, 0xFFE0                     ; FILL_RECT
        .word 0x0300, 320, 280, 80, 10, 2047                       ; FILL_RECT
        .word 0x0500, 320, 250, 80, 40, 320, 250                   ; BLIT
T_AR4E:
T_SRCSH:
        .word 0x0102, 8, 0, 128, 32                                ; SET_TARGET
T_SRCSHE:
T_KEY:
        .word 0x0600, 0xF81F                                       ; SET_KEY
T_KEYE:
T_BSET:
        .word 0x0100, 12, 0, 640, 360                              ; SET_TARGET
        .word 0x0102, 12, 0, 640, 360                              ; SET_TARGET
T_BSETE:
T_B1:
        .word 0x0201, 4660, 0                                      ; CLEAR
T_B1E:
T_B2:
        .word 0x0500, 0, 0, 320, 180, 1, 1                         ; BLIT
T_B2E:
T_B3:
        .word 0x0400, 0, 0, 639, 359, 0xFFFF                       ; LINE
T_B3E:
STAR:   ; 16 rayons de l'etoile : (dx, dy), rayon 90, tous les 22,5 degres (8 octants, 2 rayons chacun)
        .word 0x005A, 0x0000, 0x0053, 0x0022, 0x0040, 0x0040, 0x0022, 0x0053
        .word 0x0000, 0x005A, 0xFFDE, 0x0053, 0xFFC0, 0x0040, 0xFFAD, 0x0022
        .word 0xFFA6, 0x0000, 0xFFAD, 0xFFDE, 0xFFC0, 0xFFC0, 0xFFDE, 0xFFAD
        .word 0x0000, 0xFFA6, 0x0022, 0xFFAD, 0x0040, 0xFFC0, 0x0053, 0xFFDE
STARE:
PAL16:   ; couleurs des rayons
        .word 0xF800, 0xFBE0, 0xFFE0, 0x87E0, 0x07E0, 0x07F0, 0x07FF, 0x041F
        .word 0x001F, 0x801F, 0xF81F, 0xF810, 0xFFFF, 0xC618, 0x8410, 0xFD20
PAL16E:
T_OBJ:   ; objets : etoile (x, vx, y, vy), puis 7 sprites (x, vx, y, vy, libre)
        .word 0x0140, 0x0003, 0x00B4, 0x0002, 0x0064
        .word 0x0003, 0x003C, 0x0002, 0x0000, 0x00C8
        .word 0xFFFC, 0x0078, 0x0003, 0x0000, 0x012C
        .word 0x0002, 0x00C8, 0xFFFD, 0x0000, 0x0190
        .word 0xFFFD, 0x0104, 0x0002, 0x0000, 0x01F4
        .word 0x0004, 0x0028, 0xFFFE, 0x0000, 0x003C
        .word 0xFFFE, 0x012C, 0x0004, 0x0000, 0x0258
        .word 0x0003, 0x014A, 0xFFFD, 0x0000
T_OBJE:
; ---- points de controle de la scene de test : x, y, couleur attendue (valeurs de gfx_model.py ; verifiees a la main dans test_gfx_2d_emu.py) ----
CHK:
        .word 0x000A, 0x000A, 0x0000, 0x006D, 0x003B, 0xF800
        .word 0x006E, 0x003B, 0x2104, 0x000A, 0x003C, 0x2104
        .word 0x0009, 0x000A, 0x07E0, 0x0000, 0x0000, 0x0000
        .word 0x0013, 0x0013, 0x07E0, 0x0014, 0x0014, 0xF800
        .word 0x0014, 0x0013, 0xF800, 0x027F, 0x0167, 0x07FF
        .word 0x026C, 0x0154, 0x001F, 0x026B, 0x0154, 0x2104
        .word 0x00C8, 0x00C8, 0x2104, 0x00D2, 0x00C8, 0x2104
        .word 0x012C, 0x0014, 0xFFFF, 0x0140, 0x0014, 0xFFFF
        .word 0x0154, 0x0014, 0xFFFF, 0x0155, 0x0014, 0x2104
        .word 0x012B, 0x0014, 0x2104, 0x012C, 0x001E, 0xFFFF
        .word 0x012C, 0x0046, 0xFFFF, 0x012C, 0x0047, 0x2104
        .word 0x0190, 0x0014, 0xFFFF, 0x01A4, 0x0028, 0xFFFF
        .word 0x01B8, 0x003C, 0xFFFF, 0x01B9, 0x003C, 0x2104
        .word 0x01A5, 0x0028, 0x2104, 0x01F4, 0x0014, 0xFFFF
        .word 0x021C, 0x001E, 0xFFFF, 0x01F4, 0x0032, 0xFFFF
        .word 0x01FE, 0x005A, 0xFFFF, 0x00FA, 0x00FA, 0xFFFF
        .word 0x0000, 0x00C8, 0xFFFF, 0x0032, 0x00C8, 0xFFFF
        .word 0x0033, 0x00C8, 0x2104, 0x01EA, 0x0136, 0xFFFF
        .word 0x01CC, 0x0154, 0xFFFF, 0x01B8, 0x0154, 0xFFFF
        .word 0x019A, 0x0136, 0xFFFF, 0x019A, 0x0122, 0xFFFF
        .word 0x01B8, 0x0104, 0xFFFF, 0x01CC, 0x0104, 0xFFFF
        .word 0x01EA, 0x0122, 0xFFFF, 0x01C2, 0x012C, 0xFFFF
        .word 0x0064, 0x0064, 0xFFE0, 0x0077, 0x0077, 0xFFE0
        .word 0x0068, 0x0064, 0xFFE0, 0x007B, 0x0077, 0xFFE0
        .word 0x0072, 0x0069, 0x07FF, 0x0076, 0x006D, 0x07FF
        .word 0x006E, 0x0069, 0xFFE0, 0x0073, 0x006E, 0xFFE0
        .word 0x00A0, 0x0064, 0xFFE0, 0x00B3, 0x0077, 0xFFE0
        .word 0x009B, 0x0064, 0xFFE0, 0x00AE, 0x0077, 0xFFE0
        .word 0x00A5, 0x0069, 0x07FF, 0x00A9, 0x006D, 0x07FF
        .word 0x00AA, 0x0069, 0xFFE0, 0x00AF, 0x006E, 0xFFE0
        .word 0x00DC, 0x0064, 0xFFE0, 0x00EF, 0x0077, 0xFFE0
        .word 0x00DC, 0x0068, 0xFFE0, 0x00EF, 0x007B, 0xFFE0
        .word 0x00E6, 0x006D, 0x07FF, 0x00EA, 0x0071, 0x07FF
        .word 0x00E6, 0x0069, 0xFFE0, 0x00EB, 0x006E, 0xFFE0
        .word 0x0118, 0x0064, 0xFFE0, 0x012B, 0x0077, 0xFFE0
        .word 0x0118, 0x005F, 0xFFE0, 0x012B, 0x0072, 0xFFE0
        .word 0x0122, 0x0064, 0x07FF, 0x0126, 0x0068, 0x07FF
        .word 0x0122, 0x0069, 0xFFE0, 0x0127, 0x006E, 0xFFE0
        .word 0x012C, 0x00FA, 0x2104, 0x0130, 0x00FE, 0xF800
        .word 0x014B, 0x0119, 0x2104, 0x0190, 0x00FA, 0xF81F
        .word 0x0194, 0x00FE, 0xF800, 0x0000, 0x0000, 0x0000
        .word 0x000F, 0x000F, 0x07E0, 0x0010, 0x0010, 0x07E0
        .word 0x01F4, 0x012C, 0x2104, 0x01FB, 0x012C, 0x2104
        .word 0x01FC, 0x012C, 0xF81F, 0x0276, 0x015E, 0x001F
        .word 0x027F, 0x0167, 0x07FF, 0x027A, 0x0162, 0x001F
        .word 0x0258, 0x000A, 0xFFFF, 0x0261, 0x0013, 0xFFFF
        .word 0x0262, 0x0013, 0x2104
CHKE:
hbuf:   .word 0, 0, 0, 0, 0

; ---- textes (ASCII : ils passent aussi par l'UART) ----
m_titre:  .string "gfx_2d : moteur 2D de la carte graphique (rapport 16, etape 5)"
m_abs:    .string "Carte graphique ABSENTE (LINK_STAT[2] = 0) : rien a montrer. Verifier : carte graphique programmee,\rmasse commune, CLK, RST_N, fil RDY_N. Sans carte graphique, le reste d'IM-1 marche comme avant.\rfin du test\r"
m_bad1:   .string "Carte graphique EN PANNE : GFX_ID = "
m_bad2:   .string " au lieu de 6F01 (lancer gfx_link_test)\rRESULTAT : ECHEC (liaison)\rfin du test\r"
m_id:     .string "carte graphique : GFX_ID = 6F01\r"
m_nofin:  .string "L'auto-test de la SDRAM ne finit pas (GFX_STAT[8] reste a 0 apres 300 ms) : lancer gfx_sdram\r"
m_f720:   .string "carte graphique en 1280x720 : image 640x360 montree en x2\r"
m_f480:   .string "carte graphique en 640x480 : image 640x360 montree au centre en x1\r"
m_sdko:   .string "SDRAM de la carte pas prete (GFX_STAT[4] = 0 ou [9] = 1) : lancer gfx_sdram\r"
m_s1:     .string "initialisation : tampon 1 efface par CLEAR, affichage de la carte en image F16"
m_s2:     .string "controle des commandes : scene de test dans le tampon 0, relue par la fenetre 0xE000"
m_s3:     .string "SWAP : p[0] = 0 n'attend pas le blanking, p[0] = 1 l'attend"
m_s3b:    .string "scene de test montree (tampon 0) : rectangles, lignes, copies qui se recouvrent, sprites"
m_s4:     .string "demo animee en double tampon : etoile, bandes qui se recouvrent, sprites transparents"
m_s5:     .string "debit du moteur : CLEAR, BLIT, LINE dans une surface cachee"
m_ck1:    .string "controle : GFX_STAT, GFX_PIX, GFX_CERR, puis 93 pixels relus\r"
m_ck2:    .string "pixels faux : "
m_ck3:    .string " sur 93\r"
m_sw_ok:  .string "SWAP : controles faits\r"
m_e_st:   .string "apres la scene de test GFX_STAT[1] devrait valoir 0 et [2] 1 (moteur au repos, FIFO vide)\r"
m_e_st10: .string "GFX_STAT[10] = 1 : un mot de commande a ete perdu (FIFO pleine)\r"
m_e_px:   .string "GFX_PIX n'a pas la valeur attendue (995 = 0x03E3) : lu "
m_e_cerr: .string "GFX_CERR n'a pas la valeur attendue (2) : lu "
m_e_lost: .string "GFX_LOST : des mots de commande ont ete perdus : "
m_e_pix:  .string "ERREUR pixel ("
m_virg:   .string ","
m_att:    .string ") attendu "
m_lu:     .string "lu "
m_e_sw0:  .string "SWAP p[0] = 0 : GFX_VFRAME a avance (le moteur a attendu le blanking)\r"
m_e_sw1a: .string "SWAP p[0] = 1 : GFX_STAT[1] et [3] devraient valoir 1 pendant l'attente du blanking\r"
m_e_sw1b: .string "SWAP p[0] = 1 : GFX_VFRAME devait avancer d'une image exactement\r"
m_e_sw1c: .string "SWAP : DISP_BASE_H n'a pas la base du SWAP\r"
m_e_sw1d: .string "SWAP : GFX_STAT[3] reste a 1 apres l'echange\r"
m_e_idle: .string "le moteur ne finit pas (GFX_STAT[1] reste a 1)\r"
m_e_vf:   .string "GFX_VFRAME n'avance pas (pas de blanking vertical)\r"
m_e_fr:   .string "la demo n'a pas tenu une image de la carte par image dessinee (voir GFX_VFRAME ci-dessus)\r"
m_e_deb:  .string "debit du moteur trop faible (attendu : CLEAR 30, BLIT 15, LINE 2 Mpixels/s au moins)\r"
m_a1:     .string "demo : "
m_a2:     .string " images dessinees, GFX_VFRAME + "
m_a3:     .string " en "
m_a4:     .string " ms, environ "
m_a5:     .string " milliers de pixels ecrits par image (GFX_PIX)\r"
m_a_ok:   .string "demo : une image de la carte par image dessinee, aucun mot de commande perdu\r"
m_b1:     .string "debit CLEAR 640x360 : "
m_b2:     .string "debit BLIT 320x180 recouvrant : "
m_b3:     .string "debit LINE 640 pixels : "
m_bm:     .string " Mpixels/s en "
m_bf:     .string " ms\r"
m_v0:     .string "demo : "
m_v1:     .string " images, GFX_VFRAME + "
m_v2:     .string ", "
m_v3:     .string " milliers de pixels par image"
m_v4:     .string "debit Mpixels/s : CLEAR "
m_v5:     .string ", BLIT recouvrant "
m_v6:     .string ", LINE "
m_v7:     .string " (GFX_PIX)"
m_err:    .string "ERREUR : "
m_w0:     .string "bits d'echec (1 carte, 2 SDRAM, 4 pixels, 8 compteurs, 16 SWAP, 32 images, 64 debit, 128 FIFO) : "
m_ok:     .string "RESULTAT : OK"
m_ko:     .string "RESULTAT : ECHEC (voir l'UART)"
m_touche: .string " - une touche : retour au moniteur"
m_cr:     .string "\r"
m_sp:     .string " "

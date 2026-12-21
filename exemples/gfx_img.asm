; =============================================================================
;  gfx_img.asm : ESSAI DES IMAGES F16 DE LA CARTE GRAPHIQUE (rapport 16, etape 4)
;  (aucun texte affiche ne contient « > » suivi d'une espace : im1send.py et l'emulateur y verraient l'invite du moniteur)
;
;  La carte graphique affiche une IMAGE F16 prise dans sa propre SDRAM : un mot de 16 bits par pixel, RGB565 ([15:11] rouge,
;  [10:5] vert, [4:0] bleu), a l'adresse DISP_BASE + y x DISP_W + x (§7.2). Le CPU l'ecrit par la FENETRE 0xE000-0xEFFF
;  (4 096 mots, page GWIN_BANK). Registres : GFX_DISP 0xF0A9 ([1:0] 0 modes herites, 1 image F16, 2 mire ; [2] x2 ; [3] texte
;  herite PAR-DESSUS), DISP_BASE_H 0xF0AA (adresse >> 16), DISP_BASE_L 0xF0AB, DISP_W 0xF0AC, DISP_H 0xF0AD (§6.2).
;  Les registres d'affichage sont recopies au DEBUT DU BLANKING VERTICAL : changer DISP_BASE_H echange les deux images sans
;  jamais melanger deux images (double tampon) ; GFX_STAT[3] = 1 entre l'ecriture et l'echange (§8.4).
;
;  Ce que fait le programme :
;    1. attend la fin de l'auto-test de la SDRAM de la carte (GFX_STAT[8]) ; sans carte : le dit et s'arrete ;
;    2. dessine PAR LA FENETRE deux images F16 de 640 x 360 (230 400 mots chacune) :
;         tampon 0 (A16 0x000000, DISP_BASE_H = 0) : cadre blanc d'un pixel ; degrades de rouge (32 niveaux de 20 pixels),
;           de vert (64 niveaux de 10 pixels), de bleu (32 niveaux), de gris (32 niveaux) ; damier de cases de 8 x 8 ;
;         tampon 1 (A16 0x040000, DISP_BASE_H = 4) : cadre blanc ; 8 barres de 80 pixels (blanc, jaune, cyan, vert, magenta,
;           rouge, bleu, noir) sur 270 lignes, puis des bandes grises en diagonale ;
;       puis les RELIT en entier (par la fenetre) et compte les mots faux ;
;    3. les montre, chaque etape dure TSTAT images (1 s) ou TALT images (2 s) ; le texte est celui de la carte CPU (VRAM) :
;         x2 : tampon 0, tampon 1, puis ECHANGE A CHAQUE IMAGE (DISP_BASE_H change, puis attente de GFX_STAT[3] = 0 ; GFX_VFRAME
;              doit avancer d'autant : un seul echange par image, jamais deux, jamais zero) ;
;         x1 : meme chose (640 x 360 au centre, noir autour) ;
;         x1 + texte par-dessus (GFX_DISP[3]) : les lettres sont dessinees sur l'image, le fond du texte est transparent ;
;       en 480p (carte 640 x 480) les etapes x2 sont sautees (1 280 x 720 ne tient pas) ;
;    4. si on a tape « run gfx_img.imx NOM.F16 » : charge l'image NOM.F16 (fabriquee sur le Mac par outils/mkgfximg.py)
;       depuis la carte SD, en flux comme PLAY.IMX et GIF.IMX, dans la SDRAM de la carte graphique (A16 0x100000),
;       la verifie par une somme de controle et la montre SEULE, sans texte (x2 si elle est assez petite) jusqu'a la touche ;
;    5. « RESULTAT : OK » ou « RESULTAT : ECHEC (...) » a l'ecran (ligne 29) et sur l'UART ; une touche : GFX_DISP = 0
;       (la carte redevient un ecran de texte), ecran efface, retour au moniteur.
;
;  Ce que Teo voit sur l'ecran de la carte graphique (720p) : la mire de degrades en plein ecran (x2) puis les barres de
;  couleur, un va-et-vient rapide des deux images (le melange est celui de l'oeil : 30 images par seconde chacune), les memes
;  en petit au centre, puis les etiquettes de texte (R, V, B, gris, damier, (0,0) et (639,359)) PAR-DESSUS l'image, sans fond.
;  Duree : environ 1,5 s de dessin et de relecture (ecriture 0,19 s et relecture 0,44 s par image, mesures a l'ecran de l'UART),
;  13 s d'affichage, plus le chargement d'un fichier (≈ 1 s pour 640 x 360), puis l'attente d'une touche.
;
;  Carte graphique absente (LINK_STAT[2] = 0) : message, fin (rien ne se bloque).
;  Lancer : python3 outils/im1send.py exemples/gfx_img.asm --follow     (ou « run gfx_img.imx »  ou  « run gfx_img.imx PHOTO.F16 »)
;  Fabriquer GFX_IMG.IMX :  python3 outils/mkimx.py exemples/gfx_img.asm exemples/GFX_IMG.IMX
;
;  Registres : R4 = VB (variables), R5 = 0xF050 (carte SD) : seulement pendant le chargement du fichier ; ailleurs R5 est libre.
;  Memoire : programme des 0x1100 ; tables d'une ligne 0x4000-0x5567 ; variables 0x6000-0x602F ; secteur de FAT 0x6100,
;  en-tete 0x6200, table des morceaux 0x6300, nom du fichier 0x6400 (comme GIF.IMX).
; =============================================================================
.org 0x1100

.equ GFX,     0xF0A0          ; +1 GFX_STAT, +4 GFX_VFRAME, +8 GWIN_BANK, +9 GFX_DISP, +10 DISP_BASE_H, +11 DISP_BASE_L, +12 DISP_W, +13 DISP_H
.equ GFXBANK, 0xF0A8          ; GWIN_BANK
.equ WIN,     0xE000          ; fenetre sur la SDRAM de la carte graphique
.equ WINEND,  0xF000
.equ STATL,   0xF0F0          ; LINK_STAT : [2] carte graphique prete
.equ TIMER,   0xF020          ; TIMER_MS : millisecondes
.equ UART,    0xF040
.equ CURCTL,  0xF011          ; CURSOR_CTRL
.equ CURPOS,  0xF010
.equ IO,      0xF000          ; +0x00 KBD_STATUS, +0x01 KBD_DATA, +0x12 VID_MODE
.equ KBD,     0xF000
.equ VRAM,    0x8000
.equ VARS,    0x0F00          ; variables du moniteur : +0 curseur d'ecran, +2 ligne, +3 colonne
.equ BUF,     0x0F10          ; ligne tapee au moniteur : « run gfx_img.imx nom »
.equ SDB,     0xF050
.equ VB,      0x6010          ; R4 : les variables vont de VB-16 (0x6000) a VB+31
.equ FATBUF,  0x6100
.equ HDR,     0x6200
.equ EXT,     0x6300
.equ EXTEND,  0x63F8
.equ NAME,    0x6400
.equ FS_SH,   0x7EA1          ; variables du systeme de fichiers du moniteur, valables apres l'appel « taille »
.equ FS_FAT,  0x7EA3
.equ FS_DAT,  0x7EA7
.equ FS_CL,   0x7EC8
; durees (en images de 1/60 s de la carte graphique)
.equ TSTAT,   60              ; une image montree fixe : 1 s
.equ TALT,    120             ; echange a chaque image : 2 s
.equ TTXT,    90              ; avec le texte par-dessus : 1,5 s chacune
.equ TLIMV,   300             ; ms : delai maximum de l'auto-test
; tables d'une ligne de 640 mots (RAM utilisateur)
.equ TR,      0x4000          ; (x / 20) << 11
.equ TG,      0x4280          ; (x / 10) << 5
.equ TB,      0x4500          ; x / 20
.equ TW,      0x4780          ; gris de niveau x / 20
.equ CHA,     0x4A00          ; damier : 8 blancs, 8 noirs, ...
.equ CHB,     0x4C80          ; damier : 8 noirs, 8 blancs, ...
.equ BARS,    0x4F00          ; 8 barres de 80 pixels
.equ GD,      0x5180          ; 1 000 mots : gris de niveau (i / 8) mod 32
; variables : decalages par rapport a R4 (de -32 a 31) ; certains sont ceux de sdstream.asm
.equ WLEFT,  0                ; (flux) mots restant a lire dans le secteur en cours
.equ ACTIVE, 1                ; (flux) 1 = une lecture CMD18 est en cours
.equ EN,     2                ; (flux) (2) secteurs du morceau en cours pas encore commences
.equ EXTP,   4                ; (flux) adresse du prochain morceau dans la table
.equ ERR,    5                ; (flux) code d'erreur de la carte SD (0 = aucune)
.equ FC,     15               ; (flux) (2)
.equ CL,     17               ; (flux) (2)
.equ SC,     19               ; (flux) (2)
.equ NCL,    21               ; (flux)
.equ T0,     22               ; (flux) (2)
.equ GUARD,  27               ; (flux)
.equ V_ERR,  -16              ; bits d'echec : 1 carte, 2 tampon 0, 4 tampon 1, 8 echanges, 16 registres, 32 attente, 64 image chargee
.equ V_IMG,  -15              ; tampon en cours de dessin (0 ou 1)
.equ V_Y,    -14              ; ligne en cours
.equ V_MODE, -13              ; 0 = on ecrit, 1 = on relit et on compte les mots faux
.equ V_WP,   -12              ; pointeur dans la fenetre (0xE000 ... 0xEFFF)
.equ V_WB,   -11              ; page de la fenetre (GWIN_BANK)
.equ V_BAD,  -10              ; mots faux a la relecture
.equ V_EB,   -9               ; dernier mot faux : page
.equ V_EO,   -8               ; adresse dans la fenetre
.equ V_EX,   -7               ; attendu
.equ V_EL,   -6               ; lu
.equ V_STAT, -5               ; GFX_STAT au depart
.equ V_P720, -4               ; 1 = carte en 720p
.equ V_N0,   -3               ; GFX_VFRAME au debut d'une alternance
.equ V_LIM,  -2               ; limite d'attente (TIMER_MS)
.equ V_HASN, -1               ; 1 = un nom de fichier a ete donne
.equ V_SUM,  6                ; somme de controle de l'image chargee (ecrite)
.equ V_LW,   7                ; largeur de l'image chargee
.equ V_LH,   8                ; hauteur
.equ V_NSW,  9                ; echanges demandes (alternance) / ms d'ecriture
.equ V_DLT,  10               ; echanges faits / ms de relecture
.equ V_BH,   11               ; DISP_BASE_H actuel
.equ V_NSWT, 12               ; total des echanges
.equ V_DLTT, 13               ; total des images GFX_VFRAME pendant les alternances
.equ V_CSR,  14               ; CURSOR_CTRL du moniteur
.equ V_SZL,  24               ; taille du fichier en octets (bas)
.equ V_SZH,  25               ; (haut)
.equ V_PT,   26               ; etape en cours dans la table des etapes
.equ V_TT,   28               ; temporaire
.equ V_SUM2, 29               ; somme de controle relue
.equ V_TLO,  30               ; largeur x hauteur de l'image chargee (bas)
.equ V_THI,  31               ; (haut)
; codes d'erreur du flux (sdstream.asm) et du chargement
.equ E_C17,  0x2001
.equ E_TOK,  0x2002
.equ E_C18,  0x2003
.equ E_FRAG, 0x2004
.equ E_FAT,  0x2005
.equ E_HDR,  0x2006           ; ce n'est pas un .F16
.equ E_SIZE, 0x2008           ; fichier plus court que ce que dit l'en-tete
.equ E_SUM,  0x2009           ; la relecture de la SDRAM ne donne pas la meme somme
.equ E_DIM,  0x200A           ; taille d'image non affichable

start:  PUSH R7
        LI   R4, VB
        LI   R5, SDB
        ADDI R1, R4, -16          ; variables a 0 : de VB-16 a VB+31
        LLI  R2, 47
st_z:   SW   R0, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, -1
        BGE  st_z
        ; ---- nom du fichier : « run gfx_img.imx NOM » (sinon : pas d'image a charger) ----
        LI   R3, BUF
        ADDI R2, R0, 2
        LW   R1, 0(R3)
        BEQI R1, 0x72, R7, nm_sk  ; « r » ou « R » : 2 mots avant le nom
        BNEI R1, 0x52, R7, nm_end
nm_sk:  LW   R1, 0(R3)
        BNEI R1, 32, R7, nm_c
        ADDI R3, R3, 1
        J    nm_sk
nm_c:   TST  R1
        BEQ  nm_end
        TST  R2
        BEQ  nm_cp
nm_tk:  LW   R1, 0(R3)
        TST  R1
        BEQ  nm_end
        BEQI R1, 32, R7, nm_en
        ADDI R3, R3, 1
        J    nm_tk
nm_en:  ADDI R2, R2, -1
        J    nm_sk
nm_cp:  LI   R2, NAME
nm_lp:  LW   R1, 0(R3)
        BEQI R1, 32, R7, nm_fin
        TST  R1
        BEQ  nm_fin
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        J    nm_lp
nm_fin: SW   R0, 0(R2)
        ADDI R1, R0, 1
        SW   R1, V_HASN(R4)
nm_end: CALL drain                ; touches en attente (fin de la commande qui a lance le programme)
        LI   R1, m_titre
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
c_pres: LI   R2, GFX
        LW   R1, 0(R2)            ; GFX_ID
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
        LLI  R2, 1
        CALL x_err
        B    r_res
c_fin:  LI   R2, GFX
        LW   R1, 1(R2)
        SW   R1, V_STAT(R4)
        LLI  R3, 0x20
        AND  R1, R1, R3
        BEQ  c_480
        ADDI R1, R0, 1
        SW   R1, V_P720(R4)
        LI   R1, m_f720
        B    c_pf
c_480:  LI   R1, m_f480
c_pf:   CALL uputs
        LW   R1, V_STAT(R4)
        LI   R3, 0x0210           ; [4] SDRAM prete, [9] erreur d'auto-test
        AND  R2, R1, R3
        LLI  R3, 0x10
        CMP  R2, R3
        BEQ  c_sd
        LI   R1, m_sdko
        LLI  R2, 1
        CALL x_err
        B    r_res
c_sd:   CALL x_regs               ; registres DISP_* : valeurs de depart, ecriture et relecture

; ---- 2. les deux images, ecrites puis relues ----
        CALL x_tabs
        LI   R1, m_lab
        CALL uputs
        CALL x_labels
        MOV  R1, R0
        CALL x_buf                ; tampon 0
        ADDI R1, R0, 1
        CALL x_buf                ; tampon 1

; ---- 3. les etapes d'affichage ----
        LI   R1, ph_tab
        SW   R1, V_PT(R4)
ph_lp:  LW   R1, V_PT(R4)
        LW   R2, 0(R1)            ; message (0 = fin de la table)
        TST  R2
        BEQ  ph_end
        LW   R3, 1(R1)            ; GFX_DISP
        LLI  R1, 4
        AND  R3, R3, R1
        BEQ  ph_go                ; pas de x2 : toujours montre
        LW   R1, V_P720(R4)
        TST  R1
        BNE  ph_go
        LW   R1, V_PT(R4)         ; 480p : l'etape x2 est sautee
        ADDI R1, R1, 5
        SW   R1, V_PT(R4)
        B    ph_lp
ph_go:  MOV  R1, R2
        CALL x_msg
        LW   R3, V_PT(R4)
        LW   R1, 1(R3)
        CALL x_sd                 ; GFX_DISP
        LW   R3, V_PT(R4)
        LW   R1, 2(R3)
        CALL x_sb                 ; DISP_BASE_H, attente de l'echange
        LW   R3, V_PT(R4)
        LW   R1, 4(R3)
        TST  R1
        LW   R1, 3(R3)
        BNE  ph_alt
        CALL wvf                  ; image fixe : R1 images
        B    ph_nx
ph_alt: CALL x_alt                ; echange a chaque image pendant R1 images
ph_nx:  LW   R1, V_PT(R4)
        ADDI R1, R1, 5
        SW   R1, V_PT(R4)
        B    ph_lp
ph_end: CALL x_swsum              ; bilan des echanges

; ---- 4. une image de la carte SD ----
        CALL x_load

; ---- 5. resultat ----
r_res:  LW   R1, V_ERR(R4)
        TST  R1
        BNE  r_ko
        LI   R1, m_ok
        LI   R3, 0x0A00           ; vert clair
        B    r_aff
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

; ---- 6. une touche : la carte redevient un ecran de texte, retour au moniteur ----
        CALL getc
x_exit: LI   R2, GFX
        SW   R0, 9(R2)            ; GFX_DISP = 0 : modes herites (texte)
        SW   R0, 10(R2)           ; DISP_BASE_H = 0
        SW   R0, 11(R2)
        LI   R1, 640
        SW   R1, 12(R2)           ; DISP_W, DISP_H : valeurs du reset
        LW   R1, V_P720(R4)
        TST  R1
        BEQ  ex_480
        LI   R1, 360
        B    ex_h
ex_480: LI   R1, 480
ex_h:   SW   R1, 13(R2)
        CALL textscr              ; mode texte, ecran efface, curseur du moniteur en haut a gauche
        LW   R1, V_CSR(R4)
        LI   R2, CURCTL
        SW   R1, 0(R2)
        POP  R7
        RET

; =============================================================================
;  registres DISP_* : valeur de depart (UART), puis ecriture et relecture
; =============================================================================
x_regs: PUSH R7
        LI   R1, m_r0
        CALL uputs
        LI   R2, GFX
        LW   R1, 9(R2)
        CALL x_hx
        LI   R2, GFX
        LW   R1, 12(R2)
        CALL x_hx
        LI   R2, GFX
        LW   R1, 13(R2)
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
        ; ecritures puis relectures : GFX_DISP 4 bits, DISP_BASE_H 6 bits, DISP_BASE_L (bit 0 force a 0), DISP_W, DISP_H
        LI   R2, GFX
        LLI  R1, 0x0F
        SW   R1, 9(R2)
        LLI  R1, 0xFF
        SW   R1, 10(R2)
        LLI  R1, 0xFF
        SW   R1, 11(R2)
        LI   R1, 640
        SW   R1, 12(R2)
        LI   R1, 360
        SW   R1, 13(R2)
        LW   R1, 9(R2)
        LLI  R3, 0x0F
        CMP  R1, R3
        BNE  rg_bad
        LW   R1, 10(R2)
        LLI  R3, 0x3F
        CMP  R1, R3
        BNE  rg_bad
        LW   R1, 11(R2)
        LLI  R3, 0xFE
        CMP  R1, R3
        BNE  rg_bad
        LW   R1, 12(R2)
        LI   R3, 640
        CMP  R1, R3
        BNE  rg_bad
        LW   R1, 13(R2)
        LI   R3, 360
        CMP  R1, R3
        BNE  rg_bad
        B    rg_ok
rg_bad: LI   R1, m_rbad
        LLI  R2, 16
        CALL x_err
rg_ok:  LI   R2, GFX              ; retour aux valeurs de depart : modes herites, base 0
        SW   R0, 9(R2)
        SW   R0, 10(R2)
        SW   R0, 11(R2)
        LI   R1, 640
        SW   R1, 12(R2)
        LI   R1, 360
        SW   R1, 13(R2)
        LLI  R1, 3
        CALL wvf                  ; la recopie se fait au blanking vertical
        POP  R7
        RET

; =============================================================================
;  tables d'une ligne
; =============================================================================
x_tabs: PUSH R7
        LI   R1, TR
        LLI  R2, 20
        LLI  R3, 11
        CALL mkramp
        LI   R1, TG
        LLI  R2, 10
        LLI  R3, 5
        CALL mkramp
        LI   R1, TB
        LLI  R2, 20
        MOV  R3, R0
        CALL mkramp
        LI   R1, 640
        SW   R1, V_TT(R4)
        LI   R1, TW
        LLI  R2, 20
        CALL mkgray
        LI   R1, 1000
        SW   R1, V_TT(R4)
        LI   R1, GD
        LLI  R2, 8
        CALL mkgray
        ; damier : bit = (x >> 3) & 1 ; CHA = bit ? 0 : 0xFFFF ; CHB = bit ? 0xFFFF : 0
        LI   R1, CHA
        LI   R2, CHB
        MOV  R5, R0
tb_ck:  LLI  R3, 3
        SRL  R7, R5, R3
        LLI  R3, 1
        AND  R7, R7, R3
        ADDI R3, R7, -1
        SW   R3, 0(R1)
        NEG  R7, R7
        SW   R7, 0(R2)
        INC  R1
        INC  R2
        INC  R5
        LI   R7, 640
        CMP  R5, R7
        BNE  tb_ck
        ; barres : x / 80 -> couleur
        LI   R1, BARS
        MOV  R5, R0
tb_br:  LLI  R3, 80
        DIVU R7, R5, R3
        LI   R3, bcol
        ADD  R7, R7, R3
        LW   R7, 0(R7)
        SW   R7, 0(R1)
        INC  R1
        INC  R5
        LI   R7, 640
        CMP  R5, R7
        BNE  tb_br
        POP  R7
        RET

; mkramp : R1 = table, R2 = diviseur, R3 = decalage : mot[x] = (x / R2) << R3, x = 0 ... 639
mkramp: PUSH R7
        MOV  R5, R0
mr_lp:  DIVU R7, R5, R2
        SLL  R7, R7, R3
        SW   R7, 0(R1)
        INC  R1
        INC  R5
        LI   R7, 640
        CMP  R5, R7
        BNE  mr_lp
        POP  R7
        RET

; mkgray : R1 = table, R2 = diviseur, V_TT = nombre de mots : mot[i] = gris de niveau ((i / R2) mod 32)
mkgray: PUSH R7
        MOV  R5, R0
mg_lp:  DIVU R7, R5, R2
        LLI  R3, 31
        AND  R7, R7, R3
        LI   R3, gray32
        ADD  R7, R7, R3
        LW   R7, 0(R7)
        SW   R7, 0(R1)
        INC  R1
        INC  R5
        LW   R3, V_TT(R4)
        CMP  R5, R3
        BNE  mg_lp
        POP  R7
        RET

; =============================================================================
;  la fenetre sur la SDRAM : ecriture ou relecture (V_MODE) de suites de mots
; =============================================================================
; wseek : R1 = page ; la fenetre commence au mot 0 de cette page
wseek:  SW   R1, V_WB(R4)
        LI   R2, GFXBANK
        SW   R1, 0(R2)
        LI   R1, WIN
        SW   R1, V_WP(R4)
        RET

; wadv : R3 = pointeur apres une suite ; passe a la page suivante en fin de fenetre ; garde R1, R2 ; detruit R5
wadv:   LI   R5, WINEND
        CMP  R3, R5
        BNE  wa_sv
        LW   R5, V_WB(R4)
        INC  R5
        SW   R5, V_WB(R4)
        LI   R3, GFXBANK
        SW   R5, 0(R3)
        LI   R3, WIN
wa_sv:  SW   R3, V_WP(R4)
        RET

; wfill : R1 = valeur, R2 = nombre de mots (ecriture, ou relecture si V_MODE = 1). Detruit R2, R3, R5.
wfill:  PUSH R7
wf_top: TST  R2
        BEQ  wf_end
        LW   R3, V_WP(R4)
        LI   R7, WINEND
        SUB  R7, R7, R3           ; place restante dans la page
        CMP  R2, R7
        BGEU wf_ch
        MOV  R7, R2
wf_ch:  SUB  R2, R2, R7
        PUSH R2
        LW   R2, V_MODE(R4)
        TST  R2
        BNE  wf_vf
wf_in:  SW   R1, 0(R3)
        INC  R3
        DEC  R7
        BNE  wf_in
        B    wf_nx
wf_vf:  LW   R5, 0(R3)
        CMP  R5, R1
        BEQ  wf_ok
        SW   R1, V_EX(R4)         ; mot faux : on garde le dernier
        SW   R5, V_EL(R4)
        SW   R3, V_EO(R4)
        LW   R2, V_WB(R4)
        SW   R2, V_EB(R4)
        LW   R2, V_BAD(R4)
        INC  R2
        SW   R2, V_BAD(R4)
wf_ok:  INC  R3
        DEC  R7
        BNE  wf_vf
wf_nx:  POP  R2
        CALL wadv
        B    wf_top
wf_end: POP  R7
        RET

; wcopy : R1 = adresse source (RAM), R2 = nombre de mots (ecriture dans la fenetre, ou relecture si V_MODE = 1). Detruit R1 a R3, R5.
wcopy:  PUSH R7
wc_top: TST  R2
        BEQ  wc_end
        LW   R3, V_WP(R4)
        LI   R7, WINEND
        SUB  R7, R7, R3
        CMP  R2, R7
        BGEU wc_ch
        MOV  R7, R2
wc_ch:  SUB  R2, R2, R7
        PUSH R2
        LW   R2, V_MODE(R4)
        TST  R2
        BNE  wc_vf
wc_in:  LW   R5, 0(R1)
        SW   R5, 0(R3)
        INC  R1
        INC  R3
        DEC  R7
        BNE  wc_in
        B    wc_nx
wc_vf:  LW   R5, 0(R3)
        LW   R2, 0(R1)
        CMP  R5, R2
        BEQ  wc_ok
        SW   R2, V_EX(R4)
        SW   R5, V_EL(R4)
        SW   R3, V_EO(R4)
        LW   R2, V_WB(R4)
        SW   R2, V_EB(R4)
        LW   R2, V_BAD(R4)
        INC  R2
        SW   R2, V_BAD(R4)
wc_ok:  INC  R1
        INC  R3
        DEC  R7
        BNE  wc_vf
wc_nx:  POP  R2
        CALL wadv
        B    wc_top
wc_end: POP  R7
        RET

; =============================================================================
;  les deux images (V_IMG = 0 ou 1) : 360 lignes de 640 mots, x = 0 et x = 639 en blanc (cadre)
; =============================================================================
; x_draw : ecrit (V_MODE = 0) ou relit (V_MODE = 1) l'image V_IMG
x_draw: PUSH R7
        LW   R1, V_IMG(R4)
        LLI  R2, 64
        MUL  R1, R1, R2           ; page 0 (A16 0x000000) ou 64 (A16 0x040000)
        CALL wseek
        SW   R0, V_Y(R4)
dw_row: LW   R1, V_Y(R4)
        TST  R1
        BEQ  dw_wh                ; ligne 0 : blanche
        BEQI R1, 359, R2, dw_wh   ; ligne 359 : blanche
        LW   R2, V_IMG(R4)
        TST  R2
        BNE  dw_selb
        BLTUI R1, 45, R2, dw_r    ; tampon 0 : lignes 1-44 rouge, 45-88 vert, 89-132 bleu, 133-176 gris, puis le damier
        BLTUI R1, 89, R2, dw_g
        BLTUI R1, 133, R2, dw_b
        BLTUI R1, 177, R2, dw_w
        LI   R2, 177
        SUB  R1, R1, R2
        LLI  R2, 3
        SRL  R1, R1, R2
        LLI  R2, 1
        AND  R1, R1, R2           ; ((y - 177) >> 3) & 1
        BNE  dw_chb
        LI   R1, CHA
        B    dw_em
dw_chb: LI   R1, CHB
        B    dw_em
dw_r:   LI   R1, TR
        B    dw_em
dw_g:   LI   R1, TG
        B    dw_em
dw_b:   LI   R1, TB
        B    dw_em
dw_w:   LI   R1, TW
        B    dw_em
dw_selb: BLTUI R1, 271, R2, dw_bars ; tampon 1 : lignes 1-270 les barres, puis le gris en diagonale (mot = GD[x + y])
        LI   R2, GD
        ADD  R1, R1, R2
        B    dw_em
dw_bars: LI  R1, BARS
dw_em:  PUSH R1
        LI   R1, 0xFFFF
        LLI  R2, 1
        CALL wfill                ; x = 0 : cadre
        POP  R1
        INC  R1
        LI   R2, 638
        CALL wcopy                ; x = 1 ... 638
        LI   R1, 0xFFFF
        LLI  R2, 1
        CALL wfill                ; x = 639 : cadre
        B    dw_nx
dw_wh:  LI   R1, 0xFFFF
        LI   R2, 640
        CALL wfill
dw_nx:  LW   R1, V_Y(R4)
        INC  R1
        SW   R1, V_Y(R4)
        LI   R2, 360
        CMP  R1, R2
        BNE  dw_row
        POP  R7
        RET

; x_buf : R1 = 0 ou 1 : dessine puis relit le tampon, mesure les durees, compte les mots faux
x_buf:  PUSH R7
        SW   R1, V_IMG(R4)
        LI   R2, TIMER
        LW   R3, 0(R2)
        SW   R3, V_TT(R4)
        SW   R0, V_MODE(R4)
        CALL x_draw
        LI   R2, TIMER
        LW   R3, 0(R2)
        LW   R1, V_TT(R4)
        SUB  R3, R3, R1
        SW   R3, V_NSW(R4)        ; ms d'ecriture
        LW   R3, 0(R2)
        SW   R3, V_TT(R4)
        SW   R0, V_BAD(R4)
        ADDI R1, R0, 1
        SW   R1, V_MODE(R4)
        CALL x_draw
        SW   R0, V_MODE(R4)
        LI   R2, TIMER
        LW   R3, 0(R2)
        LW   R1, V_TT(R4)
        SUB  R3, R3, R1
        SW   R3, V_DLT(R4)        ; ms de relecture
        LI   R1, m_b1
        CALL uputs
        LW   R1, V_IMG(R4)
        CALL udec
        LI   R1, m_b2
        CALL uputs
        LW   R1, V_NSW(R4)
        CALL udec
        LI   R1, m_b3
        CALL uputs
        LW   R1, V_DLT(R4)
        CALL udec
        LI   R1, m_b4
        CALL uputs
        LW   R1, V_BAD(R4)
        CALL udec
        LI   R1, m_b5
        CALL uputs
        LW   R1, V_BAD(R4)
        TST  R1
        BEQ  bf_end
        LI   R1, m_b6             ; dernier ecart : page, adresse dans la fenetre, attendu, lu
        CALL uputs
        LW   R1, V_EB(R4)
        CALL x_hx
        LW   R1, V_EO(R4)
        CALL x_hx
        LW   R1, V_EX(R4)
        CALL x_hx
        LW   R1, V_EL(R4)
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
        LW   R1, V_IMG(R4)
        TST  R1
        LLI  R2, 2
        BEQ  bf_er
        LLI  R2, 4
bf_er:  LI   R1, m_ebuf
        CALL x_err
bf_end: POP  R7
        RET

; =============================================================================
;  le texte (VRAM de la carte CPU, repris par la carte graphique : miroir)
; =============================================================================
x_labels: PUSH R7
        LI   R1, m_t1
        LI   R2, VRAM+80
        LI   R3, 0x0F00
        CALL vput
        LI   R1, m_t2
        LI   R2, VRAM+160
        LI   R3, 0x0700
        CALL vput
        LI   R1, m_l00            ; (0,0) : coin haut gauche de l'image x1 (ligne 7, colonne 20)
        LI   R2, VRAM+580
        LI   R3, 0x0E00
        CALL vput
        LI   R1, m_lr             ; bandes (image x1 : de la ligne 8 a 17)
        LI   R2, VRAM+662
        LI   R3, 0x0F00
        CALL vput
        LI   R1, m_lg
        LI   R2, VRAM+822
        LI   R3, 0x0F00
        CALL vput
        LI   R1, m_lb
        LI   R2, VRAM+982
        LI   R3, 0x0F00
        CALL vput
        LI   R1, m_lw
        LI   R2, VRAM+1062
        LI   R3, 0x0F00
        CALL vput
        LI   R1, m_lc
        LI   R2, VRAM+1382
        LI   R3, 0x0C00
        CALL vput
        LI   R1, m_lend           ; (639,359) : coin bas droit (ligne 22, colonnes 51 a 59)
        LI   R2, VRAM+1811
        LI   R3, 0x0E00
        CALL vput
        LI   R1, m_t3
        LI   R2, VRAM+1920
        LI   R3, 0x0700
        CALL vput
        LI   R1, m_t4
        LI   R2, VRAM+2000
        LI   R3, 0x0700
        CALL vput
        POP  R7
        RET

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

; =============================================================================
;  l'affichage : GFX_DISP, DISP_BASE_H, attente de l'echange, alternance, attente d'images
; =============================================================================
; x_sd : R1 = GFX_DISP ; la carte le prend au prochain blanking vertical : on attend 2 images
x_sd:   PUSH R7
        LI   R2, GFX
        SW   R1, 9(R2)
        LLI  R1, 2
        CALL wvf
        POP  R7
        RET

; x_sb : R1 = DISP_BASE_H ; attend que GFX_STAT[3] (echange en attente) retombe : la base est prise au blanking vertical
x_sb:   PUSH R7
        SW   R1, V_BH(R4)
        LI   R2, GFX
        SW   R1, 10(R2)
        LLI  R1, 80               ; 80 ms ≈ 5 images
        CALL x_tlim
sb_lp:  LI   R2, GFX
        LW   R1, 1(R2)
        LLI  R3, 8
        AND  R1, R1, R3
        BEQ  sb_end
        CALL x_tover
        TST  R1
        BEQ  sb_lp
        LI   R1, m_e3
        LLI  R2, 32
        CALL x_err
sb_end: POP  R7
        RET

; x_alt : R1 = nombre d'echanges : DISP_BASE_H passe de 0 a 4 et inversement a chaque image (ecriture, puis attente de GFX_STAT[3] = 0)
x_alt:  PUSH R7
        SW   R1, V_NSW(R4)
        SW   R0, V_DLT(R4)
        LI   R2, GFX
        LW   R1, 4(R2)
        SW   R1, V_N0(R4)         ; GFX_VFRAME au depart (juste apres un echange)
al_lp:  LW   R1, V_BH(R4)
        LLI  R2, 4
        XOR  R1, R1, R2
        CALL x_sb
        LW   R1, V_DLT(R4)
        INC  R1
        SW   R1, V_DLT(R4)
        LW   R2, V_NSW(R4)
        CMP  R1, R2
        BNE  al_lp
        LI   R2, GFX
        LW   R1, 4(R2)
        LW   R3, V_N0(R4)
        SUB  R1, R1, R3           ; images de la carte pendant les echanges
        SW   R1, V_DLT(R4)
        LW   R2, V_NSWT(R4)       ; totaux
        LW   R3, V_NSW(R4)
        ADD  R2, R2, R3
        SW   R2, V_NSWT(R4)
        LW   R2, V_DLTT(R4)
        ADD  R2, R2, R1
        SW   R2, V_DLTT(R4)
        LI   R1, m_a1
        CALL uputs
        LW   R1, V_NSW(R4)
        CALL udec
        LI   R1, m_a2
        CALL uputs
        LW   R1, V_DLT(R4)
        CALL udec
        LI   R1, m_a3
        CALL uputs
        LW   R1, V_DLT(R4)
        LW   R2, V_NSW(R4)
        SUB  R3, R1, R2
        ADDI R3, R3, 1            ; ecart -1, 0, +1 -> 0, 1, 2
        LLI  R2, 3
        CMP  R3, R2
        BLTU al_ok
        LI   R1, m_a4
        LLI  R2, 8
        CALL x_err
al_ok:  POP  R7
        RET

; x_swsum : bilan des echanges sur l'UART
x_swsum: PUSH R7
        LI   R1, m_s1
        CALL uputs
        LW   R1, V_NSWT(R4)
        CALL udec
        LI   R1, m_s2
        CALL uputs
        LW   R1, V_DLTT(R4)
        CALL udec
        LI   R1, m_s3
        CALL uputs
        POP  R7
        RET

; wvf : attend R1 images de la carte (GFX_VFRAME) ; au plus 17 ms par image + 100 ms. Detruit R1 a R3.
wvf:    PUSH R7
        PUSH R1
        LI   R2, GFX
        LW   R3, 4(R2)
        ADD  R3, R3, R1
        SW   R3, V_TT(R4)         ; GFX_VFRAME a atteindre
        POP  R1
        LLI  R3, 17
        MUL  R1, R1, R3
        LLI  R3, 100
        ADD  R1, R1, R3
        CALL x_tlim
wv_lp:  LI   R2, GFX
        LW   R1, 4(R2)
        LW   R3, V_TT(R4)
        SUB  R1, R1, R3
        TST  R1                   ; V = 0 : le signe de l'ecart seul (juste aussi quand le compteur passe 0x8000)
        BGE  wv_ok
        CALL x_tover
        TST  R1
        BEQ  wv_lp
        LI   R1, m_e4
        LLI  R2, 32
        CALL x_err
wv_ok:  POP  R7
        RET

; x_tlim : limite = TIMER_MS + R1 ; x_tover : R1 = 1 si la limite est atteinte, 0 sinon
x_tlim: LI   R2, TIMER
        LW   R2, 0(R2)
        ADD  R2, R2, R1
        SW   R2, V_LIM(R4)
        RET
x_tover: LI  R2, TIMER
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
waitfin: LI  R5, TIMER
        LW   R3, 0(R5)            ; heure de depart
        LI   R2, GFX
wfin_lp:  LW   R1, 1(R2)
        LI   R4, 0x0100
        AND  R4, R1, R4
        BNE  wfin_ok
        LW   R4, 0(R5)
        SUB  R4, R4, R3
        LI   R1, TLIMV
        CMP  R4, R1
        BLTU wfin_lp
        LI   R4, VB
        MOV  R1, R0
        RET
wfin_ok:  LI   R4, VB
        LLI  R1, 1
        RET

; =============================================================================
;  4. une image .F16 de la carte SD -> SDRAM de la carte graphique (A16 0x100000 = page 256), verifiee, puis montree
; =============================================================================
x_load: PUSH R7
        LI   R4, VB
        LI   R5, SDB
        LW   R1, V_HASN(R4)
        TST  R1
        BNE  ld_go
        LI   R1, m_nofile
        CALL uputs
        B    ld_ret
ld_go:  LI   R1, NAME
        CALL uputs
        LI   R1, m_load
        CALL uputs
        MOV  R1, R0
        CALL api                  ; monter la carte
        TST  R1
        BNE  ld_api
        ADDI R1, R0, 1
        LI   R2, NAME
        CALL api                  ; trouver le fichier
        TST  R1
        BNE  ld_api
        ADDI R1, R0, 2
        CALL api                  ; taille : R2 = bas, R3 = haut
        TST  R1
        BNE  ld_api
        SW   R2, V_SZL(R4)
        SW   R3, V_SZH(R4)
        ADDI R1, R0, 3            ; la carte : CS bas, vitesse rapide ; puis la liste des morceaux du fichier
        SW   R1, 0(R5)
        CALL rdb
        CALL build
        LW   R1, ERR(R4)
        TST  R1
        BNE  ld_err
        LI   R1, EXT
        SW   R1, EXTP(R4)
        LI   R3, HDR              ; en-tete : le 1er secteur
hd_lp:  CALL getw
        SW   R1, 0(R3)
        ADDI R3, R3, 1
        LI   R7, HDR+256
        CMP  R3, R7
        BNE  hd_lp
        LW   R1, ERR(R4)
        TST  R1
        BNE  ld_err
        LI   R3, HDR
        LW   R1, 0(R3)
        LI   R2, 0x494D           ; 'IM'
        CMP  R1, R2
        BNE  ld_hdr
        LW   R1, 1(R3)
        LI   R2, 0x4731           ; 'G1'
        CMP  R1, R2
        BNE  ld_hdr
        LW   R1, 2(R3)
        LLI  R2, 1                ; version 1
        CMP  R1, R2
        BNE  ld_hdr
        LW   R1, 5(R3)
        CMP  R1, R2               ; format 1 = RGB565
        BNE  ld_hdr
        LW   R1, 3(R3)            ; largeur : paire, 2 a 1280
        SW   R1, V_LW(R4)
        LW   R2, 4(R3)            ; hauteur : 1 a 720
        SW   R2, V_LH(R4)
        LLI  R3, 1
        AND  R3, R1, R3
        BNE  ld_dim
        TST  R1
        BEQ  ld_dim
        LI   R3, 1281
        CMP  R1, R3
        BGEU ld_dim
        TST  R2
        BEQ  ld_dim
        LI   R3, 721
        CMP  R2, R3
        BGEU ld_dim
        MUL  R3, R1, R2           ; largeur x hauteur = mots de pixels
        MULHU R1, R1, R2
        SW   R3, V_TLO(R4)
        SW   R1, V_THI(R4)
        ; le fichier est-il assez long ? taille >= 512 + 2 x largeur x hauteur octets
        LLI  R2, 15
        SRL  R2, R3, R2           ; retenue du doublement
        ADD  R1, R1, R1
        ADD  R1, R1, R2           ; haut
        ADD  R3, R3, R3           ; bas
        LI   R2, 512
        ADD  R3, R3, R2
        CMP  R3, R2
        BGEU sz_nc
        ADDI R1, R1, 1
sz_nc:  LW   R2, V_SZH(R4)        ; attendu = R1:R3 ; fichier = V_SZH:V_SZL
        CMP  R2, R1
        BLTU ld_sz
        BNE  sz_ok
        LW   R2, V_SZL(R4)
        CMP  R2, R3
        BLTU ld_sz
sz_ok:  LI   R1, m_ld2            ; « largeur x hauteur »
        CALL uputs
        LW   R1, V_LW(R4)
        CALL udec
        LI   R1, m_x
        CALL uputs
        LW   R1, V_LH(R4)
        CALL udec
        LI   R1, m_cr
        CALL uputs
        ; ---- le flux va dans la SDRAM : pages 256 ... , 4 096 mots par page ----
        SW   R0, V_SUM(R4)
        LW   R2, V_THI(R4)        ; nombre de pages pleines = (THI << 4) | (TLO >> 12)
        LLI  R3, 4
        SLL  R2, R2, R3
        LW   R1, V_TLO(R4)
        LLI  R3, 12
        SRL  R1, R1, R3
        OR   R2, R2, R1
        LI   R1, 256              ; page de depart
        SW   R2, V_TT(R4)         ; pages pleines restantes
ls_pg:  LW   R2, V_TT(R4)
        TST  R2
        BEQ  ls_rem
        ADDI R2, R2, -1
        SW   R2, V_TT(R4)
        PUSH R1
        LI   R2, 4096
        CALL ldseg
        POP  R1
        INC  R1
        B    ls_pg
ls_rem: LW   R2, V_TLO(R4)        ; le reste : TLO mod 4096 mots
        LI   R3, 0x0FFF
        AND  R2, R2, R3
        BEQ  ls_end
        CALL ldseg
ls_end: LW   R1, ERR(R4)
        TST  R1
        BNE  ld_err
        CALL sdoff                ; plus besoin de la carte : CMD12, CS relache
        CALL wsum                 ; relecture de la SDRAM : somme de controle
        LW   R1, V_SUM(R4)
        LW   R2, V_SUM2(R4)
        CMP  R1, R2
        BNE  ld_sum
        LI   R1, m_ldok
        CALL uputs
        ; ---- on la montre : x2 si 2 x largeur <= 1280 et 2 x hauteur <= 720 (carte en 720p), sinon x1 ; SANS le texte (GFX_DISP[3] = 0) :
        ;      l'image seule sur l'ecran de la carte graphique ; les messages et le resultat restent sur l'UART et la carte CPU ----
        LI   R2, GFX
        LW   R1, V_LW(R4)
        SW   R1, 12(R2)
        LW   R1, V_LH(R4)
        SW   R1, 13(R2)
        LLI  R1, 1                ; image F16 seule, x1
        LW   R3, V_P720(R4)
        TST  R3
        BEQ  ld_x1
        LW   R3, V_LW(R4)
        LI   R5, 641
        CMP  R3, R5
        BGEU ld_x1
        LW   R3, V_LH(R4)
        LI   R5, 361
        CMP  R3, R5
        BGEU ld_x1
        LLI  R1, 5                ; x2
ld_x1:  CALL x_sd
        LI   R1, m_ldshow
        CALL x_msg
        LLI  R1, 0x10             ; DISP_BASE_H = 0x10 : A16 0x100000
        CALL x_sb
        LLI  R1, TSTAT
        CALL wvf
        B    ld_ret
ld_dim: LI   R1, E_DIM
        B    ld_ec
ld_sz:  LI   R1, E_SIZE
        B    ld_ec
ld_hdr: LI   R1, E_HDR
        B    ld_ec
ld_sum: LI   R1, E_SUM
        B    ld_ec
ld_err: LW   R1, ERR(R4)
ld_ec:  PUSH R1
        CALL sdoff
        LI   R1, m_lderr
        LLI  R2, 64
        CALL x_err
        POP  R1
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
        B    ld_ret
ld_api: PUSH R1                   ; erreur du systeme de fichiers du moniteur (1002 = introuvable...)
        LI   R1, m_fs
        LLI  R2, 64
        CALL x_err
        POP  R1
        CALL x_hx
        LI   R1, m_cr
        CALL uputs
ld_ret: POP  R7
        RET

; sdoff : arrete la lecture CMD18 si elle tourne, relache la carte. Detruit R1-R3.
sdoff:  PUSH R7
        LW   R1, ACTIVE(R4)
        TST  R1
        BEQ  so_c
        CALL stop12
so_c:   ADDI R1, R0, 2            ; CS relache, vitesse rapide, 8 coups d'horloge
        SW   R1, 0(R5)
        CALL rdb
        POP  R7
        RET

; ldseg : lit R2 mots du flux vers la SDRAM de la carte graphique : page R1, mots 0 ... R2 - 1 de la fenetre ; V_SUM += mots. Detruit R1-R3.
ldseg:  PUSH R7
        LI   R3, GFXBANK
        SW   R1, 0(R3)
        LI   R3, WIN
        ADD  R1, R3, R2
        SW   R1, V_TT+1(R4)       ; (V_TT + 1 = 29 : V_SUM2) adresse de fin
ls_lp:  CALL getw                 ; R1 = mot (R2 detruit, R3 preserve)
        SW   R1, 0(R3)
        LW   R2, V_SUM(R4)
        ADD  R2, R2, R1
        SW   R2, V_SUM(R4)
        ADDI R3, R3, 1
        LW   R1, V_TT+1(R4)
        CMP  R3, R1
        BNE  ls_lp
        POP  R7
        RET

; wsum : relit les V_TLO + 65 536 x V_THI mots de l'image chargee (pages 256 ...) et range leur somme dans V_SUM2
wsum:   PUSH R7
        SW   R0, V_SUM2(R4)
        LW   R2, V_THI(R4)
        LLI  R3, 4
        SLL  R2, R2, R3
        LW   R1, V_TLO(R4)
        LLI  R3, 12
        SRL  R1, R1, R3
        OR   R2, R2, R1
        SW   R2, V_TT(R4)         ; pages pleines
        LI   R1, 256
        SW   R1, V_WB(R4)
ws_pg:  LW   R2, V_TT(R4)
        TST  R2
        BEQ  ws_rem
        ADDI R2, R2, -1
        SW   R2, V_TT(R4)
        LI   R2, 4096
        CALL wsumseg
        LW   R1, V_WB(R4)
        INC  R1
        SW   R1, V_WB(R4)
        B    ws_pg
ws_rem: LW   R2, V_TLO(R4)
        LI   R3, 0x0FFF
        AND  R2, R2, R3
        BEQ  ws_end
        CALL wsumseg
ws_end: POP  R7
        RET

; wsumseg : somme (V_SUM2) de R2 mots de la page V_WB. Detruit R1-R3, R5.
wsumseg: PUSH R7
        LW   R1, V_WB(R4)
        LI   R3, GFXBANK
        SW   R1, 0(R3)
        LI   R3, WIN
        LW   R1, V_SUM2(R4)
        MOV  R7, R2
wg_lp:  LW   R5, 0(R3)
        ADD  R1, R1, R5
        INC  R3
        DEC  R7
        BNE  wg_lp
        SW   R1, V_SUM2(R4)
        POP  R7
        RET

; =============================================================================
;  sous-programmes communs
; =============================================================================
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
        B    up_lp
up_end: POP  R7
        RET
utx:    PUSH R5                   ; octet R2 sur l'UART quand l'emetteur est libre ; detruit R3, R4... (R4 est rechargee)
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
        B    dr_k
dr_u:   LI   R2, UART
dr_u2:  LW   R1, 0(R2)
        AND  R1, R1, R3
        BEQ  dr_end
        LW   R1, 1(R2)
        B    dr_u2
dr_end: RET

; getc : attend une touche (moniteur, table de saut 0x11) ; R4 et R5 sont rechargees
getc:   PUSH R7
        LLI  R5, 0x11
        JALR R7, R5, 0
        LI   R4, VB
        LI   R5, SDB
        POP  R7
        RET

; ============================================================ lecture du flux, appels au moniteur
.include "../outils/sdstream.asm"

; ---- donnees ----
bcol:   .word 0xFFFF, 0xFFE0, 0x07FF, 0x07E0, 0xF81F, 0xF800, 0x001F, 0x0000   ; blanc jaune cyan vert magenta rouge bleu noir
gray32: .word 0x0000, 0x0841, 0x1082, 0x18C3, 0x2104, 0x2945, 0x3186, 0x39C7, 0x4208, 0x4A49, 0x528A, 0x5ACB, 0x630C, 0x6B4D, 0x738E, 0x7BCF
        .word 0x8430, 0x8C71, 0x94B2, 0x9CF3, 0xA534, 0xAD75, 0xB5B6, 0xBDF7, 0xC638, 0xCE79, 0xD6BA, 0xDEFB, 0xE73C, 0xEF7D, 0xF7BE, 0xFFFF
; etapes d'affichage : message, GFX_DISP, DISP_BASE_H, images, alternance (1) ou image fixe (0)
ph_tab: .word m_p1, 5, 0, TSTAT, 0
        .word m_p2, 5, 4, TSTAT, 0
        .word m_p3, 5, 0, TALT, 1
        .word m_p4, 1, 0, TSTAT, 0
        .word m_p5, 1, 4, TSTAT, 0
        .word m_p6, 1, 0, TALT, 1
        .word m_p7, 9, 0, TTXT, 0
        .word m_p8, 9, 4, TTXT, 0
        .word 0
hbuf:   .word 0, 0, 0, 0, 0

; ---- textes (ASCII : ils passent aussi par l'UART) ----
m_titre:  .string "gfx_img : images F16 de la carte graphique (rapport 16, etape 4)"
m_abs:    .string "Carte graphique ABSENTE (LINK_STAT[2] = 0) : rien a montrer. Verifier : carte graphique programmee,\rmasse commune, CLK, RST_N, fil RDY_N. Sans carte graphique, le reste d'IM-1 marche comme avant.\rfin du test\r"
m_bad1:   .string "Carte graphique EN PANNE : GFX_ID = "
m_bad2:   .string " au lieu de 6F01 (lancer gfx_link_test)\rRESULTAT : ECHEC (liaison)\rfin du test\r"
m_id:     .string "carte graphique : GFX_ID = 6F01\r"
m_nofin:  .string "L'auto-test de la SDRAM ne finit pas (GFX_STAT[8] reste a 0 apres 300 ms) : lancer gfx_sdram\r"
m_f720:   .string "carte graphique en 1280x720\r"
m_f480:   .string "carte graphique en 640x480 : les etapes x2 sont sautees (1280x720 ne tient pas)\r"
m_sdko:   .string "SDRAM de la carte pas prete (GFX_STAT[4] = 0 ou [9] = 1) : lancer gfx_sdram\r"
m_r0:     .string "au depart : GFX_DISP, DISP_W, DISP_H = "
m_rbad:   .string "relecture des registres DISP_* : GFX_DISP 4 bits, DISP_BASE_H 6 bits, DISP_BASE_L (bit 0 a 0), DISP_W, DISP_H\r"
m_lab:    .string "dessin des deux images par la fenetre 0xE000 (640 x 360 mots chacune), puis relecture complete\r"
m_b1:     .string "tampon "
m_b2:     .string " : 230400 mots ecrits en "
m_b3:     .string " ms, relus en "
m_b4:     .string " ms, "
m_b5:     .string " mots faux\r"
m_b6:     .string "  dernier ecart (page, adresse dans la fenetre, attendu, lu) : "
m_ebuf:   .string "des mots de l'image ne sont pas ceux qu'on a ecrits\r"
m_p1:     .string "x2 (640x360 en 1280x720) : tampon 0, degrades et damier"
m_p2:     .string "x2 : tampon 1 (DISP_BASE_H = 4), barres de couleur"
m_p3:     .string "x2 : echange des deux tampons a chaque image"
m_p4:     .string "x1 (640x360 au centre, noir autour) : tampon 0"
m_p5:     .string "x1 : tampon 1"
m_p6:     .string "x1 : echange des deux tampons a chaque image"
m_p7:     .string "x1 + texte par-dessus (GFX_DISP[3]) : tampon 0"
m_p8:     .string "x1 + texte par-dessus : tampon 1"
m_e3:     .string "GFX_STAT[3] reste a 1 (l'echange de DISP_BASE_H n'a pas lieu au blanking vertical)\r"
m_e4:     .string "GFX_VFRAME n'avance pas (pas de blanking vertical)\r"
m_a1:     .string "  echanges de DISP_BASE_H : "
m_a2:     .string ", images de la carte (GFX_VFRAME) : "
m_a3:     .string "\r"
m_a4:     .string "il devait y avoir UN echange par image : GFX_VFRAME doit avancer d'autant que le nombre d'echanges, a 1 pres\r"
m_s1:     .string "bilan des echanges : "
m_s2:     .string " echanges en "
m_s3:     .string " images de la carte\r"
m_nofile: .string "pas d'image a charger (pour en voir une : run gfx_img.imx NOM.F16, fichier fabrique par outils/mkgfximg.py)\r"
m_load:   .string " : chargement dans la SDRAM de la carte graphique (A16 0x100000)\r"
m_ld2:    .string "image F16 : "
m_x:      .string " x "
m_ldok:   .string "image chargee et relue : somme de controle identique\r"
m_ldshow: .string "image du fichier (DISP_BASE_H = 0x10), sans texte"
m_lderr:  .string "chargement de l'image impossible, code "
m_fs:     .string "systeme de fichiers du moniteur, code "
m_err:    .string "ERREUR : "
m_w0:     .string "bits d'echec (1 carte, 2 tampon 0, 4 tampon 1, 8 echanges, 16 registres, 32 attente, 64 image chargee) : "
m_ok:     .string "RESULTAT : OK"
m_ko:     .string "RESULTAT : ECHEC (voir l'UART)"
m_touche: .string " - une touche : retour au moniteur"
m_cr:     .string "\r"
m_sp:     .string " "
m_t1:     .string "images F16 dans la SDRAM de la carte : ce texte est dessine PAR-DESSUS (fond transparent)"
m_t2:     .string "x1 : l'image fait 640 x 360 au centre, tout le reste est noir"
m_l00:    .string "(0,0)"
m_lr:     .string "R : 32 niveaux de 20 pixels"
m_lg:     .string "V : 64 niveaux de 10 pixels"
m_lb:     .string "B : 32 niveaux"
m_lw:     .string "gris : 32 niveaux"
m_lc:     .string "damier de cases de 8 x 8"
m_lend:   .string "(639,359)"
m_t3:     .string "le cadre blanc fait 1 pixel : x = 0, x = 639, y = 0, y = 359"
m_t4:     .string "tampon 1 : 8 barres de 80 pixels, puis des bandes grises en diagonale"


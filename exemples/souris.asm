; =============================================================================
;  souris.asm : ESSAI DE LA SOURIS USB ET DU 1280 x 720 SANS DOUBLAGE (Irchystem, rapport 01)
;
;  Un pointeur suit la souris sur une image RGB565 de 1280 x 720 pixels, dessinee par la carte graphique. Bouton gauche : trait
;  blanc ; bouton droit : tout effacer. En bas de l'ecran, a chaque image : SOU_ETAT, SOU_X, SOU_Y, USB_PORTS et les huit mots de
;  l'etat des touches (0xF008-0xF00F), en hexadecimal. Echap (clavier USB) ou un octet recu par l'UART : retour au moniteur.
;  Sans souris, un message demande de la brancher ; elle est reconnue des qu'elle est prete.
;
;  Surfaces dans la SDRAM de la carte graphique (adresse de mot de 16 bits) :
;    ecran       0x000000 : 1280 x 720 (921 600 mots), affiche en x1, dessine directement (pas de double tampon) ;
;    pointeur    0x100000 : 12 x 18, fond = couleur transparente 0xF81F ;
;    sauvegarde  0x110000 : 12 x 18, ce que le pointeur cache.
;  A chaque image, juste apres le debut du blanking vertical (GFX_VFRAME change) : remettre ce que le pointeur cachait, dessiner le
;  trait, sauver l'endroit suivant, poser le pointeur. Ces mots partent en moins de 0,1 ms et le blanking dure 0,67 ms : le balayage
;  ne voit jamais l'image sans pointeur. Le texte est celui de la carte, par-dessus l'image (GFX_DISP[3]).
;
;  Lancer : python3 outils/im1send.py exemples/souris.asm --follow     (ou « run souris.imx »)
;  Registres : R4 = VB (variables), R5 = 0xF0A0 (GFX_STAT 1, GFX_FREE 2, GFX_CMD 3, GFX_VFRAME 4, GFX_DISP 9, DISP_BASE_H/L 10, 11,
;  DISP_W 12, DISP_H 13) ; R1-R3 : calculs ; R6 = pile ; R7 = retour. Les listes de commandes F_xxx sont completees sur place.
; =============================================================================
.org 0x1100

.equ GFXB,   0xF0A0
.equ STATL,  0xF0F0           ; LINK_STAT : [2] carte graphique prete
.equ TIMER,  0xF020
.equ UART,   0xF040
.equ KBD,    0xF000
.equ SOU,    0xF003           ; SOU_ETAT, SOU_X, SOU_Y ; TOUCHES = +5 a +12
.equ PORTS,  0xF080           ; USB_PORTS
.equ CURPOS, 0xF010
.equ CURCTL, 0xF011
.equ VMODE,  0xF012
.equ VRAM,   0x8000
.equ VARS,   0x0F00           ; variables du moniteur : +0 curseur d'ecran, +2 ligne, +3 colonne
.equ VB,     0x6000
.equ FOND,   0x4518           ; le bleu du bureau d'Irchystem
.equ LARG,   1280
.equ HAUT,   720
.equ ECHAP,  0x29
.equ TLIM,   300              ; ms : delai maximum de l'auto-test de la SDRAM
.equ PLACE,  100              ; places libres exigees dans la FIFO avant de dessiner (une image en demande 53 au plus)
; variables (decalages par rapport a R4)
.equ V_X,    0                ; pointeur
.equ V_Y,    1
.equ V_OX,   2                ; pointeur a l'image precedente
.equ V_OY,   3
.equ V_SX,   4                ; SOU_X et SOU_Y a l'image precedente
.equ V_SY,   5
.equ V_ET,   6                ; SOU_ETAT lu a cette image
.equ V_GA,   7                ; bouton gauche enfonce a l'image precedente
.equ V_PRE,  8                ; derniere valeur montree de « souris prete » (0xFFFF : rien encore)
.equ V_VF,   9                ; derniere valeur de GFX_VFRAME
.equ V_CSR,  10               ; CURSOR_CTRL du moniteur
.equ V_T0,   11
.equ V_M,    12               ; masques de la ligne du pointeur en cours
.equ V_J,    13

start:  PUSH R7
        LI   R4, VB
        LI   R5, GFXB
        CALL drain
        LI   R2, STATL
        LW   R1, 0(R2)
        LLI  R3, 4
        AND  R1, R1, R3
        BNE  s_ok
        LI   R1, m_abs
s_msg:  LLI  R2, 0x12             ; puts du moniteur
        JALR R7, R2, 0
        POP  R7
        RET
s_ok:   LI   R2, TIMER            ; fin de l'auto-test de la SDRAM (GFX_STAT[8])
        LW   R1, 0(R2)
        SW   R1, V_T0(R4)
s_att:  LW   R1, 1(R5)
        LI   R3, 0x0100
        AND  R3, R1, R3
        BNE  s_pret
        LI   R2, TIMER
        LW   R1, 0(R2)
        LW   R2, V_T0(R4)
        SUB  R1, R1, R2
        LI   R2, TLIM
        CMP  R1, R2
        BLTU s_att
        LI   R1, m_sd
        J    s_msg
s_pret: LI   R3, 0x0230           ; [4] SDRAM prete, [5] 720p, [9] erreur d'auto-test
        AND  R1, R1, R3
        LLI  R3, 0x30
        CMP  R1, R3
        BEQ  s_720
        LI   R1, m_sd
        J    s_msg

; ---- preparation ----
s_720:  LI   R2, CURCTL           ; curseur de texte cache
        LW   R1, 0(R2)
        SW   R1, V_CSR(R4)
        SW   R0, 0(R2)
        LI   R2, VMODE
        SW   R0, 0(R2)            ; texte
        CALL efface
        LI   R1, m_titre
        LI   R2, VRAM+81
        CALL vput
        LI   R1, m_aide
        LI   R2, VRAM+161
        CALL vput
        LI   R1, m_lig1
        LI   R2, VRAM+2161
        CALL vput
        LI   R1, m_lig2
        LI   R2, VRAM+2241
        CALL vput
        LI   R1, F_INIT           ; ecran et sauvegarde remplis de FOND, pointeur rempli de transparent
        LLI  R2, F_INITE-F_INIT
        CALL envoi
        CALL forme                ; dessine le pointeur dans sa surface
        SW   R0, 11(R5)           ; affichage : base 0, 1280 x 720, image F16 x1 + texte
        SW   R0, 10(R5)
        LI   R1, LARG
        SW   R1, 12(R5)
        LI   R1, HAUT
        SW   R1, 13(R5)
        LLI  R1, 9
        SW   R1, 9(R5)
        LI   R1, 640   
        SW   R1, V_X(R4)
        SW   R1, V_OX(R4)
        LI   R1, 360   
        SW   R1, V_Y(R4)
        SW   R1, V_OY(R4)
        SW   R0, V_GA(R4)
        LI   R1, 0xFFFF
        SW   R1, V_PRE(R4)
        LI   R2, SOU
        LW   R1, 0(R2)            ; oublie les clics d'avant
        LW   R1, 1(R2)
        SW   R1, V_SX(R4)
        LW   R1, 2(R2)
        SW   R1, V_SY(R4)
        LW   R1, 4(R5)
        SW   R1, V_VF(R4)

; ---- une image ----
boucle: LI   R2, TIMER            ; attend que GFX_VFRAME change (50 ms au plus : on peut toujours quitter)
        LW   R3, 0(R2)
b_vf:   LW   R1, 4(R5)
        LW   R2, V_VF(R4)
        CMP  R1, R2
        BNE  b_img
        LI   R2, TIMER
        LW   R1, 0(R2)
        SUB  R1, R1, R3
        LLI  R2, 50
        CMP  R1, R2
        BLTU b_vf
b_img:  LW   R1, 4(R5)
        SW   R1, V_VF(R4)
        CALL lire
        LW   R1, 2(R5)            ; GFX_FREE : la carte a encore du travail ? on dessinera a l'image suivante
        LLI  R2, PLACE
        CMP  R1, R2
        BLTU b_txt
        CALL dessin
b_txt:  CALL montre
        CALL sortie
        TST  R1
        BEQ  boucle

; ---- retour au moniteur ----
        SW   R0, 9(R5)            ; GFX_DISP = 0 : modes herites ; valeurs du reset
        LI   R1, 640
        SW   R1, 12(R5)
        LI   R1, 360
        SW   R1, 13(R5)
        CALL drain
        CALL efface
        LI   R1, VARS
        SW   R0, 0(R1)
        SW   R0, 2(R1)
        SW   R0, 3(R1)
        LI   R1, CURPOS
        SW   R0, 0(R1)
        LW   R1, V_CSR(R4)
        LI   R2, CURCTL
        SW   R1, 0(R2)
        POP  R7
        RET

; =============================================================================
;  lire : souris -> V_ET, V_X, V_Y (bornes a l'ecran)
; =============================================================================
lire:   LI   R2, SOU
        LW   R1, 0(R2)
        SW   R1, V_ET(R4)
        LW   R1, 1(R2)            ; SOU_X : deplacement = valeur - valeur precedente
        LW   R3, V_SX(R4)
        SW   R1, V_SX(R4)
        SUB  R1, R1, R3
        LW   R3, V_X(R4)
        ADD  R1, R1, R3
        CMP  R1, R0
        BGE  l_x0
        MOV  R1, R0
l_x0:   LI   R3, LARG-1
        CMP  R1, R3
        BLT  l_x1
        MOV  R1, R3
l_x1:   SW   R1, V_X(R4)
        LW   R1, 2(R2)            ; SOU_Y
        LW   R3, V_SY(R4)
        SW   R1, V_SY(R4)
        SUB  R1, R1, R3
        LW   R3, V_Y(R4)
        ADD  R1, R1, R3
        CMP  R1, R0
        BGE  l_y0
        MOV  R1, R0
l_y0:   LI   R3, HAUT-1
        CMP  R1, R3
        BLT  l_y1
        MOV  R1, R3
l_y1:   SW   R1, V_Y(R4)
        RET

; =============================================================================
;  dessin : pointeur enleve, effacement ou trait, pointeur repose
; =============================================================================
dessin: PUSH R7
        LW   R1, V_OX(R4)
        LW   R2, V_OY(R4)
        LI   R3, F_OX
        SW   R1, 0(R3)
        SW   R2, 1(R3)
        LI   R1, F_ENL
        LLI  R2, F_ENLE-F_ENL
        CALL envoi
        LW   R1, V_ET(R4)         ; bouton droit : maintenant [1] ou depuis la derniere image [5]
        LLI  R2, 0x22
        AND  R1, R1, R2
        BEQ  d_g
        LI   R1, F_EFF
        LLI  R2, 3
        CALL envoi
d_g:    LW   R1, V_ET(R4)         ; bouton gauche : [0] ou [4]
        LLI  R2, 0x11
        AND  R1, R1, R2
        BEQ  d_ng
        LI   R3, F_TR
        LW   R1, V_X(R4)
        LW   R2, V_Y(R4)
        SW   R1, 3(R3)
        SW   R2, 4(R3)
        LW   R7, V_GA(R4)         ; deja enfonce a l'image precedente : trait depuis l'ancienne place, sinon un point
        TST  R7
        BEQ  d_pt
        LW   R1, V_OX(R4)
        LW   R2, V_OY(R4)
d_pt:   SW   R1, 1(R3)
        SW   R2, 2(R3)
        LI   R1, F_TR
        LLI  R2, 6
        CALL envoi
d_ng:   LW   R1, V_ET(R4)
        LLI  R2, 1
        AND  R1, R1, R2
        SW   R1, V_GA(R4)
        LW   R1, V_X(R4)          ; sauver sous la nouvelle place, poser le pointeur
        LW   R2, V_Y(R4)
        SW   R1, V_OX(R4)
        SW   R2, V_OY(R4)
        LI   R3, F_SX
        SW   R1, 0(R3)
        SW   R2, 1(R3)
        LI   R3, F_DX
        SW   R1, 0(R3)
        SW   R2, 1(R3)
        LI   R1, F_POS
        LLI  R2, F_POSE-F_POS
        CALL envoi
        POP  R7
        RET

; envoi : R1 = adresse, R2 = nombre de mots -> GFX_CMD (la place dans la FIFO a deja ete verifiee) ; detruit R1 a R3
envoi:  LW   R3, 0(R1)
        SW   R3, 3(R5)
        INC  R1
        DEC  R2
        BNE  envoi
        RET

; forme : dessine le pointeur (17 lignes de 12 pixels) point par point avec FILL_RECT
forme:  PUSH R7
        LI   R1, F_CPT            ; cible = surface du pointeur
        LLI  R2, 5
        CALL envoi
        SW   R0, V_J(R4)
f_lig:  LI   R1, FORME            ; masque blanc de la ligne j, puis masque noir ; bit 11 = pixel de gauche
        LW   R2, V_J(R4)
        ADD  R1, R1, R2
        LW   R1, 0(R1)
        LI   R3, 0xFFFF
        CALL f_masq
        LI   R1, FORME+17
        LW   R2, V_J(R4)
        ADD  R1, R1, R2
        LW   R1, 0(R1)
        MOV  R3, R0
        CALL f_masq
        LW   R2, V_J(R4)
        INC  R2
        SW   R2, V_J(R4)
        LLI  R1, 17
        CMP  R2, R1
        BLT  f_lig
        POP  R7
        RET
; f_masq : R1 = masque, R3 = couleur : un FILL_RECT 1 x 1 par bit a 1 ; x = 11 - numero du bit
f_masq: PUSH R7
        SW   R1, V_M(R4)
        LLI  R2, 11               ; R2 = numero du bit
f_bit:  LW   R1, 2(R5)            ; attend de la place (la carte vide sa FIFO bien plus vite qu'on ne la remplit)
        LLI  R7, 16
        CMP  R1, R7
        BLTU f_bit
        LW   R1, V_M(R4)
        SRL  R1, R1, R2
        LLI  R7, 1
        AND  R1, R1, R7
        BEQ  f_nx
        LI   R1, 0x0300
        SW   R1, 3(R5)
        LLI  R1, 11
        SUB  R1, R1, R2
        SW   R1, 3(R5)            ; x
        LW   R1, V_J(R4)
        SW   R1, 3(R5)            ; y
        SW   R7, 3(R5)            ; 1 x 1
        SW   R7, 3(R5)
        SW   R3, 3(R5)
f_nx:   DEC  R2
        BGE  f_bit
        POP  R7
        RET

; =============================================================================
;  montre : registres en hexadecimal ; message quand la souris arrive ou s'en va
; =============================================================================
montre: PUSH R7
        LW   R1, V_ET(R4)
        LI   R2, VRAM+2170
        CALL vhex
        LW   R1, V_SX(R4)
        LI   R2, VRAM+2182
        CALL vhex
        LW   R1, V_SY(R4)
        LI   R2, VRAM+2194
        CALL vhex
        LI   R2, PORTS
        LW   R1, 0(R2)
        LI   R2, VRAM+2210
        CALL vhex
        SW   R0, V_J(R4)
mo_t:   LW   R3, V_J(R4)          ; TOUCHES : mot j en colonne 9 + 5 j
        LI   R2, SOU+5
        ADD  R2, R2, R3
        LW   R1, 0(R2)
        LLI  R2, 5
        MUL  R3, R3, R2
        LI   R2, VRAM+2250
        ADD  R2, R2, R3
        CALL vhex
        LW   R3, V_J(R4)
        INC  R3
        SW   R3, V_J(R4)
        LLI  R1, 8
        CMP  R3, R1
        BLT  mo_t
        LW   R1, V_ET(R4)         ; [8] souris prete
        LI   R2, 0x0100
        AND  R1, R1, R2
        LW   R2, V_PRE(R4)
        CMP  R1, R2
        BEQ  mo_f
        SW   R1, V_PRE(R4)
        TST  R1
        BNE  mo_oui
        LI   R1, m_sans
        J    mo_m
mo_oui: LI   R1, m_avec
mo_m:   LI   R2, VRAM+321
        CALL vput
mo_f:   POP  R7
        RET

; vhex : R1 en 4 chiffres hexadecimaux a l'adresse R2 de la VRAM ; detruit R1 a R3
vhex:   PUSH R7
        PUSH R5
        LLI  R5, 12
vh_l:   SRL  R3, R1, R5
        LLI  R7, 15
        AND  R3, R3, R7
        LLI  R7, 10
        CMP  R3, R7
        BLTU vh_d
        ADDI R3, R3, 7
vh_d:   LI   R7, 0x0F30
        ADD  R3, R3, R7
        SW   R3, 0(R2)
        INC  R2
        ADDI R5, R5, -4
        BGE  vh_l
        POP  R5
        POP  R7
        RET

; vput : chaine R1 a l'adresse R2 de la VRAM, blanc sur noir ; detruit R1 a R3
vput:   PUSH R7
        LI   R7, 0x0F00
vp_l:   LW   R3, 0(R1)
        TST  R3
        BEQ  vp_f
        OR   R3, R3, R7
        SW   R3, 0(R2)
        INC  R1
        INC  R2
        J    vp_l
vp_f:   POP  R7
        RET

; efface : 2 400 espaces
efface: LI   R1, VRAM
        LI   R2, 2400
        LI   R3, 0x0F20
ef_l:   SW   R3, 0(R1)
        INC  R1
        DEC  R2
        BNE  ef_l
        RET

; sortie : R1 = 1 si Echap (clavier USB) ou un octet de l'UART ; vide aussi la file du clavier
sortie: LI   R2, KBD
so_l:   LW   R1, 0(R2)
        LLI  R3, 1
        AND  R1, R1, R3
        BEQ  so_u
        LW   R1, 1(R2)
        LLI  R3, 0xFF
        AND  R1, R1, R3
        LLI  R3, ECHAP
        CMP  R1, R3
        BNE  so_l
        LLI  R1, 1
        RET
so_u:   LI   R2, UART
        LW   R1, 0(R2)
        AND  R1, R1, R3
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
dr_l:   LW   R1, 0(R2)
        AND  R1, R1, R3
        BEQ  dr_f
        LW   R1, 1(R2)
        J    dr_l
dr_f:   RET

; ---- commandes (mots de GFX_CMD) ----
F_INIT: .word 0x0100, 0, 0, LARG, HAUT        ; cible = ecran, tout en FOND
        .word 0x0201, FOND, 0
        .word 0x0100, 0x11, 0, 12, 18         ; sauvegarde
        .word 0x0201, FOND, 0
        .word 0x0100, 0x10, 0, 12, 18         ; pointeur
        .word 0x0201, 0xF81F, 0
        .word 0x0600, 0xF81F                  ; SET_KEY
F_INITE:
F_CPT:  .word 0x0100, 0x10, 0, 12, 18
F_ENL:  .word 0x0100, 0, 0, LARG, HAUT        ; enlever : sauvegarde -> ecran a l'ancienne place
        .word 0x0102, 0x11, 0, 12, 18
        .word 0x0500, 0, 0, 12, 18
F_OX:   .word 0, 0
F_ENLE:
F_EFF:  .word 0x0201, FOND, 0
F_TR:   .word 0x0400, 0, 0, 0, 0, 0xFFFF
F_POS:  .word 0x0100, 0x11, 0, 12, 18         ; sauver : ecran a la nouvelle place -> sauvegarde
        .word 0x0102, 0, 0, LARG, HAUT
        .word 0x0500
F_SX:   .word 0, 0, 12, 18, 0, 0
        .word 0x0100, 0, 0, LARG, HAUT        ; poser : pointeur -> ecran, avec transparence
        .word 0x0102, 0x10, 0, 12, 18
        .word 0x0501, 0, 0, 12, 18
F_DX:   .word 0, 0
F_POSE:
; le pointeur : 17 masques des pixels blancs (contour), puis 17 des pixels noirs ; bit 11 = pixel de gauche
FORME:
        .word 0x800, 0xC00, 0xA00, 0x900, 0x880, 0x840, 0x820, 0x810, 0x808, 0x804, 0x83E, 0x920, 0xA90, 0xC90, 0x848, 0x048, 0x030
        .word 0x000, 0x000, 0x400, 0x600, 0x700, 0x780, 0x7C0, 0x7E0, 0x7F0, 0x7F8, 0x7C0, 0x6C0, 0x460, 0x060, 0x030, 0x030, 0x000
m_titre: .string "IRCHYSTEM - essai de la souris"
m_aide:  .string "bouton gauche : dessiner    bouton droit : effacer    Echap : quitter"
m_lig1:  .string "SOU_ETAT ....  SOU_X ....  SOU_Y ....  USB_PORTS ...."
m_lig2:  .string "TOUCHES  .... .... .... .... .... .... .... ...."
m_sans:  .string "Pas de souris : branche-la sur un des deux ports USB."
m_avec:  .string "Souris prete.                                        "
m_abs:   .string "carte graphique absente\r"
m_sd:    .string "carte graphique : il faut le 720p et une SDRAM en bon etat\r"

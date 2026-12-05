; =============================================================================
;  couleurs.asm : TEST DE LA COULEUR PAR CASE SUR LA CARTE (rapport 11)
;
;  Trois écrans en mode graphique 256 x 192 avec une paire fond/encre par case de 8 x 8 points.
;  Une touche (clavier USB ou terminal) passe à l'écran suivant ; après le 3e, retour au moniteur.
;
;  ECRAN 1 : la grille des 256 paires (fond, encre). Au centre, 16 colonnes x 16 lignes de cases de 8 x 8 points.
;            Colonne = couleur de l'ENCRE (0 à gauche, F à droite), ligne = couleur du FOND (0 en haut, F en bas).
;            Chaque case est coupée en deux : la moitié gauche est à l'encre, la moitié droite au fond.
;            A voir : sur la diagonale (fond = encre) la case est unie, partout ailleurs deux couleurs nettes
;            qui ne bavent pas sur les cases voisines.
;  ECRAN 2 : 16 barres verticales unies, de la couleur 0 (noir, à gauche) à la couleur F (à droite). 16 points de large.
;            A voir : 16 couleurs toutes différentes, dans l'ordre de la palette, sans bande décalée.
;  ECRAN 3 : un cadre d'un point (2 points d'écran) sur les quatre bords de l'image 256 x 192, blanc sur noir.
;            A voir : les quatre côtés visibles en entier, le même trait partout, rien au milieu.
;
;  Lancer : « run couleurs.imx » (carte FAT32)  ou  python3 outils/im1send.py exemples/couleurs.asm
; =============================================================================
.org 0x1100
.equ IO,      0xF000        ; +0x12 VID_MODE, +0x13 VID_COLORS
.equ VRAM,    0x8000        ; 3072 mots = l'image 256 x 192 (16 mots par ligne, bit 15 = point de gauche)
.equ ATTR,    0x8C00        ; 384 mots d'attributs : 2 cases par mot, octet haut = case de gauche, octet = {fond, encre}
.equ UART_ST, 0xF040
.equ CURPOS,  0xF010
.equ VARS,    0x0F00        ; variables du moniteur (curseur d'écran)

        PUSH R7
        LI   R1, m_titre
        CALL ps
        CALL drain                ; vide les touches qui attendent (la fin de « run couleurs.imx »)
        LI   R4, IO
        LLI  R1, 0x00
        SW   R1, 0x13(R4)         ; VID_COLORS : bordure noire

; ---- ECRAN 1 : la grille fond x encre ----
        LI   R1, VRAM
        LI   R2, VRAM+3072
        LI   R3, 0xF0F0           ; dans chaque case : 4 points à 1 (encre) puis 4 points à 0 (fond)
        CALL fill
        LI   R1, ATTR
        LI   R2, ATTR+384
        LI   R3, 0x0F0F           ; les cases hors grille : blanc sur noir
        CALL fill
        LLI  R1, 0                ; R1 = fond (0 à 15)
g_p:    LLI  R2, 0                ; R2 = j : le mot d'attributs j contient les encres 2j et 2j+1
g_j:    LLI  R3, 4
        SLL  R4, R1, R3           ; R4 = fond << 4
        ADD  R5, R2, R2           ; R5 = 2j
        OR   R5, R5, R4           ; R5 = octet de la case de gauche : {fond, encre 2j}
        ADDI R3, R5, 1            ; R3 = octet de la case de droite : {fond, encre 2j+1}
        LLI  R4, 8
        SLL  R5, R5, R4
        OR   R3, R3, R5           ; R3 = le mot d'attributs
        ADDI R4, R1, 4            ; la grille commence à la ligne de cases 4
        LLI  R5, 4
        SLL  R4, R4, R5           ; x 16 mots par ligne de cases
        ADD  R4, R4, R2
        ADDI R4, R4, 4            ; et à la colonne de cases 8 (= mot 4)
        LI   R5, ATTR
        ADD  R4, R4, R5
        SW   R3, 0(R4)
        ADDI R2, R2, 1
        LLI  R3, 8
        CMP  R2, R3
        BNE  g_j
        ADDI R1, R1, 1
        LLI  R3, 16
        CMP  R1, R3
        BNE  g_p
        CALL gfx                  ; on passe en mode graphique + couleur par case
        CALL waitkey

; ---- ECRAN 2 : 16 barres ----
        LI   R1, VRAM
        LI   R2, VRAM+3072
        LI   R3, 0xFFFF          ; tous les points à 1 : on ne voit que l'encre
        CALL fill
        LLI  R1, 0                ; R1 = k : numéro de barre (2 cases de large)
b_k:    LLI  R4, 8
        SLL  R3, R1, R4
        OR   R3, R3, R1           ; R3 = {k, k} : deux cases d'encre k (fond 0)
        LI   R2, ATTR
        ADD  R2, R2, R1           ; mot k de la 1re ligne de cases
        LLI  R5, 24               ; 24 lignes de cases
b_r:    SW   R3, 0(R2)
        ADDI R2, R2, 16
        ADDI R5, R5, -1
        BNE  b_r
        ADDI R1, R1, 1
        LLI  R3, 16
        CMP  R1, R3
        BNE  b_k
        CALL waitkey

; ---- ECRAN 3 : le cadre ----
        LI   R1, VRAM
        LI   R2, VRAM+3072
        LLI  R3, 0
        CALL fill                 ; image vide
        LI   R1, ATTR
        LI   R2, ATTR+384
        LI   R3, 0x0F0F
        CALL fill                 ; blanc sur noir partout
        LI   R1, VRAM
        LI   R2, VRAM+16
        LI   R3, 0xFFFF
        CALL fill                 ; ligne 0 entière
        LI   R1, 0x8BF0           ; VRAM + 191 x 16
        LI   R2, VRAM+3072
        LI   R3, 0xFFFF
        CALL fill                 ; ligne 191 entière
        LI   R1, VRAM+16
        LLI  R2, 190              ; lignes 1 à 190
        LI   R3, 0x8000           ; premier point de la ligne
        LLI  R5, 1                ; dernier point de la ligne
c_l:    SW   R3, 0(R1)
        SW   R5, 15(R1)
        ADDI R1, R1, 16
        ADDI R2, R2, -1
        BNE  c_l
        CALL waitkey

; ---- retour au mode texte : écran effacé, curseur du moniteur en haut à gauche ----
        LI   R2, IO
        SW   R0, 0x12(R2)         ; VID_MODE = texte
        LI   R1, VRAM
        LI   R2, VRAM+3072
        LI   R3, 0x0F20
        CALL fill
        LI   R1, VARS
        SW   R0, 0(R1)
        SW   R0, 2(R1)
        SW   R0, 3(R1)
        LI   R1, CURPOS
        SW   R0, 0(R1)
        LI   R1, m_fin
        CALL ps
        POP  R7
        RET

; gfx : VID_MODE = 3 (graphique + couleur par case)
gfx:    LI   R2, IO
        LLI  R1, 3
        SW   R1, 0x12(R2)
        RET

; fill : R1 = début, R2 = fin (exclue), R3 = valeur
fill:   SW   R3, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  fill
        RET

; drain : vide la file du clavier USB et l'octet reçu par l'UART
drain:  LI   R2, IO
        LW   R1, 0(R2)
        ADDI R3, R0, 1
        AND  R1, R1, R3
        BEQ  dr_u
        LW   R1, 1(R2)
        B    drain
dr_u:   LI   R2, UART_ST
        LW   R1, 0(R2)
        AND  R1, R1, R3
        BEQ  dr_e
        LW   R1, 1(R2)
        B    dr_u
dr_e:   RET

; waitkey : attend une touche (clavier USB ou terminal) et la retire
waitkey: LI  R2, IO
        LW   R1, 0(R2)
        ADDI R3, R0, 1
        AND  R1, R1, R3
        BNE  wk_kb
        LI   R2, UART_ST
        LW   R1, 0(R2)
        AND  R1, R1, R3
        BEQ  waitkey
        LW   R1, 1(R2)
        RET
wk_kb:  LW   R1, 1(R2)
        RET

; ps : puts du moniteur (table de saut, entrée 0x12)
ps:     PUSH R7
        LLI  R5, 0x12
        JALR R7, R5, 0
        POP  R7
        RET

m_titre: .string "Test des couleurs : 3 ecrans, une touche = ecran suivant\r"
m_fin:   .string "Test des couleurs termine\r"

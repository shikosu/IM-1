; =============================================================================
;  cube.asm — cube filaire qui tourne, sur l'écran HDMI de l'IM-1
;
;  Port de « cube.asm » (x86-64, NASM, flottants, image PPM sur stdout) vers l'IM-1 :
;    - pas de flottants     → virgule fixe : coordonnées entières (le cube va de -64 à +64), sinus/cosinus en Q8
;                             (256 = 1,0) lus dans une table de 256 entrées (un tour = 256), plus de fsincos
;    - pas de division      → l'IM-1 n'a ni MUL ni DIV : la multiplication est un décalage-addition (sous-programme
;                             « mul »), et 1/z vient d'une table (« rtab »)
;    - pas de pixels        → l'écran est du TEXTE 80 x 30 : chaque arête est tracée case par case (Bresenham, comme
;                             l'original) avec le caractère - | / \ qui suit sa pente ; une case fait 8 x 16 pixels,
;                             donc x compte double par rapport à y
;    - pas de syscall write → on dessine dans un tampon (0x3100) puis on ne recopie dans la VRAM que les cases qui
;                             changent (pas de scintillement)
;    - terminal série        → la même image part en séquences ANSI vers le terminal du Mac, MAIS le lien (115 200
;                             bauds ≈ 11 Ko/s) est trop lent pour 25 images/s : « pump » envoie, pendant l'attente
;                             de fin d'image, les cases modifiées d'un cliché de l'image (on repart d'un nouveau
;                             cliché quand le précédent est fini) ; l'écran HDMI garde ses 25 images/s
;  Une touche (clavier USB ou terminal) = fin et retour au moniteur.
;  Lancement : « run cube.imx » (carte FAT32) ou  python3 outils/im1send.py exemples/cube.asm
;
;  Ce fichier est GÉNÉRÉ par outils/gen_cube.py (qui calcule les tables) à partir de outils/cube_template.asm.
; =============================================================================
.org 0x1000

.equ VB,      0x3000          ; variables (R4 pointe dessus pendant tout le programme)
.equ PROJ,    0x3040          ; coordonnées écran des 8 sommets : (x, y) x 8 = 16 mots
.equ BUFB,    0x3100          ; tampon d'image : 80 x 30 cases
.equ BUFEND,  0x3A60          ; BUFB + 2400
.equ TBUF,    0x3A60          ; cliché de l'image en cours d'envoi au terminal (2400 mots)
.equ SHAD,    0x43C0          ; ce que le terminal affiche déjà (TBUF + 2400)
.equ SHADEND, 0x4D20          ; SHAD + 2400
.equ VRAM,    0x8000
.equ TIMER,   0xF020
.equ KBD_ST,  0xF000
.equ UART_ST, 0xF040
.equ CURCTL,  0xF011
.equ CURPOS,  0xF010
.equ VARS,    0x0F00          ; variables du moniteur (curseur d'écran)
.equ STEP,    2               ; de combien l'angle avance à chaque image (256 = un tour)
.equ FRAME,   40              ; durée d'une image en ms (25 images/s)
.equ TILT,    20          ; inclinaison fixe autour de X (0 = comme l'original : rotation autour de Y seulement)
.equ ZOFF,    224          ; distance de la caméra (3,5 x 64 ; z' = z + ZOFF va de 113 à 335 : la grande diagonale du cube fait 111)
.equ COLOR,   0x0A00          ; vert clair sur fond noir

; ---- variables (décalages par rapport à R4) ----
.equ ANG,  0                  ; angle de rotation autour de Y
.equ CA,   1                  ; cos(ANG) en Q8
.equ SA,   2                  ; sin(ANG)
.equ CB,   3                  ; cos(TILT)
.equ SB,   4                  ; sin(TILT)
.equ VI,   5                  ; numéro du sommet / de l'arête en cours
.equ X0,   6                  ; ligne en cours de tracé : départ, arrivée
.equ Y0,   7
.equ X1,   8
.equ Y1,   9
.equ DX,   10                 ; |x1 - x0|
.equ DY,   11                 ; -|y1 - y0|
.equ SX,   12                 ; sens de pas : +1 ou -1
.equ SY,   13
.equ ERR,  14                 ; erreur de Bresenham
.equ CH,   15                 ; case à écrire (couleur + caractère)
.equ T1,   16                 ; temporaires
.equ T2,   17
.equ T3,   18
.equ VX,   19                 ; sommet courant
.equ VY,   20
.equ VZ,   21
.equ Y2,   22                 ; sommet après rotations
.equ Z2,   23
.equ CURC, 24                 ; état du curseur matériel avant le programme
.equ LAST, 25                 ; heure du début de l'image
.equ SI,   26                 ; terminal : indice de la prochaine case à examiner (2399 ou plus = cliché fini)
.equ LP,   27                 ; terminal : case où se trouve son curseur (0xFFFF = inconnue)
.equ LR,   28                 ; terminal : ligne de la dernière case écrite
.equ UI,   29                 ; terminal : case en cours d'envoi
.equ UR,   30                 ; ... sa ligne
.equ UC,   31                 ; ... sa colonne

start:  PUSH R7
        LI   R4, VB
        LI   R2, CURCTL       ; curseur matériel éteint pendant le programme
        LW   R1, 0(R2)
        SW   R1, CURC(R4)
        SW   R0, 0(R2)
        SW   R0, ANG(R4)
        LLI  R1, TILT         ; sin et cos de l'inclinaison, calculés une fois
        LI   R2, sint
        ADD  R2, R2, R1
        LW   R3, 0(R2)
        SW   R3, SB(R4)
        LLI  R2, 64
        ADD  R1, R1, R2
        LLI  R2, 255
        AND  R1, R1, R2
        LI   R2, sint
        ADD  R2, R2, R1
        LW   R3, 0(R2)
        SW   R3, CB(R4)
        LI   R1, VRAM         ; écran vide
        LI   R2, VRAM+2400
        LI   R3, 0x0F20
cl_scr: SW   R3, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  cl_scr
        LI   R1, SHAD         ; le terminal est supposé vide : ce qu'il affiche = des espaces
        LI   R2, SHADEND
        LI   R3, 0x0F20
cl_shd: SW   R3, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  cl_shd
        LI   R1, 2400
        SW   R1, SI(R4)       ; « cliché fini » : le premier appel de pump en prend un
        ADDI R1, R0, -1
        SW   R1, LP(R4)
        LI   R1, s_init       ; terminal : attributs normaux, vert clair sur noir, écran effacé, curseur caché
        CALL ustr
        LI   R2, KBD_ST       ; vide ce qui attend (la fin de « run cube.imx » tapée au clavier)
        LW   R1, 1(R2)
        LI   R2, UART_ST
        LW   R1, 1(R2)
        LI   R2, TIMER
        LW   R1, 0(R2)
        SW   R1, LAST(R4)

; ---------------------------------------------------------------- une image
frame:  CALL clrbuf
        CALL angle
        SW   R0, VI(R4)
fr_v:   CALL vertex           ; projette les 8 sommets
        LW   R1, VI(R4)
        ADDI R1, R1, 1
        SW   R1, VI(R4)
        ADDI R1, R1, -8
        BNE  fr_v
        SW   R0, VI(R4)
fr_e:   CALL edge             ; trace les 12 arêtes
        LW   R1, VI(R4)
        ADDI R1, R1, 1
        SW   R1, VI(R4)
        ADDI R1, R1, -12
        BNE  fr_e
        CALL blit             ; tampon → écran
        CALL waitf            ; attend la fin de l'image
        CALL anykey
        TST  R1
        BEQ  frame

; ---------------------------------------------------------------- fin : on rend un écran propre au moniteur
        LI   R1, VRAM
        LI   R2, VRAM+2400
        LI   R3, 0x0F20
ex_lp:  SW   R3, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  ex_lp
        LI   R1, VARS         ; le curseur du moniteur repart en haut à gauche
        SW   R0, 0(R1)
        SW   R0, 2(R1)
        SW   R0, 3(R1)
        LI   R1, s_exit       ; terminal : attributs normaux, écran effacé, curseur remis en haut et visible
        CALL ustr
        LI   R2, CURPOS
        SW   R0, 0(R2)
        LI   R2, CURCTL
        LW   R1, CURC(R4)
        SW   R1, 0(R2)
        POP  R7
        RET

; ---------------------------------------------------------------- outils
; mul : R1 x R2 (signés, le produit doit tenir dans 16 bits) → R1.   Détruit R2, R3, R5.
; Décalage-addition : pour chaque bit à 1 de R2 on ajoute R1, et R1 double à chaque tour.
mul:    MOV  R5, R0           ; R5 = nombre de signes « - » rencontrés
        TST  R1
        BGE  mu_a
        SUB  R1, R0, R1
        ADDI R5, R5, 1
mu_a:   TST  R2
        BGE  mu_b
        SUB  R2, R0, R2
        ADDI R5, R5, 1
mu_b:   PUSH R5
        MOV  R3, R0           ; R3 = somme
mu_lp:  TST  R2
        BEQ  mu_d
        ADDI R5, R0, 1
        AND  R5, R5, R2
        BEQ  mu_s
        ADD  R3, R3, R1
mu_s:   ADD  R1, R1, R1
        LLI  R5, 1
        SRL  R2, R2, R5
        J    mu_lp
mu_d:   POP  R5
        LLI  R2, 1
        AND  R5, R5, R2       ; résultat négatif si un seul des deux l'était
        BEQ  mu_r
        SUB  R3, R0, R3
mu_r:   MOV  R1, R3
        RET

; angle : avance l'angle et range cos / sin dans CA / SA
angle:  LW   R1, ANG(R4)
        LLI  R2, STEP
        ADD  R1, R1, R2
        LLI  R2, 255
        AND  R1, R1, R2       ; modulo 256
        SW   R1, ANG(R4)
        LI   R2, sint
        ADD  R2, R2, R1
        LW   R3, 0(R2)
        SW   R3, SA(R4)
        LLI  R2, 64           ; cos(a) = sin(a + un quart de tour)
        ADD  R1, R1, R2
        LLI  R2, 255
        AND  R1, R1, R2
        LI   R2, sint
        ADD  R2, R2, R1
        LW   R3, 0(R2)
        SW   R3, CA(R4)
        RET

; vertex : sommet n° VI → rotation autour de Y, inclinaison autour de X, projection → PROJ[VI]
vertex: PUSH R7
        LW   R1, VI(R4)
        ADD  R2, R1, R1
        ADD  R1, R1, R2       ; VI x 3
        LI   R2, verts
        ADD  R2, R2, R1
        LW   R1, 0(R2)
        SW   R1, VX(R4)
        LW   R1, 1(R2)
        SW   R1, VY(R4)
        LW   R1, 2(R2)
        SW   R1, VZ(R4)
        ; x1 = (x.cos - z.sin) / 256        z1 = (x.sin + z.cos) / 256      (rotation autour de Y)
        LW   R1, VX(R4)
        LW   R2, CA(R4)
        CALL mul
        SW   R1, T1(R4)
        LW   R1, VZ(R4)
        LW   R2, SA(R4)
        CALL mul
        LW   R2, T1(R4)
        SUB  R2, R2, R1
        LLI  R1, 8
        SRA  R2, R2, R1
        SW   R2, T2(R4)       ; T2 = x1
        LW   R1, VX(R4)
        LW   R2, SA(R4)
        CALL mul
        SW   R1, T1(R4)
        LW   R1, VZ(R4)
        LW   R2, CA(R4)
        CALL mul
        LW   R2, T1(R4)
        ADD  R2, R2, R1
        LLI  R1, 8
        SRA  R2, R2, R1
        SW   R2, T3(R4)       ; T3 = z1
        ; y2 = (y.cosB - z1.sinB) / 256     z2 = (y.sinB + z1.cosB) / 256   (inclinaison autour de X)
        LW   R1, VY(R4)
        LW   R2, CB(R4)
        CALL mul
        SW   R1, T1(R4)
        LW   R1, T3(R4)
        LW   R2, SB(R4)
        CALL mul
        LW   R2, T1(R4)
        SUB  R2, R2, R1
        LLI  R1, 8
        SRA  R2, R2, R1
        SW   R2, Y2(R4)
        LW   R1, VY(R4)
        LW   R2, SB(R4)
        CALL mul
        SW   R1, T1(R4)
        LW   R1, T3(R4)
        LW   R2, CB(R4)
        CALL mul
        LW   R2, T1(R4)
        ADD  R2, R2, R1
        LLI  R1, 8
        SRA  R2, R2, R1
        SW   R2, Z2(R4)
        ; projection : r = rtab[z' - 96] = FX x 256 / z'   avec z' = z2 + ZOFF
        LW   R1, Z2(R4)
        LLI  R2, ZOFF
        ADD  R1, R1, R2
        LLI  R2, 96
        SUB  R1, R1, R2
        LI   R2, rtab
        ADD  R2, R2, R1
        LW   R1, 0(R2)
        SW   R1, T3(R4)       ; T3 = r
        LW   R1, T2(R4)       ; x écran = 40 + x1 . r / 256
        LW   R2, T3(R4)
        CALL mul
        LLI  R2, 8
        SRA  R1, R1, R2
        LLI  R2, 40
        ADD  R1, R1, R2
        SW   R1, T1(R4)
        LW   R1, Y2(R4)       ; y écran = 15 + y2 . r / 512  (une case est 2 fois plus haute que large)
        LW   R2, T3(R4)
        CALL mul
        LLI  R2, 9
        SRA  R1, R1, R2
        ADDI R1, R1, 15
        SW   R1, T2(R4)
        LW   R1, VI(R4)
        ADD  R1, R1, R1
        LI   R2, PROJ
        ADD  R2, R2, R1
        LW   R1, T1(R4)
        SW   R1, 0(R2)
        LW   R1, T2(R4)
        SW   R1, 1(R2)
        POP  R7
        RET

; edge : arête n° VI → X0,Y0 → X1,Y1, puis tracé
edge:   PUSH R7
        LW   R1, VI(R4)
        ADD  R1, R1, R1
        LI   R2, edges
        ADD  R2, R2, R1
        LW   R1, 0(R2)        ; sommet de départ
        LW   R3, 1(R2)        ; sommet d'arrivée
        ADD  R1, R1, R1
        LI   R2, PROJ
        ADD  R2, R2, R1
        LW   R1, 0(R2)
        SW   R1, X0(R4)
        LW   R1, 1(R2)
        SW   R1, Y0(R4)
        ADD  R3, R3, R3
        LI   R2, PROJ
        ADD  R2, R2, R3
        LW   R1, 0(R2)
        SW   R1, X1(R4)
        LW   R1, 1(R2)
        SW   R1, Y1(R4)
        CALL line
        POP  R7
        RET

; line : Bresenham de (X0,Y0) à (X1,Y1) dans le tampon, avec le caractère qui suit la pente
line:   PUSH R7
        LW   R1, X1(R4)       ; dx = |x1 - x0|, sx = sens
        LW   R2, X0(R4)
        SUB  R3, R1, R2
        ADDI R5, R0, 1
        TST  R3
        BGE  li_a
        SUB  R3, R0, R3
        ADDI R5, R0, -1
li_a:   SW   R3, DX(R4)
        SW   R5, SX(R4)
        LW   R1, Y1(R4)       ; dy = -|y1 - y0|, sy = sens
        LW   R2, Y0(R4)
        SUB  R3, R1, R2
        ADDI R5, R0, 1
        TST  R3
        BGE  li_b
        SUB  R3, R0, R3
        ADDI R5, R0, -1
li_b:   SW   R5, SY(R4)
        SUB  R3, R0, R3
        SW   R3, DY(R4)
        ; caractère : pente en pixels = 2.|dy| / |dx|  (une case = 8 x 16 pixels)
        LW   R1, DX(R4)       ; R1 = adx
        LW   R2, DY(R4)
        SUB  R2, R0, R2       ; R2 = ady
        LLI  R3, 2
        SLL  R5, R2, R3
        ADD  R5, R5, R2       ; 5 . ady
        CMP  R5, R1
        BGEU li_c             ; 5.ady >= adx : pas assez plat pour « - »
        LLI  R3, 0x2D         ; '-' (pente < 0,4)
        J    li_ch
li_c:   LLI  R3, 2
        SLL  R5, R2, R3       ; 4 . ady
        LLI  R3, 2
        SLL  R3, R1, R3
        ADD  R3, R3, R1       ; 5 . adx
        CMP  R5, R3
        BLTU li_d             ; 4.ady < 5.adx : pas assez raide pour « | »
        LLI  R3, 0x7C         ; '|' (pente > 2,5)
        J    li_ch
li_d:   LW   R1, SX(R4)
        LW   R2, SY(R4)
        CMP  R1, R2
        BEQ  li_e
        LLI  R3, 0x2F         ; '/'
        J    li_ch
li_e:   LLI  R3, 0x5C         ; '\'
li_ch:  LI   R1, COLOR
        OR   R3, R3, R1
        SW   R3, CH(R4)
        LW   R1, DX(R4)       ; err = dx + dy
        LW   R2, DY(R4)
        ADD  R1, R1, R2
        SW   R1, ERR(R4)
li_lp:  CALL plot
        LW   R1, X0(R4)       ; arrivé ?
        LW   R2, X1(R4)
        CMP  R1, R2
        BNE  li_n
        LW   R1, Y0(R4)
        LW   R2, Y1(R4)
        CMP  R1, R2
        BEQ  li_r
li_n:   LW   R1, ERR(R4)
        ADD  R1, R1, R1       ; e2 = 2 . err
        SW   R1, T1(R4)
        LW   R2, DY(R4)
        CMP  R1, R2
        BLT  li_y             ; e2 < dy : pas de pas en x
        LW   R3, ERR(R4)
        ADD  R3, R3, R2
        SW   R3, ERR(R4)
        LW   R3, X0(R4)
        LW   R5, SX(R4)
        ADD  R3, R3, R5
        SW   R3, X0(R4)
li_y:   LW   R1, T1(R4)
        LW   R2, DX(R4)
        CMP  R1, R2
        BGT  li_lp            ; e2 > dx : pas de pas en y
        LW   R3, ERR(R4)
        ADD  R3, R3, R2
        SW   R3, ERR(R4)
        LW   R3, Y0(R4)
        LW   R5, SY(R4)
        ADD  R3, R3, R5
        SW   R3, Y0(R4)
        J    li_lp
li_r:   POP  R7
        RET

; plot : écrit CH dans la case (X0,Y0) du tampon, si elle est dans l'écran (80 x 30)
plot:   LW   R1, X0(R4)
        LLI  R2, 80
        CMP  R1, R2
        BGEU pl_r             ; (négatif = très grand en non signé : refusé aussi)
        LW   R2, Y0(R4)
        LLI  R3, 30
        CMP  R2, R3
        BGEU pl_r
        MOV  R5, R2
        LLI  R3, 6
        SLL  R2, R2, R3       ; y . 64
        LLI  R3, 4
        SLL  R5, R5, R3       ; y . 16
        ADD  R2, R2, R5       ; y . 80
        ADD  R1, R1, R2
        LI   R2, BUFB
        ADD  R1, R1, R2
        LW   R2, CH(R4)
        SW   R2, 0(R1)
pl_r:   RET

; clrbuf : tampon vide
clrbuf: LI   R1, BUFB
        LI   R2, BUFEND
        LI   R3, 0x0F20
cb_lp:  SW   R3, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  cb_lp
        RET

; blit : recopie dans la VRAM les seules cases qui ont changé
blit:   LI   R1, VRAM
        LI   R2, BUFB
bl_lp:  LW   R3, 0(R2)
        LW   R5, 0(R1)
        CMP  R3, R5
        BEQ  bl_s
        SW   R3, 0(R1)
bl_s:   ADDI R1, R1, 1
        ADDI R2, R2, 1
        LI   R3, BUFEND
        CMP  R2, R3
        BNE  bl_lp
        RET

; waitf : attend que FRAME ms se soient écoulées depuis le début de l'image précédente ;
;         le temps d'attente sert à envoyer des cases au terminal (pump)
waitf:  PUSH R7
wf_lp:  LI   R2, TIMER
        LW   R1, 0(R2)
        LW   R3, LAST(R4)
        SUB  R1, R1, R3
        LLI  R3, FRAME
        CMP  R1, R3
        BGEU wf_dn
        CALL pump
        J    wf_lp
wf_dn:  LI   R2, TIMER
        LW   R1, 0(R2)
        SW   R1, LAST(R4)
        POP  R7
        RET

; ---------------------------------------------------------------- terminal série (ANSI)
; ut : envoie l'octet R1 (attend que l'émetteur soit libre)
ut:     LI   R2, UART_ST
ut_w:   LW   R3, 0(R2)
        LLI  R5, 2
        AND  R3, R3, R5       ; bit 1 = émetteur prêt
        BEQ  ut_w
        SW   R1, 1(R2)
        RET

; ustr : envoie la chaîne (1 caractère par mot, terminée par 0) d'adresse R1
ustr:   PUSH R7
us_lp:  SW   R1, T1(R4)
        LW   R1, 0(R1)
        TST  R1
        BEQ  us_dn
        CALL ut
        LW   R1, T1(R4)
        ADDI R1, R1, 1
        J    us_lp
us_dn:  POP  R7
        RET

; udec : envoie R1 (0 à 99) en décimal
udec:   PUSH R7
        MOV  R5, R0
ud_t:   BLTUI R1, 10, R2, ud_o
        ADDI R1, R1, -10
        ADDI R5, R5, 1
        J    ud_t
ud_o:   SW   R1, T3(R4)
        TST  R5
        BEQ  ud_u
        LLI  R1, 48
        ADD  R1, R1, R5
        CALL ut
ud_u:   LW   R1, T3(R4)
        LLI  R2, 48
        ADD  R1, R1, R2
        CALL ut
        POP  R7
        RET

; uesc : envoie ESC [
uesc:   PUSH R7
        LLI  R1, 27
        CALL ut
        LLI  R1, 0x5B
        CALL ut
        POP  R7
        RET

; uch : envoie le caractère (octet bas) de la case R1 ; un espace si ce n'est pas imprimable
uch:    PUSH R7
        LLI  R2, 255
        AND  R1, R1, R2
        BGEUI R1, 32, R2, uc_p
        LLI  R1, 32
uc_p:   CALL ut
        POP  R7
        RET

; divmod80 : R1 = indice de case → R2 = ligne, R3 = colonne
divmod80:
        MOV  R5, R1
        MOV  R2, R0
dv_lp:  BLTUI R5, 80, R3, dv_dn
        LLI  R3, 80
        SUB  R5, R5, R3
        ADDI R2, R2, 1
        J    dv_lp
dv_dn:  MOV  R3, R5
        RET

; pump : un petit morceau de travail pour le terminal (au plus quelques ms)
;   - cliché terminé : on prend un nouveau cliché (TBUF) de l'image
;   - sinon on cherche la prochaine case de TBUF différente de ce que le terminal affiche (SHAD) et on l'envoie
pump:   PUSH R7
        LW   R1, SI(R4)
        LI   R2, 2399         ; la dernière case n'est jamais écrite : le terminal défilerait
        CMP  R1, R2
        BLTU pu_scan
pu_snap: LI  R1, BUFB         ; nouveau cliché
        LI   R2, TBUF
        LI   R3, BUFEND
pu_cp:  LW   R5, 0(R1)
        SW   R5, 0(R2)
        ADDI R1, R1, 1
        ADDI R2, R2, 1
        CMP  R1, R3
        BNE  pu_cp
        SW   R0, SI(R4)
        J    pu_ret
pu_scan: LI  R2, TBUF
        ADD  R2, R2, R1       ; R2 = &TBUF[i]
pu_f:   LW   R5, 0(R2)
        LI   R3, 2400
        ADD  R3, R3, R2
        LW   R3, 0(R3)        ; SHAD[i]
        CMP  R5, R3
        BNE  pu_cell
        ADDI R1, R1, 1
        ADDI R2, R2, 1
        LI   R3, 2399
        CMP  R1, R3
        BLTU pu_f
        SW   R1, SI(R4)       ; plus rien à envoyer : cliché fini
        J    pu_ret
pu_cell: SW  R1, UI(R4)       ; la case i diffère : le terminal la reçoit
        LI   R3, 2400
        ADD  R3, R3, R2
        SW   R5, 0(R3)        ; SHAD[i] = TBUF[i]
        CALL divmod80
        SW   R2, UR(R4)
        SW   R3, UC(R4)
        LW   R1, LP(R4)
        LW   R2, UI(R4)
        CMP  R1, R2
        BEQ  pu_chr           ; le curseur du terminal est déjà là
        ADDI R3, R1, 1
        BEQ  pu_abs           ; position inconnue
        CMP  R1, R2
        BGEU pu_abs           ; derrière nous
        LW   R3, LR(R4)
        LW   R5, UR(R4)
        CMP  R3, R5
        BNE  pu_abs           ; pas la même ligne
        SUB  R2, R2, R1       ; écart (>= 1)
        SW   R2, T2(R4)
        BGEUI R2, 5, R3, pu_fwd
        SW   R1, T1(R4)       ; écart <= 4 : on réécrit les cases d'entre-deux (inchangées), plus court qu'un déplacement
pu_gap: LW   R1, T1(R4)
        LI   R2, TBUF
        ADD  R2, R2, R1
        LW   R1, 0(R2)
        CALL uch
        LW   R1, T1(R4)
        ADDI R1, R1, 1
        SW   R1, T1(R4)
        LW   R2, UI(R4)
        CMP  R1, R2
        BNE  pu_gap
        J    pu_chr
pu_fwd: CALL uesc             ; ESC [ n C : n colonnes vers la droite
        LW   R1, T2(R4)
        CALL udec
        LLI  R1, 0x43
        CALL ut
        J    pu_chr
pu_abs: CALL uesc             ; ESC [ ligne ; colonne H
        LW   R1, UR(R4)
        ADDI R1, R1, 1
        CALL udec
        LLI  R1, 0x3B
        CALL ut
        LW   R1, UC(R4)
        ADDI R1, R1, 1
        CALL udec
        LLI  R1, 0x48
        CALL ut
pu_chr: LW   R1, UI(R4)
        LI   R2, TBUF
        ADD  R2, R2, R1
        LW   R1, 0(R2)
        CALL uch
        LW   R1, UI(R4)
        ADDI R2, R1, 1
        SW   R2, SI(R4)
        LW   R3, UC(R4)
        BNEI R3, 79, R5, pu_lp
        ADDI R2, R0, -1       ; dernière colonne : on ne sait plus où est le curseur du terminal
pu_lp:  SW   R2, LP(R4)
        LW   R3, UR(R4)
        SW   R3, LR(R4)
pu_ret: POP  R7
        RET

; anykey : R1 = 1 si une touche (USB ou UART) attend ; elle est alors retirée pour ne pas partir dans le moniteur
anykey: LLI  R3, 1
        LI   R2, KBD_ST
        LW   R1, 0(R2)
        AND  R1, R1, R3
        BNE  ak_y
        LI   R2, UART_ST
        LW   R1, 0(R2)
        AND  R1, R1, R3
        BNE  ak_y
        MOV  R1, R0
        RET
ak_y:   LW   R1, 1(R2)
        ADDI R1, R0, 1
        RET

; ---------------------------------------------------------------- données
; séquences pour le terminal : ESC[0m  ESC[40;92m (noir / vert clair)  ESC[2J  ESC[?25l (curseur caché)
s_init: .word 27, 0x5B, 0x30, 0x6D,  27, 0x5B, 0x34, 0x30, 0x3B, 0x39, 0x32, 0x6D,  27, 0x5B, 0x32, 0x4A
        .word 27, 0x5B, 0x3F, 0x32, 0x35, 0x6C, 0
; ESC[0m  ESC[2J  ESC[H  ESC[?25h (curseur visible)
s_exit: .word 27, 0x5B, 0x30, 0x6D,  27, 0x5B, 0x32, 0x4A,  27, 0x5B, 0x48
        .word 27, 0x5B, 0x3F, 0x32, 0x35, 0x68, 0
; 8 sommets du cube (x, y, z), de -64 à +64 : le cube de l'original (-1..1) x 64
verts:  .word -64, -64, -64
        .word  64, -64, -64
        .word  64,  64, -64
        .word -64,  64, -64
        .word -64, -64,  64
        .word  64, -64,  64
        .word  64,  64,  64
        .word -64,  64,  64
; 12 arêtes (numéros de sommets), comme l'original
edges:  .word 0, 1,  1, 2,  2, 3,  3, 0
        .word 4, 5,  5, 6,  6, 7,  7, 4
        .word 0, 4,  1, 5,  2, 6,  3, 7
; sinus en Q8 : sint[i] = round(256 . sin(2.pi.i / 256))
sint:
        .word 0, 6, 13, 19, 25, 31, 38, 44
        .word 50, 56, 62, 68, 74, 80, 86, 92
        .word 98, 104, 109, 115, 121, 126, 132, 137
        .word 142, 147, 152, 157, 162, 167, 172, 177
        .word 181, 185, 190, 194, 198, 202, 206, 209
        .word 213, 216, 220, 223, 226, 229, 231, 234
        .word 237, 239, 241, 243, 245, 247, 248, 250
        .word 251, 252, 253, 254, 255, 255, 256, 256
        .word 256, 256, 256, 255, 255, 254, 253, 252
        .word 251, 250, 248, 247, 245, 243, 241, 239
        .word 237, 234, 231, 229, 226, 223, 220, 216
        .word 213, 209, 206, 202, 198, 194, 190, 185
        .word 181, 177, 172, 167, 162, 157, 152, 147
        .word 142, 137, 132, 126, 121, 115, 109, 104
        .word 98, 92, 86, 80, 74, 68, 62, 56
        .word 50, 44, 38, 31, 25, 19, 13, 6
        .word 0, -6, -13, -19, -25, -31, -38, -44
        .word -50, -56, -62, -68, -74, -80, -86, -92
        .word -98, -104, -109, -115, -121, -126, -132, -137
        .word -142, -147, -152, -157, -162, -167, -172, -177
        .word -181, -185, -190, -194, -198, -202, -206, -209
        .word -213, -216, -220, -223, -226, -229, -231, -234
        .word -237, -239, -241, -243, -245, -247, -248, -250
        .word -251, -252, -253, -254, -255, -255, -256, -256
        .word -256, -256, -256, -255, -255, -254, -253, -252
        .word -251, -250, -248, -247, -245, -243, -241, -239
        .word -237, -234, -231, -229, -226, -223, -220, -216
        .word -213, -209, -206, -202, -198, -194, -190, -185
        .word -181, -177, -172, -167, -162, -157, -152, -147
        .word -142, -137, -132, -126, -121, -115, -109, -104
        .word -98, -92, -86, -80, -74, -68, -62, -56
        .word -50, -44, -38, -31, -25, -19, -13, -6
; rtab[z' - 96] = round(60 x 256 / z'), z' de 96 à 352
rtab:
        .word 160, 158, 157, 155, 154, 152, 151, 149
        .word 148, 146, 145, 144, 142, 141, 140, 138
        .word 137, 136, 135, 134, 132, 131, 130, 129
        .word 128, 127, 126, 125, 124, 123, 122, 121
        .word 120, 119, 118, 117, 116, 115, 115, 114
        .word 113, 112, 111, 111, 110, 109, 108, 107
        .word 107, 106, 105, 104, 104, 103, 102, 102
        .word 101, 100, 100, 99, 98, 98, 97, 97
        .word 96, 95, 95, 94, 94, 93, 93, 92
        .word 91, 91, 90, 90, 89, 89, 88, 88
        .word 87, 87, 86, 86, 85, 85, 84, 84
        .word 83, 83, 83, 82, 82, 81, 81, 80
        .word 80, 80, 79, 79, 78, 78, 78, 77
        .word 77, 76, 76, 76, 75, 75, 75, 74
        .word 74, 73, 73, 73, 72, 72, 72, 71
        .word 71, 71, 70, 70, 70, 70, 69, 69
        .word 69, 68, 68, 68, 67, 67, 67, 66
        .word 66, 66, 66, 65, 65, 65, 65, 64
        .word 64, 64, 63, 63, 63, 63, 62, 62
        .word 62, 62, 61, 61, 61, 61, 60, 60
        .word 60, 60, 60, 59, 59, 59, 59, 58
        .word 58, 58, 58, 58, 57, 57, 57, 57
        .word 56, 56, 56, 56, 56, 55, 55, 55
        .word 55, 55, 54, 54, 54, 54, 54, 54
        .word 53, 53, 53, 53, 53, 52, 52, 52
        .word 52, 52, 52, 51, 51, 51, 51, 51
        .word 51, 50, 50, 50, 50, 50, 50, 49
        .word 49, 49, 49, 49, 49, 48, 48, 48
        .word 48, 48, 48, 48, 47, 47, 47, 47
        .word 47, 47, 47, 46, 46, 46, 46, 46
        .word 46, 46, 45, 45, 45, 45, 45, 45
        .word 45, 45, 44, 44, 44, 44, 44, 44
        .word 44

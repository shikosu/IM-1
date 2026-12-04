; =============================================================================
;  cube_mv.asm — cube filaire à 3 axes, piloté au clavier, sur l'écran HDMI ET le terminal série de l'IM-1
;
;  Port de « cube_mv.asm » (x86-64 Linux : flottants, fsincos, read/ioctl/fcntl sur /dev/tty, image RGB sur stdout).
;  Mêmes idées que exemples/cube.asm (virgule fixe, table de sinus, multiplication par décalages, 1/z en table, tracé
;  Bresenham avec - | / \\, tampon + recopie des seules cases modifiées, terminal ANSI en tâche de fond), et en plus :
;    - rotation sur les 3 axes, appliquée dans l'ordre Z -> Y -> X comme l'original
;    - angles et vitesses sur 16 bits : 65536 = un tour (l'angle déborde tout seul : « modulo un tour » gratuit)
;    - friction : à chaque image la vitesse est multipliée par 0,98 (v - v/64 - v/256) ; arrêt sous 16
;    - pas de /dev/tty ni de termios : le clavier USB (événements du moniteur : une touche = un code HID) et l'UART
;      (octets du terminal, flèches = ESC [ A..D) se lisent directement
;
;  Touches (clavier USB AZERTY ou terminal) :
;      flèches haut / bas     vitesse autour de X  + / -
;      flèches droite / gauche vitesse autour de Y  + / -
;      w / s  (ou PgUp / PgDn) vitesse autour de Z  + / -
;      espace                 arrête les rotations        r   remet tout à zéro (angles et vitesses)
;      q, Échap ou Entrée     quitte et rend la main au moniteur
;  Lancement : « run cube_mv.imx » (carte FAT32) ou  python3 outils/im1send.py exemples/cube_mv.asm [--sd CUBE_MV.IMX]
;  Terminal série : voir « pump » (même principe que cube.asm : cliché + cases modifiées pendant l'attente d'image).
;
;  Ce fichier est GÉNÉRÉ par outils/gen_cube.py à partir de outils/cube_mv_template.asm.
; =============================================================================
.org 0x1000

.equ VB,      0x3020          ; variables (R4 pointe dessus ; décalages -32..31 : 64 variables)
.equ PROJ,    0x3040          ; coordonnées écran des 8 sommets : (x, y) x 8 = 16 mots
.equ BUFB,    0x3100          ; tampon d'image : 80 x 30 cases
.equ BUFEND,  0x3A60          ; BUFB + 2400
.equ CLREND,  0x3A10          ; BUFB + 2320 : les 29 premières lignes sont effacées à chaque image, la 30e (aide) jamais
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
.equ FRAME,   40              ; durée d'une image en ms (25 images/s)
.equ ZOFF,    224          ; distance de la caméra (3,5 x 64 ; z' = z + ZOFF va de 113 à 335 : la grande diagonale du cube fait 111)
.equ COLOR,   0x0A00          ; vert clair sur fond noir
.equ INC,     120             ; pas de vitesse par touche (l'original : 0,005 rad/image ; ici 65536 = 2.pi)
.equ SPMAX,   4000            ; vitesse maximale (en 1/65536 de tour par image)
.equ SPY0,    500             ; vitesse initiale autour de Y (l'original : 0,02 rad/image)

; ---- variables (décalages par rapport à R4 ; certains sont négatifs) ----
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
.equ VX,   19                 ; sommet courant (pendant les rotations)
.equ VY,   20
.equ VZ,   21
.equ CURC, 24                 ; état du curseur matériel avant le programme
.equ LAST, 25                 ; heure du début de l'image
.equ SI,   26                 ; terminal : indice de la prochaine case à examiner (2399 ou plus = cliché fini)
.equ LP,   27                 ; terminal : case où se trouve son curseur (0xFFFF = inconnue)
.equ LR,   28                 ; terminal : ligne de la dernière case écrite
.equ UI,   29                 ; terminal : case en cours d'envoi
.equ UR,   30                 ; ... sa ligne
.equ UC,   31                 ; ... sa colonne
.equ AXB,  -9                 ; angles : AXB+0 = X, +1 = Y, +2 = Z  (65536 = un tour)
.equ SPB,  -6                 ; vitesses : SPB+0 = X, +1 = Y, +2 = Z
.equ QUIT, -10                ; 1 = quitter
.equ TRB,  -22                ; cos / sin : TRB+0,1 = cos X, sin X ; +2,3 = Y ; +4,5 = Z
.equ KCX,  -22
.equ KSX,  -21
.equ KCY,  -20
.equ KSY,  -19
.equ KCZ,  -18
.equ KSZ,  -17

start:  PUSH R7
        LI   R4, VB
        LI   R2, CURCTL       ; curseur matériel éteint pendant le programme
        LW   R1, 0(R2)
        SW   R1, CURC(R4)
        SW   R0, 0(R2)
        LI   R1, VB-22        ; angles, vitesses, drapeaux : tout à zéro
        LLI  R2, 22
st_z:   SW   R0, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, -1
        BNE  st_z
        LI   R1, SPY0
        SW   R1, SPB+1(R4)    ; la rotation de départ : autour de Y
        LI   R1, VRAM         ; écran vide
        LI   R2, VRAM+2400
        LI   R3, 0x0F20
cl_scr: SW   R3, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  cl_scr
        LI   R1, CLREND       ; ligne d'aide (la 30e) : écrite une fois dans le tampon
        LI   R2, BUFEND
        LI   R3, 0x0F20
cl_hlp: SW   R3, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  cl_hlp
        LI   R1, help
        LI   R2, CLREND
cp_hlp: LW   R3, 0(R1)
        TST  R3
        BEQ  cp_end
        LI   R5, 0x0F00
        OR   R3, R3, R5
        SW   R3, 0(R2)
        ADDI R1, R1, 1
        ADDI R2, R2, 1
        J    cp_hlp
cp_end: LI   R1, SHAD         ; le terminal est supposé vide : ce qu'il affiche = des espaces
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
        LI   R2, KBD_ST       ; vide ce qui attend (la fin de « run cube_mv.imx » tapée au clavier)
        LW   R1, 1(R2)
        LI   R2, UART_ST
        LW   R1, 1(R2)
        LI   R2, TIMER
        LW   R1, 0(R2)
        SW   R1, LAST(R4)

; ---------------------------------------------------------------- une image
frame:  CALL clrbuf
        CALL update           ; angles, vitesses, sinus / cosinus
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
        CALL keys             ; touches : USB et terminal
        CALL waitf            ; attend la fin de l'image (le temps libre sert au terminal)
        LW   R1, QUIT(R4)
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

; update : pour chaque axe (X, Y, Z) : angle += vitesse ; cos / sin de l'angle ; friction sur la vitesse
update: SW   R0, T1(R4)
up_lp:  LW   R1, T1(R4)
        ADD  R2, R4, R1       ; R2 = R4 + i
        LW   R3, SPB(R2)
        LW   R5, AXB(R2)
        ADD  R5, R5, R3
        SW   R5, AXB(R2)      ; angle += vitesse (déborde à 65536 = un tour : c'est voulu)
        LLI  R3, 8
        SRL  R5, R5, R3       ; indice dans la table : 0 à 255
        ADD  R1, R1, R1
        ADD  R2, R4, R1       ; R2 = R4 + 2i : la place du cos / sin de cet axe
        LI   R3, sint
        ADD  R3, R3, R5
        LW   R3, 0(R3)
        SW   R3, TRB+1(R2)    ; sin
        LLI  R3, 64           ; cos(a) = sin(a + un quart de tour)
        ADD  R5, R5, R3
        LLI  R3, 255
        AND  R5, R5, R3
        LI   R3, sint
        ADD  R3, R3, R5
        LW   R3, 0(R3)
        SW   R3, TRB(R2)      ; cos
        LW   R1, T1(R4)       ; friction : v - v/64 - v/256 (= 0,98 v), et 0 sous 16
        ADD  R2, R4, R1
        LW   R3, SPB(R2)
        ADDI R1, R3, 16
        BLTUI R1, 32, R5, up_z
        LLI  R5, 6
        SRA  R1, R3, R5
        LLI  R5, 8
        SRA  R5, R3, R5
        ADD  R1, R1, R5
        SUB  R3, R3, R1
        J    up_w
up_z:   MOV  R3, R0
up_w:   SW   R3, SPB(R2)
        LW   R1, T1(R4)
        ADDI R1, R1, 1
        SW   R1, T1(R4)
        ADDI R1, R1, -3
        BNE  up_lp
        RET

; vertex : sommet n° VI → rotations Z puis Y puis X, projection → PROJ[VI]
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
        ; rotation autour de Z : x' = x.cos - y.sin   y' = x.sin + y.cos
        LW   R1, VX(R4)
        LW   R2, KCZ(R4)
        CALL mul
        SW   R1, T1(R4)
        LW   R1, VY(R4)
        LW   R2, KSZ(R4)
        CALL mul
        LW   R2, T1(R4)
        SUB  R2, R2, R1
        LLI  R1, 8
        SRA  R2, R2, R1
        SW   R2, T2(R4)       ; nouveau X
        LW   R1, VX(R4)
        LW   R2, KSZ(R4)
        CALL mul
        SW   R1, T1(R4)
        LW   R1, VY(R4)
        LW   R2, KCZ(R4)
        CALL mul
        LW   R2, T1(R4)
        ADD  R2, R2, R1
        LLI  R1, 8
        SRA  R2, R2, R1
        SW   R2, VY(R4)      ; nouveau Y
        LW   R1, T2(R4)
        SW   R1, VX(R4)
        ; rotation autour de Y : x' = x.cos - z.sin   z' = x.sin + z.cos
        LW   R1, VX(R4)
        LW   R2, KCY(R4)
        CALL mul
        SW   R1, T1(R4)
        LW   R1, VZ(R4)
        LW   R2, KSY(R4)
        CALL mul
        LW   R2, T1(R4)
        SUB  R2, R2, R1
        LLI  R1, 8
        SRA  R2, R2, R1
        SW   R2, T2(R4)       ; nouveau X
        LW   R1, VX(R4)
        LW   R2, KSY(R4)
        CALL mul
        SW   R1, T1(R4)
        LW   R1, VZ(R4)
        LW   R2, KCY(R4)
        CALL mul
        LW   R2, T1(R4)
        ADD  R2, R2, R1
        LLI  R1, 8
        SRA  R2, R2, R1
        SW   R2, VZ(R4)      ; nouveau Z
        LW   R1, T2(R4)
        SW   R1, VX(R4)
        ; rotation autour de X : y' = y.cos - z.sin   z' = y.sin + z.cos
        LW   R1, VY(R4)
        LW   R2, KCX(R4)
        CALL mul
        SW   R1, T1(R4)
        LW   R1, VZ(R4)
        LW   R2, KSX(R4)
        CALL mul
        LW   R2, T1(R4)
        SUB  R2, R2, R1
        LLI  R1, 8
        SRA  R2, R2, R1
        SW   R2, T2(R4)       ; nouveau Y
        LW   R1, VY(R4)
        LW   R2, KSX(R4)
        CALL mul
        SW   R1, T1(R4)
        LW   R1, VZ(R4)
        LW   R2, KCX(R4)
        CALL mul
        LW   R2, T1(R4)
        ADD  R2, R2, R1
        LLI  R1, 8
        SRA  R2, R2, R1
        SW   R2, VZ(R4)      ; nouveau Z
        LW   R1, T2(R4)
        SW   R1, VY(R4)
        ; projection : r = rtab[z' - 96] = 60 x 256 / z'   avec z' = z + ZOFF (indice borné à 0..256)
        LW   R1, VZ(R4)
        LLI  R2, ZOFF
        ADD  R1, R1, R2
        LLI  R2, 96
        SUB  R1, R1, R2
        LI   R5, 257
        CMP  R1, R5
        BLTU vx_ok
        TST  R1
        BLT  vx_lo
        LI   R1, 256
        J    vx_ok
vx_lo:  MOV  R1, R0
vx_ok:  LI   R2, rtab
        ADD  R2, R2, R1
        LW   R1, 0(R2)
        SW   R1, T3(R4)       ; T3 = r
        LW   R1, VX(R4)       ; x écran = 40 + x . r / 256
        LW   R2, T3(R4)
        CALL mul
        LLI  R2, 8
        SRA  R1, R1, R2
        LLI  R2, 40
        ADD  R1, R1, R2
        SW   R1, T1(R4)
        LW   R1, VY(R4)       ; y écran = 15 + y . r / 512  (une case est 2 fois plus haute que large)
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

; plot : écrit CH dans la case (X0,Y0) du tampon, si elle est dans l'écran (80 x 29)
plot:   LW   R1, X0(R4)
        LLI  R2, 80
        CMP  R1, R2
        BGEU pl_r             ; (négatif = très grand en non signé : refusé aussi)
        LW   R2, Y0(R4)
        LLI  R3, 29           ; la 30e ligne est réservée à l'aide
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
        LI   R2, CLREND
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

; ---------------------------------------------------------------- clavier
; po : attend un octet de l'UART pendant 10 ms au plus → R1 = octet ou 0xFFFF
po:     LI   R2, TIMER
        LW   R5, 0(R2)
po_lp:  LI   R2, UART_ST
        LW   R3, 0(R2)
        ADDI R1, R0, 1
        AND  R3, R3, R1
        BEQ  po_nx
        LW   R1, 1(R2)
        RET
po_nx:  LI   R2, TIMER
        LW   R3, 0(R2)
        SUB  R3, R3, R5
        BLTUI R3, 10, R1, po_lp
        ADDI R1, R0, -1
        RET

; lookup : R1 = touche, R2 = table de couples (touche, action) terminée par 0 → R1 = action (0 = inconnue)
lookup: LW   R3, 0(R2)
        TST  R3
        BEQ  lk_no
        CMP  R3, R1
        BEQ  lk_ye
        ADDI R2, R2, 2
        J    lookup
lk_ye:  LW   R1, 1(R2)
        RET
lk_no:  MOV  R1, R0
        RET

; act : applique l'action R1  (1/2 = X + / -, 3/4 = Y + / -, 5/6 = Z + / -, 7 = tout à zéro, 8 = arrêt, 9 = quitter)
act:    BGEUI R1, 7, R2, ac_sp
        ADDI R1, R1, -1
        LLI  R3, 1
        SRL  R2, R1, R3       ; axe : 0, 1 ou 2
        AND  R1, R1, R3       ; 0 = vitesse +, 1 = vitesse -
        ADD  R2, R2, R4
        LW   R5, SPB(R2)
        LLI  R3, INC
        TST  R1
        BEQ  ac_pl
        SUB  R3, R0, R3
ac_pl:  ADD  R5, R5, R3
        LI   R3, SPMAX        ; vitesse bornée à +/- SPMAX
        CMP  R5, R3
        BLT  ac_lo
        MOV  R5, R3
ac_lo:  SUB  R3, R0, R3
        CMP  R5, R3
        BGT  ac_st
        MOV  R5, R3
ac_st:  SW   R5, SPB(R2)
        RET
ac_sp:  BEQI R1, 9, R2, ac_q
        LLI  R2, 3            ; 8 : vitesses à zéro
        BEQI R1, 8, R3, ac_zs
        LLI  R2, 6            ; 7 : angles et vitesses à zéro
ac_zs:  ADDI R1, R4, -3       ; fin des vitesses (VB+SPB+3)
ac_zl:  ADDI R1, R1, -1
        SW   R0, 0(R1)
        ADDI R2, R2, -1
        BNE  ac_zl
        RET
ac_q:   ADDI R1, R0, 1
        SW   R1, QUIT(R4)
        RET

; keys : traite toutes les touches en attente (clavier USB : code HID ; terminal : octets, flèches = ESC [ A..D)
keys:   PUSH R7
kb_lp:  LI   R2, UART_ST
        LW   R1, 0(R2)
        LLI  R3, 1
        AND  R1, R1, R3
        BEQ  kb_hid
        LW   R1, 1(R2)
        LLI  R2, 255
        AND  R1, R1, R2
        BEQI R1, 27, R2, kb_esc
        LI   R2, utab
        CALL lookup
        TST  R1
        BEQ  kb_lp
        CALL act
        J    kb_lp
kb_esc: CALL po               ; Échap seul = quitter ; ESC [ A..D = flèche
        BEQI R1, 0xFFFF, R2, kb_q
        BNEI R1, 0x5B, R2, kb_lp
        CALL po
        BLTUI R1, 0x41, R2, kb_lp
        BGEUI R1, 0x45, R2, kb_lp
        LLI  R2, 0x40
        SUB  R1, R1, R2       ; A, B, C, D → actions 1 à 4
        CALL act
        J    kb_lp
kb_q:   LLI  R1, 9
        CALL act
        J    kb_lp
kb_hid: LI   R2, KBD_ST
        LW   R1, 0(R2)
        LLI  R3, 1
        AND  R1, R1, R3
        BEQ  kb_dn
        LW   R1, 1(R2)        ; {modificateurs, code HID} : un événement par touche enfoncée
        LLI  R2, 255
        AND  R1, R1, R2
        LI   R2, htab
        CALL lookup
        TST  R1
        BEQ  kb_lp
        CALL act
        J    kb_lp
kb_dn:  POP  R7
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
; touches du terminal (octet → action) : w s = Z, r = tout à zéro, espace = arrêt, q ou Entrée = quitter
utab:   .word 0x77, 5,  0x57, 5,  0x73, 6,  0x53, 6,  0x72, 7,  0x52, 7,  0x20, 8,  0x71, 9,  0x51, 9,  13, 9,  0
; touches du clavier USB (code HID → action) : flèches, w s r q (positions AZERTY), PgUp PgDn, espace, Échap
htab:   .word 0x52, 1,  0x51, 2,  0x4F, 3,  0x50, 4,  0x1D, 5,  0x16, 6,  0x4B, 5,  0x4E, 6
        .word 0x15, 7,  0x2C, 8,  0x04, 9,  0x29, 9,  0
help:   .string "fleches: X/Y   w/s: Z   espace: stop   r: raz   q ou Echap: quitter"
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

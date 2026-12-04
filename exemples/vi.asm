; =============================================================================
;  vi.asm — éditeur de texte « façon vim » pour l'IM-1  (programme .IMX, chargé à 0x1000)
;
;  Lancement depuis le moniteur :   RUN VI.IMX notes.txt
;  Le fichier est lu / écrit sur la carte FAT32 par l'API du moniteur (jump table 0x15).
;  L'écran est dessiné à la fois sur HDMI (VRAM) et sur le terminal série (séquences ANSI).
;
;  Modes : NORMAL (au départ), INSERTION (i a o …), COMMANDE (:).
;  NORMAL : h j k l (ou flèches du terminal)  0  $  w  b  gg  G  (nombre devant : 5j  3x  12G)
;           x  D  dd  yy  p  P  r<c>  o  O  i  a  I  A  :
;  COMMANDES : :w  :w nom  :q  :q!  :wq  :x
;
;  Organisation de la mémoire :
;     0x1000-0x1FFF  ce programme              0x2000  variables (R4 pointe dessus en permanence)
;     0x2040  nom du fichier                   0x2060  ligne de commande      0x20B0  presse-papiers (yy, dd)
;     0x21B0  ligne d'état                     0x2200  message                0x2300-0x7AFF  le texte
;  Le texte est un simple tableau de caractères (1 par mot), toujours terminé par un LF (10).
;  Insérer ou supprimer = décaler la fin du tableau ; le curseur est un indice dans ce tableau.
;
;  Conventions : R4 = adresse des variables (jamais modifié). R1, R2, R3, R5 sont des registres de travail
;  que tous les sous-programmes peuvent détruire : ce qui doit survivre à un appel est rangé dans une variable.
; =============================================================================
.org 0x1000

.equ VB,      0x2000
.equ NAMEB,   0x2040
.equ CMDB,    0x2060
.equ YANK,    0x20B0
.equ STAT,    0x21B0
.equ MSGB,    0x2200
.equ TEXT,    0x2300
.equ TEXTEND, 0x7AF0          ; limite haute (exclue) donnée à l'API de lecture
.equ MAXLEN,  22500

.equ VRAM,    0x8000
.equ BUF,     0x0F10          ; ligne tapée au moniteur : « run vi.imx nom »
.equ VARS,    0x0F00          ; variables du moniteur (curseur d'écran)
.equ CURPOS,  0xF010
.equ TIMER,   0xF020
.equ UARTST,  0xF040

; ---- variables (décalages par rapport à R4) ----
.equ CUR,   0                 ; indice du curseur dans le texte
.equ LEN,   1                 ; nombre de caractères du texte
.equ TOP,   2                 ; indice du début de la ligne affichée en haut
.equ LEFT,  3                 ; colonne la plus à gauche affichée
.equ GOAL,  4                 ; colonne souhaitée pour j / k
.equ MODE,  5                 ; 0 normal, 1 insertion, 2 commande
.equ CNT,   6                 ; nombre tapé avant une commande (0 = aucun)
.equ PEND,  7                 ; première touche d'une commande à deux touches (d y g r)
.equ DIRTY, 8                 ; 1 = modifié depuis la dernière sauvegarde
.equ YLEN,  9                 ; longueur du presse-papiers
.equ SGR,   10                ; terminal : 1 = vidéo inverse active
.equ LPOS,  11                ; terminal : case où se trouve le curseur après la dernière écriture (0xFFFF = inconnue)
.equ CLEN,  12                ; longueur de la ligne de commande
.equ MSGP,  13                ; adresse du message à afficher (0 = aucun)
.equ ROW,   14                ; ligne d'écran du curseur
.equ COLN,  15                ; colonne du curseur dans la ligne de texte
.equ T1,    16                ; temporaires
.equ T2,    17
.equ T3,    18
.equ QUIT,  19
.equ STP,   20                ; pointeur d'écriture (op_ch)
.equ STE,   21                ; fin de la zone d'écriture
.equ RO,    22                ; 1 = lecture seule (le fichier n'a pas pu être lu)
.equ LNS,   23                ; dessin : début de la ligne de texte en cours
.equ LNE,   24                ;          fin de cette ligne
.equ RBASE, 25                ;          indice de la 1re case de la ligne d'écran
.equ RIDX,  26                ;          numéro de ligne d'écran
.equ CC,    27                ;          colonne d'écran
.equ UR,    28                ; terminal : ligne / colonne (à partir de 1)
.equ UC,    29
.equ UT,    30
.equ T4,    31

; =============================================================================
;  Point d'entrée
; =============================================================================
start:  PUSH R7
        LI   R4, VB
        CALL init
        CALL mainloop
        CALL shutdown
        POP  R7
        RET                   ; retour au moniteur

; =============================================================================
;  1. Le tableau de texte
; =============================================================================
gt:     LI   R2, TEXT         ; R1 = indice → R1 = caractère
        ADD  R2, R2, R1
        LW   R1, 0(R2)
        RET

pt:     LI   R3, TEXT         ; TEXT[R1] ← R2
        ADD  R3, R3, R1
        SW   R2, 0(R3)
        RET

; lstart : R1 = indice → R1 = début de la ligne qui contient cet indice
lstart: PUSH R7
        MOV  R5, R1
ls_lp:  TST  R5
        BEQ  ls_dn
        ADDI R1, R5, -1
        CALL gt
        BEQI R1, 10, R2, ls_dn
        ADDI R5, R5, -1
        J    ls_lp
ls_dn:  MOV  R1, R5
        POP  R7
        RET

; lend : R1 = indice → R1 = indice du LF qui termine la ligne (ou LEN)
lend:   PUSH R7
        MOV  R5, R1
le_lp:  LW   R1, LEN(R4)
        CMP  R5, R1
        BGEU le_dn
        MOV  R1, R5
        CALL gt
        BEQI R1, 10, R2, le_dn
        ADDI R5, R5, 1
        J    le_lp
le_dn:  MOV  R1, R5
        POP  R7
        RET

; cntlf : compte les LF dans [R1, R2) → R1
cntlf:  LI   R3, TEXT
        ADD  R1, R1, R3
        ADD  R2, R2, R3
        MOV  R5, R0
cn_lp:  CMP  R1, R2
        BGEU cn_dn
        LW   R3, 0(R1)
        ADDI R3, R3, -10
        BNE  cn_s
        ADDI R5, R5, 1
cn_s:   ADDI R1, R1, 1
        J    cn_lp
cn_dn:  MOV  R1, R5
        RET

; shup : ouvre un trou de R2 caractères à l'indice R1 (décale la fin vers le haut) ; LEN += R2
shup:   LW   R3, LEN(R4)
        ADD  R5, R3, R2
        SW   R5, LEN(R4)
        LI   R5, TEXT
        ADD  R1, R1, R5       ; limite basse
        ADD  R3, R3, R5       ; source = fin de l'ancien texte
        ADD  R2, R3, R2       ; destination = source + n
su_lp:  CMP  R3, R1
        BEQ  su_dn
        ADDI R3, R3, -1
        ADDI R2, R2, -1
        LW   R5, 0(R3)
        SW   R5, 0(R2)
        J    su_lp
su_dn:  RET

; shdn : supprime R2 caractères à partir de l'indice R1 (décale la fin vers le bas) ; LEN -= R2
shdn:   LW   R3, LEN(R4)
        SUB  R5, R3, R2
        SW   R5, LEN(R4)
        LI   R5, TEXT
        ADD  R3, R3, R5       ; fin de l'ancien texte
        ADD  R1, R1, R5       ; destination
        ADD  R2, R1, R2       ; source = destination + n
sd_lp:  CMP  R2, R3
        BEQ  sd_dn
        LW   R5, 0(R2)
        SW   R5, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, 1
        J    sd_lp
sd_dn:  RET

; ins1 : insère le caractère R2 à l'indice R1 → R1 = 0 si fait, 1 si le texte est plein
ins1:   PUSH R7
        LW   R3, LEN(R4)
        LI   R5, MAXLEN
        CMP  R3, R5
        BGEU in_full
        SW   R2, T4(R4)
        PUSH R1
        ADDI R2, R0, 1
        CALL shup
        POP  R1
        LW   R2, T4(R4)
        CALL pt
        ADDI R1, R0, 1
        SW   R1, DIRTY(R4)
        MOV  R1, R0
        POP  R7
        RET
in_full:
        LI   R1, m_full
        SW   R1, MSGP(R4)
        ADDI R1, R0, 1
        POP  R7
        RET

; delr : supprime R2 caractères à partir de l'indice R1
delr:   PUSH R7
        CALL shdn
        ADDI R1, R0, 1
        SW   R1, DIRTY(R4)
        POP  R7
        RET

; =============================================================================
;  2. Déplacements
; =============================================================================
; fixcur : en mode normal, le curseur ne reste pas sur le LF final d'une ligne non vide
fixcur: PUSH R7
        LW   R1, CUR(R4)
        LW   R2, LEN(R4)
        CMP  R1, R2
        BLTU fx_in
        ADDI R1, R2, -1
        SW   R1, CUR(R4)
fx_in:  LW   R1, CUR(R4)
        CALL gt
        BNEI R1, 10, R2, fx_ok
        LW   R1, CUR(R4)
        CALL lstart
        LW   R2, CUR(R4)
        CMP  R2, R1
        BEQ  fx_ok
        ADDI R2, R2, -1
        SW   R2, CUR(R4)
fx_ok:  POP  R7
        RET

; setgoal : GOAL ← colonne actuelle
setgoal:
        PUSH R7
        LW   R1, CUR(R4)
        CALL lstart
        LW   R2, CUR(R4)
        SUB  R2, R2, R1
        SW   R2, GOAL(R4)
        POP  R7
        RET

; setcol : R1 = début de ligne, R2 = longueur → CUR = début + min(GOAL, dernier caractère)
setcol: LW   R3, MODE(R4)
        ADDI R3, R3, -1
        BEQ  sc_m             ; en insertion le curseur peut se placer après le dernier caractère
        TST  R2
        BEQ  sc_m
        ADDI R2, R2, -1
sc_m:   LW   R3, GOAL(R4)
        CMP  R3, R2
        BLTU sc_g
        MOV  R3, R2
sc_g:   ADD  R1, R1, R3
        SW   R1, CUR(R4)
        RET

mv_h:   PUSH R7
        LW   R1, CUR(R4)
        CALL lstart
        LW   R2, CUR(R4)
        CMP  R2, R1
        BEQ  mh_dn
        ADDI R2, R2, -1
        SW   R2, CUR(R4)
mh_dn:  CALL setgoal
        POP  R7
        RET

mv_l:   PUSH R7
        LW   R1, CUR(R4)
        CALL lend
        LW   R2, CUR(R4)
        LW   R3, MODE(R4)
        TST  R3
        BNE  ml_i
        ADDI R2, R2, 1        ; normal : il faut CUR + 1 < fin de ligne
ml_i:   CMP  R2, R1
        BGEU ml_dn
        LW   R2, CUR(R4)
        ADDI R2, R2, 1
        SW   R2, CUR(R4)
ml_dn:  CALL setgoal
        POP  R7
        RET

mv_j:   PUSH R7
        LW   R1, CUR(R4)
        CALL lend
        ADDI R1, R1, 1        ; début de la ligne suivante
        LW   R2, LEN(R4)
        CMP  R1, R2
        BGEU mj_dn            ; dernière ligne
        SW   R1, T1(R4)
        CALL lend
        LW   R2, T1(R4)
        SUB  R2, R1, R2       ; longueur de cette ligne
        LW   R1, T1(R4)
        CALL setcol
mj_dn:  POP  R7
        RET

mv_k:   PUSH R7
        LW   R1, CUR(R4)
        CALL lstart
        TST  R1
        BEQ  mk_dn            ; première ligne
        ADDI R1, R1, -1       ; LF de la ligne précédente
        SW   R1, T2(R4)
        CALL lstart
        SW   R1, T1(R4)
        LW   R2, T2(R4)
        SUB  R2, R2, R1
        CALL setcol
mk_dn:  POP  R7
        RET

mv_0:   PUSH R7
        LW   R1, CUR(R4)
        CALL lstart
        SW   R1, CUR(R4)
        SW   R0, GOAL(R4)
        POP  R7
        RET

mv_dollar:
        PUSH R7
        LW   R1, CUR(R4)
        CALL lstart
        SW   R1, T1(R4)
        LW   R1, CUR(R4)
        CALL lend
        LW   R2, T1(R4)
        CMP  R1, R2
        BEQ  md_e
        ADDI R1, R1, -1
md_e:   SW   R1, CUR(R4)
        LI   R1, 0x3FFF       ; « fin de ligne » collant pour j et k
        SW   R1, GOAL(R4)
        POP  R7
        RET

mv_gg:  PUSH R7
        SW   R0, CUR(R4)
        CALL setgoal
        POP  R7
        RET

; G : dernière ligne, ou ligne n° CNT si un nombre a été tapé
mv_G:   PUSH R7
        LW   R2, CNT(R4)
        TST  R2
        BNE  mg_n
        LW   R1, LEN(R4)
        ADDI R1, R1, -1
        CALL lstart
        J    mg_set
mg_n:   SW   R2, T3(R4)
        MOV  R1, R0
mg_lp:  LW   R2, T3(R4)
        ADDI R2, R2, -1
        BEQ  mg_set
        SW   R2, T3(R4)
        SW   R1, T2(R4)
        CALL lend
        ADDI R1, R1, 1
        LW   R2, LEN(R4)
        CMP  R1, R2
        BLTU mg_lp
        LW   R1, T2(R4)       ; moins de lignes que demandé : dernière ligne
mg_set: SW   R1, CUR(R4)
        CALL fixcur
        CALL setgoal
        POP  R7
        RET

; cls : classe d'un caractère : 0 blanc, 1 mot (lettre, chiffre, _), 2 ponctuation
cls:    LLI  R2, 33
        CMP  R1, R2
        BGEU c1
        MOV  R1, R0
        RET
c1:     BGEUI R1, 128, R2, c_w
        BLTUI R1, 48, R2, c_o
        BLTUI R1, 58, R2, c_w
        BLTUI R1, 65, R2, c_o
        BLTUI R1, 91, R2, c_w
        BEQI R1, 95, R2, c_w
        BLTUI R1, 97, R2, c_o
        BLTUI R1, 123, R2, c_w
c_o:    ADDI R1, R0, 2
        RET
c_w:    ADDI R1, R0, 1
        RET

mv_w:   PUSH R7
        LW   R1, CUR(R4)
        SW   R1, T1(R4)
        CALL gt
        CALL cls
        SW   R1, T2(R4)
        TST  R1
        BEQ  mw_b
mw_a:   LW   R1, T1(R4)
        LW   R2, LEN(R4)
        ADDI R2, R2, -1
        CMP  R1, R2
        BGEU mw_b
        CALL gt
        CALL cls
        LW   R2, T2(R4)
        CMP  R1, R2
        BNE  mw_b
        LW   R1, T1(R4)
        ADDI R1, R1, 1
        SW   R1, T1(R4)
        J    mw_a
mw_b:   LW   R1, T1(R4)
        LW   R2, LEN(R4)
        ADDI R2, R2, -1
        CMP  R1, R2
        BGEU mw_e
        CALL gt
        CALL cls
        TST  R1
        BNE  mw_e
        LW   R1, T1(R4)
        ADDI R1, R1, 1
        SW   R1, T1(R4)
        J    mw_b
mw_e:   LW   R1, T1(R4)
        SW   R1, CUR(R4)
        CALL fixcur
        CALL setgoal
        POP  R7
        RET

mv_b:   PUSH R7
        LW   R1, CUR(R4)
        TST  R1
        BEQ  mb_e
        ADDI R1, R1, -1
        SW   R1, T1(R4)
mb_a:   LW   R1, T1(R4)
        TST  R1
        BEQ  mb_c
        CALL gt
        CALL cls
        TST  R1
        BNE  mb_c
        LW   R1, T1(R4)
        ADDI R1, R1, -1
        SW   R1, T1(R4)
        J    mb_a
mb_c:   LW   R1, T1(R4)
        CALL gt
        CALL cls
        SW   R1, T2(R4)
mb_d:   LW   R1, T1(R4)
        TST  R1
        BEQ  mb_f
        ADDI R1, R1, -1
        CALL gt
        CALL cls
        LW   R2, T2(R4)
        CMP  R1, R2
        BNE  mb_f
        LW   R1, T1(R4)
        ADDI R1, R1, -1
        SW   R1, T1(R4)
        J    mb_d
mb_f:   LW   R1, T1(R4)
        SW   R1, CUR(R4)
mb_e:   CALL fixcur
        CALL setgoal
        POP  R7
        RET

; =============================================================================
;  3. Modifications du texte (mode normal)
; =============================================================================
do_x:   PUSH R7
        LW   R1, CUR(R4)
        CALL lend
        LW   R2, CUR(R4)
        CMP  R2, R1
        BGEU dx_dn            ; ligne vide : rien à effacer
        MOV  R1, R2
        ADDI R2, R0, 1
        CALL delr
        CALL fixcur
dx_dn:  CALL setgoal
        POP  R7
        RET

do_D:   PUSH R7
        LW   R1, CUR(R4)
        CALL lend
        LW   R2, CUR(R4)
        SUB  R2, R1, R2       ; nombre de caractères jusqu'à la fin de ligne
        BEQ  dD_dn
        LW   R1, CUR(R4)
        CALL delr
        CALL fixcur
dD_dn:  CALL setgoal
        POP  R7
        RET

; yank_copy : copie R2 caractères du texte (à partir de l'indice R1) dans le presse-papiers (255 au plus)
yank_copy:
        BLTUI R2, 255, R3, yc_a
        LLI  R2, 255
yc_a:   SW   R2, YLEN(R4)
        LI   R3, TEXT
        ADD  R1, R1, R3
        LI   R3, YANK
yc_lp:  TST  R2
        BEQ  yc_dn
        LW   R5, 0(R1)
        SW   R5, 0(R3)
        ADDI R1, R1, 1
        ADDI R3, R3, 1
        ADDI R2, R2, -1
        J    yc_lp
yc_dn:  RET

; yank_line : copie la ligne du curseur (LF compris) → T1 = début, T3 = longueur
yank_line:
        PUSH R7
        LW   R1, CUR(R4)
        CALL lstart
        SW   R1, T1(R4)
        CALL lend
        ADDI R1, R1, 1
        LW   R2, T1(R4)
        SUB  R2, R1, R2
        SW   R2, T3(R4)
        LW   R1, T1(R4)
        CALL yank_copy
        POP  R7
        RET

do_yy:  PUSH R7
        CALL yank_line
        POP  R7
        RET

do_dd:  PUSH R7
        CALL yank_line
        LW   R1, T1(R4)
        LW   R2, T3(R4)
        CALL delr
        LW   R1, LEN(R4)
        TST  R1
        BNE  dd_c
        ADDI R1, R0, 1        ; texte vide : une ligne vide
        SW   R1, LEN(R4)
        MOV  R1, R0
        ADDI R2, R0, 10
        CALL pt
dd_c:   LW   R1, T1(R4)
        LW   R2, LEN(R4)
        CMP  R1, R2
        BLTU dd_s
        ADDI R1, R2, -1       ; on a supprimé la dernière ligne : on remonte
        CALL lstart
dd_s:   SW   R1, CUR(R4)
        CALL fixcur
        CALL setgoal
        POP  R7
        RET

; p / P : colle le presse-papiers (des lignes entières) après / avant la ligne du curseur
do_p:   PUSH R7
        LW   R1, CUR(R4)
        CALL lend
        ADDI R1, R1, 1
        J    pp_go
do_P:   PUSH R7
        LW   R1, CUR(R4)
        CALL lstart
pp_go:  SW   R1, T1(R4)
        LW   R2, YLEN(R4)
        TST  R2
        BEQ  pp_dn
        LW   R3, LEN(R4)
        ADD  R3, R3, R2
        LI   R5, MAXLEN
        CMP  R3, R5
        BGEU pp_full
        SW   R2, T2(R4)
        CALL shup
        LW   R1, T1(R4)
        LI   R2, TEXT
        ADD  R1, R1, R2
        LI   R2, YANK
        LW   R3, T2(R4)
pp_cp:  TST  R3
        BEQ  pp_ok
        LW   R5, 0(R2)
        SW   R5, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, 1
        ADDI R3, R3, -1
        J    pp_cp
pp_ok:  ADDI R1, R0, 1
        SW   R1, DIRTY(R4)
        LW   R1, T1(R4)
        SW   R1, CUR(R4)
        CALL fixcur
        CALL setgoal
        J    pp_dn
pp_full:
        LI   R1, m_full
        SW   R1, MSGP(R4)
pp_dn:  POP  R7
        RET

do_o:   PUSH R7
        LW   R1, CUR(R4)
        CALL lend
        ADDI R1, R1, 1
        J    oo_go
do_O:   PUSH R7
        LW   R1, CUR(R4)
        CALL lstart
oo_go:  SW   R1, T1(R4)
        ADDI R2, R0, 10
        CALL ins1
        TST  R1
        BNE  oo_dn
        LW   R1, T1(R4)
        SW   R1, CUR(R4)
        ADDI R1, R0, 1
        SW   R1, MODE(R4)
        SW   R0, GOAL(R4)
oo_dn:  POP  R7
        RET

; r<c> : remplace le caractère sous le curseur (R1 = c)
do_r:   PUSH R7
        SW   R1, T4(R4)
        BLTUI R1, 32, R2, dr_dn
        LW   R1, CUR(R4)
        CALL lend
        LW   R2, CUR(R4)
        CMP  R2, R1
        BGEU dr_dn
        MOV  R1, R2
        LW   R2, T4(R4)
        CALL pt
        ADDI R1, R0, 1
        SW   R1, DIRTY(R4)
dr_dn:  POP  R7
        RET

ent_i:  ADDI R1, R0, 1
        SW   R1, MODE(R4)
        RET

ent_a:  PUSH R7
        LW   R1, CUR(R4)
        CALL gt
        BEQI R1, 10, R2, ea_dn
        LW   R1, CUR(R4)
        ADDI R1, R1, 1
        SW   R1, CUR(R4)
ea_dn:  ADDI R1, R0, 1
        SW   R1, MODE(R4)
        POP  R7
        RET

ent_A:  PUSH R7
        LW   R1, CUR(R4)
        CALL lend
        SW   R1, CUR(R4)
        ADDI R1, R0, 1
        SW   R1, MODE(R4)
        POP  R7
        RET

ent_I:  PUSH R7
        LW   R1, CUR(R4)
        CALL lstart
        SW   R1, CUR(R4)
        ADDI R1, R0, 1
        SW   R1, MODE(R4)
        POP  R7
        RET

ent_cmd:
        ADDI R1, R0, 2
        SW   R1, MODE(R4)
        SW   R0, CLEN(R4)
        RET

set_pend:
        SW   R1, PEND(R4)
        RET

; =============================================================================
;  4. Mode insertion
; =============================================================================
ins_ch: PUSH R7               ; R1 = caractère à insérer à la position du curseur
        MOV  R2, R1
        LW   R1, CUR(R4)
        CALL ins1
        TST  R1
        BNE  ic_dn
        LW   R1, CUR(R4)
        ADDI R1, R1, 1
        SW   R1, CUR(R4)
        CALL setgoal
ic_dn:  POP  R7
        RET

ins_bs: PUSH R7
        LW   R1, CUR(R4)
        TST  R1
        BEQ  ib_dn
        ADDI R1, R1, -1
        SW   R1, CUR(R4)
        ADDI R2, R0, 1
        CALL delr
        CALL setgoal
ib_dn:  POP  R7
        RET

ins_tab:
        PUSH R7
        LW   R1, CUR(R4)
        CALL lstart
        LW   R2, CUR(R4)
        SUB  R2, R2, R1
        ADDI R3, R0, 3
        AND  R2, R2, R3
        ADDI R3, R0, 4
        SUB  R2, R3, R2       ; espaces jusqu'à la prochaine tabulation (multiple de 4)
        SW   R2, T3(R4)
it_lp:  LLI R1, 32
        CALL ins_ch
        LW   R2, T3(R4)
        ADDI R2, R2, -1
        SW   R2, T3(R4)
        BNE  it_lp
        POP  R7
        RET

leave_ins:
        PUSH R7
        SW   R0, MODE(R4)
        LW   R1, CUR(R4)
        CALL lstart
        LW   R2, CUR(R4)
        CMP  R2, R1
        BEQ  li_dn
        ADDI R2, R2, -1
        SW   R2, CUR(R4)
li_dn:  CALL setgoal
        POP  R7
        RET

key_ins:
        PUSH R7
        BEQI R1, 27, R2, ki_esc
        BEQI R1, 13, R2, ki_cr
        BEQI R1, 8, R2, ki_bs
        BEQI R1, 9, R2, ki_tab
        BEQI R1, 0x141, R2, ki_up
        BEQI R1, 0x142, R2, ki_dn
        BEQI R1, 0x143, R2, ki_rt
        BEQI R1, 0x144, R2, ki_lt
        BLTUI R1, 32, R2, ki_end
        BEQI R1, 127, R2, ki_end
        BGEUI R1, 0x100, R2, ki_end
        CALL ins_ch
        J    ki_end
ki_esc: CALL leave_ins
        J    ki_end
ki_cr:  ADDI R1, R0, 10
        CALL ins_ch
        J    ki_end
ki_bs:  CALL ins_bs
        J    ki_end
ki_tab: CALL ins_tab
        J    ki_end
ki_up:  CALL mv_k
        J    ki_end
ki_dn:  CALL mv_j
        J    ki_end
ki_rt:  CALL mv_l
        J    ki_end
ki_lt:  CALL mv_h
ki_end: POP  R7
        RET

; =============================================================================
;  5. Mode normal : table des touches
;     (touche, sous-programme, 1 = répété CNT fois)
; =============================================================================
keytab: .word 'h', mv_h, 1
        .word 'j', mv_j, 1
        .word 'k', mv_k, 1
        .word 'l', mv_l, 1
        .word 0x144, mv_h, 1
        .word 0x142, mv_j, 1
        .word 0x141, mv_k, 1
        .word 0x143, mv_l, 1
        .word '$', mv_dollar, 0
        .word 'G', mv_G, 0
        .word 'w', mv_w, 1
        .word 'b', mv_b, 1
        .word 'x', do_x, 1
        .word 'D', do_D, 0
        .word 'p', do_p, 1
        .word 'P', do_P, 1
        .word 'o', do_o, 0
        .word 'O', do_O, 0
        .word 'i', ent_i, 0
        .word 'a', ent_a, 0
        .word 'A', ent_A, 0
        .word 'I', ent_I, 0
        .word ':', ent_cmd, 0
        .word 'r', set_pend, 0
        .word 'd', set_pend, 0
        .word 'y', set_pend, 0
        .word 'g', set_pend, 0
        .word 0

key_normal:
        PUSH R7
        LW   R2, PEND(R4)
        TST  R2
        BEQ  kn_new
        SW   R0, PEND(R4)     ; deuxième touche d'une commande à deux touches
        BNEI R2, 'r', R3, kn_p1
        CALL do_r
        J    kn_clr
kn_p1:  BNEI R2, 'g', R3, kn_p2
        BNEI R1, 'g', R3, kn_clr
        CALL mv_gg
        J    kn_clr
kn_p2:  BNEI R2, 'd', R3, kn_p3
        BNEI R1, 'd', R3, kn_clr
        LLI  R5, 0
        CALL kn_rep_dd
        J    kn_clr
kn_p3:  BNEI R2, 'y', R3, kn_clr
        BNEI R1, 'y', R3, kn_clr
        CALL do_yy
        J    kn_clr
kn_new: BLTUI R1, 48, R2, kn_cmd      ; chiffres : nombre devant la commande
        BGEUI R1, 58, R2, kn_cmd
        BNEI R1, '0', R2, kn_dig
        LW   R2, CNT(R4)
        TST  R2
        BEQ  kn_cmd                   ; 0 sans nombre devant : début de ligne
kn_dig: LLI  R2, 48
        SUB  R1, R1, R2
        SW   R1, T4(R4)
        LW   R2, CNT(R4)
        ADD  R3, R2, R2
        ADD  R3, R3, R3
        ADD  R3, R3, R2
        ADD  R3, R3, R3       ; 10 × CNT
        LW   R2, T4(R4)
        ADD  R3, R3, R2
        SW   R3, CNT(R4)
        J    kn_ret
kn_cmd: BNEI R1, '0', R2, kn_tab
        CALL mv_0
        J    kn_clr
kn_tab: SW   R1, T4(R4)
        LI   R5, keytab
kn_s:   LW   R2, 0(R5)
        TST  R2
        BEQ  kn_clr           ; touche inconnue
        LW   R1, T4(R4)
        CMP  R1, R2
        BEQ  kn_f
        ADDI R5, R5, 3
        J    kn_s
kn_f:   LW   R2, 2(R5)        ; répété ?
        LW   R3, 1(R5)        ; adresse du sous-programme
        LW   R1, CNT(R4)
        TST  R2
        BEQ  kn_once1
        TST  R1
        BNE  kn_cnt
        ADDI R1, R0, 1
kn_cnt: PUSH R3               ; les temporaires T1..T4 sont utilisés par les sous-programmes :
        PUSH R1               ; adresse et compteur restent donc sur la pile
kn_l2:  LW   R2, 1(R6)
        JALR R7, R2, 0
        POP  R2
        ADDI R2, R2, -1
        BEQ  kn_ld
        PUSH R2
        J    kn_l2
kn_ld:  POP  R3
        J    kn_clr
kn_once1:
        LW   R1, T4(R4)
        JALR R7, R3, 0
        J    kn_clr
kn_clr: LW   R1, PEND(R4)     ; le nombre reste tant qu'une commande à deux touches est en attente
        TST  R1
        BNE  kn_ret
        SW   R0, CNT(R4)
kn_ret: POP  R7
        RET

; dd répété CNT fois
kn_rep_dd:
        PUSH R7
        LW   R1, CNT(R4)
        TST  R1
        BNE  kd_s
        ADDI R1, R0, 1
kd_s:   PUSH R1
kd_lp:  CALL do_dd
        POP  R2
        ADDI R2, R2, -1
        BEQ  kd_dn
        PUSH R2
        J    kd_lp
kd_dn:  POP  R7
        RET

; =============================================================================
;  6. Ligne de commande ( : )
; =============================================================================
key_cmd:
        PUSH R7
        BEQI R1, 27, R2, kc_esc
        BEQI R1, 13, R2, kc_go
        BEQI R1, 8, R2, kc_bs
        BLTUI R1, 32, R2, kc_end
        BGEUI R1, 0x100, R2, kc_end
        LW   R2, CLEN(R4)
        BGEUI R2, 70, R3, kc_end
        LI   R3, CMDB
        ADD  R3, R3, R2
        SW   R1, 0(R3)
        ADDI R2, R2, 1
        SW   R2, CLEN(R4)
        J    kc_end
kc_bs:  LW   R2, CLEN(R4)
        TST  R2
        BEQ  kc_esc           ; effacer le « : » = annuler
        ADDI R2, R2, -1
        SW   R2, CLEN(R4)
        J    kc_end
kc_esc: SW   R0, MODE(R4)
        J    kc_end
kc_go:  SW   R0, MODE(R4)
        LW   R2, CLEN(R4)
        LI   R3, CMDB
        ADD  R3, R3, R2
        SW   R0, 0(R3)
        CALL cmd_exec
kc_end: POP  R7
        RET

; cmd_exec : exécute la ligne de commande CMDB
cmd_exec:
        PUSH R7
        LI   R5, CMDB
ce_sp:  LW   R1, 0(R5)
        BNEI R1, 32, R2, ce_c
        ADDI R5, R5, 1
        J    ce_sp
ce_c:   TST  R1
        BEQ  ce_dn            ; ligne vide
        LW   R2, 1(R5)
        BEQI R1, 'w', R3, ce_w
        BEQI R1, 'q', R3, ce_q
        BEQI R1, 'x', R3, ce_x
ce_bad: LI   R1, m_unk
        SW   R1, MSGP(R4)
        J    ce_dn
ce_q:   TST  R2
        BEQ  ce_q1
        BNEI R2, '!', R3, ce_bad
        LW   R3, 2(R5)
        TST  R3
        BNE  ce_bad
        ADDI R1, R0, 1
        SW   R1, QUIT(R4)     ; :q!
        J    ce_dn
ce_q1:  LW   R1, DIRTY(R4)
        TST  R1
        BEQ  ce_qq
        LI   R1, m_dirty
        SW   R1, MSGP(R4)
        J    ce_dn
ce_qq:  ADDI R1, R0, 1
        SW   R1, QUIT(R4)
        J    ce_dn
ce_x:   TST  R2
        BNE  ce_bad
        J    ce_wq
ce_w:   TST  R2
        BEQ  ce_save
        BEQI R2, 'q', R3, ce_wq0
        BNEI R2, 32, R3, ce_bad
        ADDI R1, R5, 1        ; :w nom
ce_sk:  LW   R2, 0(R1)
        BNEI R2, 32, R3, ce_nm
        ADDI R1, R1, 1
        J    ce_sk
ce_nm:  TST  R2
        BEQ  ce_save
        CALL setname
ce_save:
        CALL save
        J    ce_dn
ce_wq0: LW   R3, 2(R5)
        TST  R3
        BNE  ce_bad
ce_wq:  CALL save
        TST  R1
        BNE  ce_dn
        ADDI R1, R0, 1
        SW   R1, QUIT(R4)
ce_dn:  POP  R7
        RET

; setname : R1 = adresse d'un nom (1 caractère par mot) → NAMEB (12 caractères au plus)
setname:
        LI   R2, NAMEB
        LLI  R3, 12
        SW   R3, T3(R4)
sn_lp:  LW   R5, 0(R1)
        TST  R5
        BEQ  sn_dn
        BEQI R5, 32, R3, sn_dn
        SW   R5, 0(R2)
        ADDI R1, R1, 1
        ADDI R2, R2, 1
        LW   R3, T3(R4)
        ADDI R3, R3, -1
        SW   R3, T3(R4)
        BNE  sn_lp
sn_dn:  SW   R0, 0(R2)
        RET

; =============================================================================
;  7. Fichiers (API du moniteur : LLI R5,0x15 ; JALR R7,R5,0 — détruit R5)
; =============================================================================
; save → R1 = 0 si le fichier est écrit
save:   PUSH R7
        LW   R1, RO(R4)
        TST  R1
        BEQ  sv_a
        LI   R1, m_ro
        J    sv_msg
sv_a:   LI   R1, NAMEB
        LW   R1, 0(R1)
        TST  R1
        BNE  sv_b
        LI   R1, m_noname
sv_msg: SW   R1, MSGP(R4)
        ADDI R1, R0, 1
        J    sv_ret
sv_b:   LLI  R1, 1
        LI   R2, NAMEB
        LLI  R5, 0x15
        JALR R7, R5, 0        ; nom
        TST  R1
        BNE  sv_err
        LW   R2, LEN(R4)
        SW   R2, T1(R4)
        MOV  R4, R2           ; R4 = nombre d'octets (argument de l'API)
        LLI  R1, 4
        LI   R2, TEXT
        LLI  R3, 1
        LLI  R5, 0x15
        JALR R7, R5, 0        ; écrire
        LI   R4, VB
        TST  R1
        BNE  sv_err
        SW   R0, DIRTY(R4)
        LI   R1, MSGB
        SW   R1, STP(R4)
        LI   R1, MSGB+40
        SW   R1, STE(R4)
        LI   R1, m_wrote
        CALL op_str
        LW   R1, T1(R4)
        CALL op_dec
        LI   R1, m_bytes
        CALL op_str
        CALL op_end
        LI   R1, MSGB
        SW   R1, MSGP(R4)
        MOV  R1, R0
        J    sv_ret
sv_err: PUSH R1
        LI   R1, MSGB
        SW   R1, STP(R4)
        LI   R1, MSGB+40
        SW   R1, STE(R4)
        LI   R1, m_err
        CALL op_str
        POP  R1
        CALL op_hex
        CALL op_end
        LI   R1, MSGB
        SW   R1, MSGP(R4)
        ADDI R1, R0, 1
sv_ret: POP  R7
        RET

; load : lit NAMEB dans le texte (appelé au démarrage)
load:   PUSH R7
        LLI  R1, 1
        LI   R2, NAMEB
        LLI  R5, 0x15
        JALR R7, R5, 0        ; nom
        TST  R1
        BNE  lo_err
        LLI  R1, 3
        LI   R2, TEXT
        LLI  R3, 1
        LI   R4, TEXTEND
        LLI  R5, 0x15
        JALR R7, R5, 0        ; lire (R4 = limite haute)
        LI   R4, VB
        TST  R1
        BNE  lo_err
        SW   R2, LEN(R4)
        TST  R2
        BNE  lo_nz
        ADDI R2, R0, 1        ; fichier vide : une ligne vide
        SW   R2, LEN(R4)
        MOV  R1, R0
        ADDI R2, R0, 10
        CALL pt
        J    lo_ok
lo_nz:  LW   R1, LEN(R4)
        ADDI R1, R1, -1
        CALL gt
        BEQI R1, 10, R2, lo_ok
        LW   R1, LEN(R4)      ; pas de LF final : on l'ajoute
        ADDI R2, R0, 10
        CALL pt
        LW   R1, LEN(R4)
        ADDI R1, R1, 1
        SW   R1, LEN(R4)
lo_ok:  J    lo_ret
lo_err: LI   R4, VB
        SW   R1, T3(R4)       ; la lecture a pu écrire dans le tampon : on remet un texte vide valide
        ADDI R1, R0, 1
        SW   R1, LEN(R4)
        MOV  R1, R0
        ADDI R2, R0, 10
        CALL pt
        LW   R1, T3(R4)
        BEQI R1, 0x1002, R2, lo_new
        PUSH R1               ; autre erreur : lecture seule
        LLI  R1, 1
        SW   R1, RO(R4)
        LI   R1, MSGB
        SW   R1, STP(R4)
        LI   R1, MSGB+40
        SW   R1, STE(R4)
        LI   R1, m_err
        CALL op_str
        POP  R1
        CALL op_hex
        CALL op_end
        LI   R1, MSGB
        SW   R1, MSGP(R4)
        J    lo_ret
lo_new: LI   R1, m_new
        SW   R1, MSGP(R4)
lo_ret: POP  R7
        RET

; =============================================================================
;  8. Sorties vers le terminal série
; =============================================================================
ut:     LI   R2, UARTST       ; envoie l'octet R1 (attend que l'émetteur soit libre)
ut_w:   LW   R3, 0(R2)
        LLI  R5, 2
        AND  R3, R3, R5
        BEQ  ut_w
        SW   R1, 1(R2)
        RET

utdec:  PUSH R7               ; R1 (< 100) en décimal
        MOV  R5, R0
ud_t:   BLTUI R1, 10, R2, ud_o
        ADDI R1, R1, -10
        ADDI R5, R5, 1
        J    ud_t
ud_o:   SW   R1, UT(R4)
        TST  R5
        BEQ  ud_u
        LLI  R1, 48
        ADD  R1, R1, R5
        CALL ut
ud_u:   LW   R1, UT(R4)
        LLI  R2, 48
        ADD  R1, R1, R2
        CALL ut
        POP  R7
        RET

uesc:   PUSH R7               ; ESC [
        LLI  R1, 27
        CALL ut
        LLI  R1, 0x5B
        CALL ut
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

; upos : place le curseur du terminal sur la case R1
upos:   PUSH R7
        CALL divmod80
        ADDI R2, R2, 1
        SW   R2, UR(R4)
        ADDI R3, R3, 1
        SW   R3, UC(R4)
        CALL uesc
        LW   R1, UR(R4)
        CALL utdec
        LLI  R1, 0x3B
        CALL ut
        LW   R1, UC(R4)
        CALL utdec
        LLI  R1, 0x48
        CALL ut
        POP  R7
        RET

; uemit : la case R1 prend la valeur R2 : écrit sur le terminal (HDMI déjà fait)
uemit:  PUSH R7
        LI   R3, 2399
        CMP  R1, R3
        BEQ  ue_dn            ; la dernière case du terminal n'est jamais écrite (défilement)
        SW   R1, T1(R4)
        SW   R2, T2(R4)
        LW   R5, LPOS(R4)
        CMP  R1, R5
        BEQ  ue_sg
        CALL upos
ue_sg:  LW   R2, T2(R4)
        LLI  R3, 12
        SRL  R2, R2, R3       ; fond non nul = ligne d'état = vidéo inverse
        TST  R2
        BEQ  ue_n
        ADDI R2, R0, 1
ue_n:   LW   R3, SGR(R4)
        CMP  R2, R3
        BEQ  ue_ch
        SW   R2, SGR(R4)
        CALL uesc
        LW   R2, SGR(R4)
        TST  R2
        BEQ  ue_o
        LLI  R1, 0x37
        J    ue_m
ue_o:   LLI  R1, 0x30
ue_m:   CALL ut
        LLI  R1, 0x6D
        CALL ut
ue_ch:  LW   R1, T2(R4)
        LLI  R2, 0xFF
        AND  R1, R1, R2
        BGEUI R1, 32, R2, ue_p
        LLI  R1, 32
ue_p:   CALL ut
        LW   R1, T1(R4)
        CALL divmod80
        LW   R1, T1(R4)
        ADDI R1, R1, 1
        BNEI R3, 79, R2, ue_s
        ADDI R1, R0, -1       ; fin de ligne : position du curseur incertaine
ue_s:   SW   R1, LPOS(R4)
ue_dn:  POP  R7
        RET

; cell : écrit la valeur R2 dans la case R1 de l'écran si elle a changé (HDMI + terminal)
cell:   PUSH R7
        LI   R3, VRAM
        ADD  R3, R3, R1
        LW   R5, 0(R3)
        CMP  R5, R2
        BEQ  cl_dn
        SW   R2, 0(R3)
        CALL uemit
cl_dn:  POP  R7
        RET

; =============================================================================
;  9. Construction de texte (ligne d'état, messages)
; =============================================================================
op_ch:  LW   R2, STP(R4)      ; ajoute le caractère R1 à la zone STP (sans dépasser STE)
        LW   R3, STE(R4)
        CMP  R2, R3
        BGEU oc_dn
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        SW   R2, STP(R4)
oc_dn:  RET

op_str: PUSH R7               ; R1 = chaîne terminée par 0
        MOV  R5, R1
os_lp:  LW   R1, 0(R5)
        TST  R1
        BEQ  os_dn
        SW   R5, T4(R4)
        CALL op_ch
        LW   R5, T4(R4)
        ADDI R5, R5, 1
        J    os_lp
os_dn:  POP  R7
        RET

op_end: LW   R2, STP(R4)      ; ferme la zone par un 0
        SW   R0, 0(R2)
        RET

dtab:   .word 10000, 1000, 100, 10, 1

op_dec: PUSH R7               ; R1 = nombre non signé en décimal
        SW   R1, T1(R4)
        SW   R0, T2(R4)
        SW   R0, T3(R4)
od_nx:  LW   R1, T3(R4)
        LI   R2, dtab
        ADD  R2, R2, R1
        LW   R3, 0(R2)
        LW   R1, T1(R4)
        MOV  R5, R0
od_c:   CMP  R1, R3
        BLTU od_d
        SUB  R1, R1, R3
        ADDI R5, R5, 1
        J    od_c
od_d:   SW   R1, T1(R4)
        TST  R5
        BNE  od_e
        LW   R2, T2(R4)
        TST  R2
        BNE  od_e
        LW   R2, T3(R4)
        ADDI R2, R2, -4
        BNE  od_s             ; zéros de tête non affichés (sauf le dernier chiffre)
od_e:   LLI  R1, 48
        ADD  R1, R1, R5
        CALL op_ch
        ADDI R1, R0, 1
        SW   R1, T2(R4)
od_s:   LW   R1, T3(R4)
        ADDI R1, R1, 1
        SW   R1, T3(R4)
        ADDI R1, R1, -5
        BNE  od_nx
        POP  R7
        RET

op_hex: PUSH R7               ; R1 = valeur en 4 chiffres hexadécimaux
        SW   R1, T1(R4)
        ADDI R3, R0, 12
        SW   R3, T3(R4)
oh_lp:  LW   R1, T1(R4)
        LW   R3, T3(R4)
        SRL  R1, R1, R3
        ADDI R2, R0, 15
        AND  R1, R1, R2
        BLTUI R1, 10, R2, oh_d
        ADDI R1, R1, 7
oh_d:   LLI  R2, 48
        ADD  R1, R1, R2
        CALL op_ch
        LW   R3, T3(R4)
        ADDI R3, R3, -4
        SW   R3, T3(R4)
        BGEUI R3, 16, R2, oh_dn   ; R3 a « bouclé » en dessous de 0
        J    oh_lp
oh_dn:  POP  R7
        RET

; =============================================================================
;  10. Affichage
; =============================================================================
; status : construit la ligne d'état dans STAT puis la dessine sur la dernière ligne (vidéo inverse)
status: PUSH R7
        LI   R1, STAT
        LLI  R2, 80
        LLI  R3, 32
st_f:   SW   R3, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, -1
        BNE  st_f
        LI   R1, STAT
        SW   R1, STP(R4)
        LI   R1, STAT+66
        SW   R1, STE(R4)
        LW   R1, MODE(R4)
        BEQI R1, 2, R2, st_cmd
        BEQI R1, 1, R2, st_ins
        LI   R1, NAMEB
        LW   R2, 0(R1)
        TST  R2
        BNE  st_nm
        LI   R1, m_noname2
st_nm:  CALL op_str
        LW   R1, DIRTY(R4)
        TST  R1
        BEQ  st_msg
        LI   R1, m_mod
        CALL op_str
        J    st_msg
st_ins: LI   R1, m_ins
        CALL op_str
st_msg: LW   R1, MSGP(R4)
        TST  R1
        BEQ  st_rt
        PUSH R1
        LLI  R1, 32
        CALL op_ch
        CALL op_ch
        POP  R1
        CALL op_str
        J    st_rt
st_cmd: LLI  R1, 0x3A
        CALL op_ch
        LI   R5, CMDB
        LW   R2, CLEN(R4)
        SW   R2, T3(R4)
st_cl:  LW   R2, T3(R4)
        TST  R2
        BEQ  st_rt
        ADDI R2, R2, -1
        SW   R2, T3(R4)
        LW   R1, 0(R5)
        ADDI R5, R5, 1
        SW   R5, T4(R4)
        CALL op_ch
        LW   R5, T4(R4)
        J    st_cl
st_rt:  LI   R1, STAT+67
        SW   R1, STP(R4)
        LI   R1, STAT+80
        SW   R1, STE(R4)
        MOV  R1, R0
        LW   R2, CUR(R4)
        CALL cntlf
        ADDI R1, R1, 1
        CALL op_dec           ; numéro de ligne
        LLI  R1, 0x2C
        CALL op_ch
        LW   R1, COLN(R4)
        ADDI R1, R1, 1
        CALL op_dec           ; colonne
        SW   R0, CC(R4)       ; dessin des 80 cases
st_dr:  LW   R1, CC(R4)
        LI   R2, STAT
        ADD  R2, R2, R1
        LW   R2, 0(R2)
        LI   R3, 0xF000
        OR   R2, R2, R3       ; fond blanc, texte noir
        LI   R3, 2320
        ADD  R1, R1, R3
        CALL cell
        LW   R1, CC(R4)
        ADDI R1, R1, 1
        SW   R1, CC(R4)
        BNEI R1, 80, R2, st_dr
        POP  R7
        RET

render: PUSH R7
        ; --- défilement vertical : le curseur doit rester dans les 29 lignes affichées
        LW   R1, CUR(R4)
        LW   R2, TOP(R4)
        CMP  R1, R2
        BGEU rn_a
        CALL lstart
        SW   R1, TOP(R4)
rn_a:   LW   R1, TOP(R4)
        LW   R2, CUR(R4)
        CALL cntlf
        BLTUI R1, 29, R2, rn_c
        LW   R1, CUR(R4)      ; curseur sous la dernière ligne affichée : le haut de l'écran
        CALL lstart           ; est la ligne située 28 lignes au-dessus de celle du curseur
        SW   R1, TOP(R4)
        LLI  R2, 28
        SW   R2, T3(R4)
rn_b:   LW   R1, TOP(R4)
        TST  R1
        BEQ  rn_a2
        ADDI R1, R1, -1
        CALL lstart
        SW   R1, TOP(R4)
        LW   R2, T3(R4)
        ADDI R2, R2, -1
        SW   R2, T3(R4)
        BNE  rn_b
rn_a2:  LW   R1, TOP(R4)
        LW   R2, CUR(R4)
        CALL cntlf
rn_c:   SW   R1, ROW(R4)
        ; --- défilement horizontal
        LW   R1, CUR(R4)
        CALL lstart
        LW   R2, CUR(R4)
        SUB  R2, R2, R1
        SW   R2, COLN(R4)
        LW   R3, LEFT(R4)
        CMP  R2, R3
        BGEU rn_h1
        SW   R2, LEFT(R4)
        J    rn_h2
rn_h1:  LLI  R5, 80
        ADD  R3, R3, R5
        CMP  R2, R3
        BLTU rn_h2
        LLI  R5, 79
        SUB  R3, R2, R5
        SW   R3, LEFT(R4)
        ; --- les 29 lignes de texte
rn_h2:  LW   R1, TOP(R4)
        SW   R1, LNS(R4)
        SW   R0, RBASE(R4)
        SW   R0, RIDX(R4)
rw_row: LW   R1, LNS(R4)
        LW   R2, LEN(R4)
        CMP  R1, R2
        BGEU rw_til
        CALL lend
        SW   R1, LNE(R4)
        SW   R0, CC(R4)
rw_col: LW   R1, LNS(R4)
        LW   R2, LEFT(R4)
        ADD  R1, R1, R2
        LW   R2, CC(R4)
        ADD  R1, R1, R2
        LW   R2, LNE(R4)
        CMP  R1, R2
        BGEU rw_sp
        CALL gt
        BGEUI R1, 32, R2, rw_put
rw_sp:  LLI  R1, 32
rw_put: LI   R2, 0x0F00
        OR   R2, R2, R1
        LW   R1, RBASE(R4)
        LW   R3, CC(R4)
        ADD  R1, R1, R3
        CALL cell
        LW   R1, CC(R4)
        ADDI R1, R1, 1
        SW   R1, CC(R4)
        BNEI R1, 80, R2, rw_col
        LW   R1, LNE(R4)
        ADDI R1, R1, 1
        SW   R1, LNS(R4)
        J    rw_nx
rw_til: SW   R0, CC(R4)       ; après la fin du texte : « ~ » en bleu clair, comme vim
rt_col: LW   R1, CC(R4)
        TST  R1
        BNE  rt_sp
        LI   R2, 0x097E
        J    rt_put
rt_sp:  LI   R2, 0x0F20
rt_put: LW   R1, RBASE(R4)
        LW   R3, CC(R4)
        ADD  R1, R1, R3
        CALL cell
        LW   R1, CC(R4)
        ADDI R1, R1, 1
        SW   R1, CC(R4)
        BNEI R1, 80, R2, rt_col
rw_nx:  LW   R1, RBASE(R4)
        LLI  R2, 80
        ADD  R1, R1, R2
        SW   R1, RBASE(R4)
        LW   R1, RIDX(R4)
        ADDI R1, R1, 1
        SW   R1, RIDX(R4)
        BNEI R1, 29, R2, rw_row
        CALL status
        ; --- curseur : matériel (HDMI) puis terminal
        LW   R1, MODE(R4)
        BEQI R1, 2, R2, rn_cmd
        LW   R1, ROW(R4)
        MOV  R3, R1
        ADD  R1, R1, R1
        ADD  R1, R1, R1       ; ×4
        ADD  R1, R1, R3       ; ×5
        LLI  R2, 4
        SLL  R1, R1, R2       ; ×80
        LW   R2, COLN(R4)
        ADD  R1, R1, R2
        LW   R2, LEFT(R4)
        SUB  R1, R1, R2
        J    rn_cur
rn_cmd: LW   R1, CLEN(R4)
        LI   R2, 2321
        ADD  R1, R1, R2
rn_cur: LI   R2, CURPOS
        SW   R1, 0(R2)
        CALL upos
        ADDI R1, R0, -1
        SW   R1, LPOS(R4)     ; le curseur du terminal n'est plus là où la dernière écriture l'avait laissé
        POP  R7
        RET

; =============================================================================
;  11. Entrées, boucle principale
; =============================================================================
; pollu : attend un octet de l'UART pendant 25 ms au plus → R1 = octet ou 0xFFFF
pollu:  LI   R2, TIMER
        LW   R5, 0(R2)
pu_lp:  LI   R2, UARTST
        LW   R3, 0(R2)
        ADDI R1, R0, 1
        AND  R3, R3, R1
        BEQ  pu_nx
        LW   R1, 1(R2)
        RET
pu_nx:  LI   R2, TIMER
        LW   R3, 0(R2)
        SUB  R3, R3, R5
        BLTUI R3, 25, R1, pu_lp
        ADDI R1, R0, -1
        RET

; getkey : attend une touche → R1 (0x100 + A/B/C/D pour une flèche du terminal, 0 = à ignorer)
getkey: PUSH R7
        LLI  R2, 0x11
        JALR R7, R2, 0        ; getc du moniteur : clavier USB ou UART
        BNEI R1, 16, R2, gk_c1        ; flèches du clavier USB : le moniteur renvoie 16 ↑, 14 ↓, 6 →, 2 ←
        LI   R1, 0x141
        J    gk_dn
gk_c1:  BNEI R1, 14, R2, gk_c2
        LI   R1, 0x142
        J    gk_dn
gk_c2:  BNEI R1, 6, R2, gk_c3
        LI   R1, 0x143
        J    gk_dn
gk_c3:  BNEI R1, 2, R2, gk_c4
        LI   R1, 0x144
        J    gk_dn
gk_c4:  BNEI R1, 27, R2, gk_dn
        CALL pollu            ; Échap seul, ou début de séquence ESC [ A ?
        BEQI R1, 0xFFFF, R2, gk_esc
        BEQI R1, 0x5B, R2, gk_seq
        BEQI R1, 0x4F, R2, gk_seq
        J    gk_esc
gk_seq: CALL pollu
        BEQI R1, 0xFFFF, R2, gk_esc
        BLTUI R1, 0x30, R2, gk_fin    ; chiffres et « ; » : paramètres, on continue
        BGEUI R1, 0x3C, R2, gk_fin
        J    gk_seq
gk_fin: BLTUI R1, 0x41, R2, gk_ign
        BGEUI R1, 0x45, R2, gk_ign
        LI   R2, 0x100
        ADD  R1, R1, R2       ; flèche : 0x141 haut, 0x142 bas, 0x143 droite, 0x144 gauche
        J    gk_dn
gk_ign: MOV  R1, R0
        J    gk_dn
gk_esc: LLI  R1, 27
gk_dn:  POP  R7
        RET

; pending : R1 = 1 s'il y a déjà une touche en attente (on saute alors le dessin : collage rapide)
pending:
        LI   R2, UARTST
        LW   R1, 0(R2)
        ADDI R3, R0, 1
        AND  R1, R1, R3
        BNE  pd_y
        LI   R2, 0xF000
        LW   R1, 0(R2)
        AND  R1, R1, R3
pd_y:   RET

mainloop:
        PUSH R7
mn_lp:  CALL pending
        TST  R1
        BNE  mn_k
        CALL render
mn_k:   CALL getkey
        TST  R1
        BEQ  mn_lp
        SW   R0, MSGP(R4)
        LW   R2, MODE(R4)
        TST  R2
        BEQ  mn_n
        BEQI R2, 1, R3, mn_i
        CALL key_cmd
        J    mn_c
mn_n:   CALL key_normal
        J    mn_c
mn_i:   CALL key_ins
mn_c:   LW   R1, QUIT(R4)
        TST  R1
        BEQ  mn_lp
        POP  R7
        RET

; =============================================================================
;  12. Démarrage et sortie
; =============================================================================
clearscr:
        PUSH R7               ; écran HDMI et terminal vierges, curseur du terminal en haut à gauche
        LI   R1, VRAM
        LI   R2, 2400
        LI   R3, 0x0F20
cs_lp:  SW   R3, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, -1
        BNE  cs_lp
        CALL uesc
        LLI  R1, 0x30
        CALL ut
        LLI  R1, 0x6D
        CALL ut
        CALL uesc
        LLI  R1, 0x32
        CALL ut
        LLI  R1, 0x4A
        CALL ut
        CALL uesc
        LLI  R1, 0x48
        CALL ut
        POP  R7
        RET

init:   PUSH R7
        LI   R1, VB           ; variables, nom, commande, presse-papiers, état : tout à 0
        LI   R2, 0x200
in_z:   SW   R0, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, -1
        BNE  in_z
        ADDI R1, R0, 1
        SW   R1, LEN(R4)
        ADDI R2, R0, 10
        MOV  R1, R0
        CALL pt               ; texte vide = une seule ligne vide
        ADDI R1, R0, -1
        SW   R1, LPOS(R4)
        CALL clearscr
        ; nom du fichier : 3e mot de la ligne « run vi.imx nom » (BUF)
        LI   R5, BUF
        LLI  R3, 2            ; mots à sauter
in_sk:  LW   R1, 0(R5)
        BNEI R1, 32, R2, in_c
        ADDI R5, R5, 1
        J    in_sk
in_c:   TST  R1
        BEQ  in_nn            ; ligne finie : pas de nom
        TST  R3
        BEQ  in_nm
in_tk:  LW   R1, 0(R5)
        TST  R1
        BEQ  in_nn
        BEQI R1, 32, R2, in_en
        ADDI R5, R5, 1
        J    in_tk
in_en:  ADDI R3, R3, -1
        J    in_sk
in_nm:  MOV  R1, R5
        CALL setname
        LI   R1, NAMEB
        LW   R1, 0(R1)
        TST  R1
        BEQ  in_nn
        CALL load
in_nn:  POP  R7
        RET

shutdown:
        PUSH R7
        CALL clearscr
        LI   R1, VARS         ; curseur d'écran du moniteur : retour en haut à gauche
        SW   R0, 0(R1)
        SW   R0, 2(R1)
        SW   R0, 3(R1)
        LI   R1, CURPOS
        SW   R0, 0(R1)
        POP  R7
        RET

; ---- messages (ASCII : ils passent aussi par le terminal série) ----
m_full:   .string "memoire pleine"
m_unk:    .string "commande inconnue"
m_dirty:  .string "modifie ! (:q! pour quitter sans sauver)"
m_ro:     .string "lecture seule (fichier non lu)"
m_noname: .string "pas de nom : :w nom"
m_noname2: .string "[sans nom]"
m_wrote:  .string "ecrit : "
m_bytes:  .string " octets"
m_err:    .string "erreur "
m_new:    .string "[nouveau fichier]"
m_mod:    .string " [+]"
m_ins:    .string "-- INSERTION --"

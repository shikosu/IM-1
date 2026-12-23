; =============================================================================
;  tassement_sim.asm : programme du banc tb_tassement / tb_tassement_v0 (Irchystem, correctif 3 du 22/12/2026)
;  Placé en 0x0000 À LA PLACE du moniteur (le code est en 0x1000, en RAM écrite par les BSRAM).
;  Version courte de PAIRA.IMX. Sur la carte, dans la boucle de tassement de cherche() d'AS.IMX,
;  « LW R3,3(R6) » (pile, rangée haute de la RAM, 0x7BF0) puis « SWX R5,R2,R1 » (0x3A81, rangée basse) :
;  le SWX n'écrivait rien. Ici, la boucle est rejouée mot pour mot (mêmes instructions, id en 0x3A7F comme dans AS),
;  avec la case de pile A = R6+3 en rangée HAUTE (0x7BE8 … 0x7BF7) puis en rangée BASSE (0x3BE8 … 0x3BF7),
;  6 noms (1 à 7 caractères) par case A.
;  Vérifié par le programme : les mots tassés, les caractères restants, des gardes autour de id et de la pile
;  (adresse ^ 0x5A5A), le pointeur rangé en A+1 ; puis un LW, un LWX juste derrière un SW (et derrière un SWX)
;  lisent la donnée écrite (RAM basse, RAM haute, VRAM ; attributs si CPU_VIDEO = 1).
;  Code qui se modifie (relevé, contrôlé par le banc) : la k-ième instruction après un SW qui la change (k = 1 à 5)
;  range 0x00AA (ancienne instruction) ou 0x0055 (nouvelle) en 0x0F90 + k - 1.
;  Le banc vérifie aussi, à chaque écriture d'une BSRAM, que son adresse et sa donnée n'ont pas bougé depuis le front
;  d'avant (correctif 3) et qu'il n'y a jamais deux écritures sur deux fronts de suite (correctif 2).
;  Entrée : 0x0FAF = CPU_VIDEO (mis par le banc avant le départ ; 1 : on essaie aussi les attributs 0x8C40).
;  Résultats : 0x0F80 = nombre d'erreurs, 0x0F81 = 1re adresse fausse, 0x0F82 = valeur lue, 0x0F83 = valeur attendue,
;  0x0F84 = nombre de tassements faits (C0h attendu), 0x0F88 = 1 si les attributs ont été essayés,
;  0x0F90-0x0F94 = code qui se modifie, 0x0F8F = 0xD0E5 à la fin, puis HALT.
;  Fabriquer : python3 outils/im1asm.py exemples/tassement_sim.asm build/tassement_prog.hex
; =============================================================================
.equ ID,    0x3A7F            ; id de cherche() (la boucle charge 0x3A80 = ID+1 en dur, comme dans AS)
.equ IDG,   0x3A7B            ; gardes avant id : ID-4 … ID-1
.equ RES,   0x0F80
.equ AUTO,  0x0F90
.equ VAR,   0x0FA0            ; +0 A, +1 cases A restantes, +2 n° du nom, +3 n, +4 pile, +5 nom, +6 m, +15 CPU_VIDEO
.equ PILE,  0x7F00
.equ NOUV,  0x4855            ; LLI R4,0x55 : la nouvelle instruction du code qui se modifie

.org 0x0000
        LI   R3,debut
        JALR R0,R3,0

.org 0x1000
debut:  LI   R6,PILE
        LI   R1,RES
        LLI  R2,32                ; 0x0F80-0x0F9F à 0
d_0:    SW   R0,0(R1)
        INC  R1
        DEC  R2
        BNE  d_0
        LI   R1,0x7BE8            ; A en rangée haute (pile d'AS : 0x7BF0)
        CALL rangee
        LI   R1,0x3BE8            ; puis en rangée basse
        CALL rangee
        CALL relit
        CALL automod
        LI   R1,RES
        LI   R2,0xD0E5
        SW   R2,15(R1)            ; 0x0F8F : fini
        HALT

; ---- rangee : R1 = 1re case A ; 16 cases A (R1 … R1+15) × les noms de t_noms ----
rangee: PUSH R7
        LI   R2,VAR
        SW   R1,0(R2)             ; VAR+0 : A
        LLI  R3,16
        SW   R3,1(R2)             ; VAR+1 : cases A restantes
ra_a:   LI   R2,VAR
        SW   R0,2(R2)             ; VAR+2 : n° du nom
ra_n:   LI   R2,VAR
        LW   R3,2(R2)
        LI   R1,t_noms
        ADD  R1,R1,R3
        LW   R1,0(R1)             ; R1 = le nom (un caractère par mot, 0 final)
        TST  R1
        BEQ  ra_s                 ; fin de la table : case A suivante
        CALL prep                 ; nom en id, gardes ; R4 = mots tassés
        LI   R2,VAR
        SW   R6,4(R2)             ; VAR+4 : pile
        LW   R6,0(R2)
        ADDI R6,R6,-3             ; A = R6+3, comme dans cherche()
        CALL tasse
        LI   R2,VAR
        LW   R6,4(R2)
        CALL verif
        LI   R1,RES
        LW   R2,4(R1)
        INC  R2
        SW   R2,4(R1)             ; 0x0F84 : tassements faits
        LI   R2,VAR
        LW   R3,2(R2)
        INC  R3
        SW   R3,2(R2)
        B    ra_n
ra_s:   LI   R2,VAR
        LW   R1,0(R2)
        INC  R1
        SW   R1,0(R2)
        LW   R3,1(R2)
        DEC  R3
        SW   R3,1(R2)
        BNE  ra_a
        POP  R7
        RET

; ---- tasse : la boucle de tassement de cherche() d'AS.IMX, mot pour mot ; R6 = A - 3, R4 = mots tassés ----
;      id[i] = id[2i] | id[2i+1] << 8 ; id[2i] passe par la pile (SW R3,3(R6) puis LW R3,3(R6)), puis SWX en id[i]
tasse:  LI   R5,ID
        LLI  R1,0
        SW   R5,4(R6)             ; A+1 : id
        B    t84
t83:    ADD  R5,R1,R1
        SW   R5,5(R6)             ; A+2 : 2i
        LW   R2,4(R6)
        LWX  R3,R2,R5             ; id[2i]
        SW   R3,3(R6)             ; A
        LLI  R3,0x80
        LUI  R3,0x3A
        ADD  R3,R3,R5
        LW   R3,(R3)              ; id[2i+1]
        SLLI R5,R3,8
        LW   R3,3(R6)             ; A (pile, rangée haute ou basse)
        OR   R5,R5,R3
        SWX  R5,R2,R1             ; id[i] (rangée basse) : l'écriture perdue sur la carte
        ADDI R1,R1,1
t84:    CMP  R1,R4
        BLT  t83
        RET

; ---- prep : R1 = nom ; copie en id, gardes ID-4 … ID-1, ID+n+1 … ID+n+8, A-3 … A+6 ; R4 = (n + 1) / 2, VAR+3 = n ----
prep:   PUSH R7
        LI   R2,ID
        LLI  R4,0
p_c:    LW   R5,0(R1)
        SW   R5,0(R2)
        TST  R5
        BEQ  p_g
        INC  R1
        INC  R2
        INC  R4
        B    p_c
p_g:    PUSH R4
        ADDI R1,R2,1
        LLI  R2,8
        CALL garde                ; ID+n+1 … ID+n+8
        LI   R1,IDG
        LLI  R2,4
        CALL garde                ; ID-4 … ID-1
        LI   R2,VAR
        LW   R1,0(R2)
        ADDI R1,R1,-3
        LLI  R2,10
        CALL garde                ; A-3 … A+6 (la boucle écrit A, A+1, A+2)
        POP  R4
        LI   R2,VAR
        SW   R4,3(R2)             ; VAR+3 : n
        ADDI R4,R4,1
        SRAI R4,R4,1              ; mots tassés, comme cherche() : (n + 1) / 2
        POP  R7
        RET

; ---- verif : mots tassés, caractères restants, gardes, A+1 ----
verif:  PUSH R7
        LI   R2,VAR
        LW   R3,2(R2)
        LI   R1,t_noms
        ADD  R1,R1,R3
        LW   R4,0(R1)
        SW   R4,5(R2)             ; VAR+5 : le nom
        LW   R5,3(R2)
        ADDI R5,R5,1
        SRAI R5,R5,1
        SW   R5,6(R2)             ; VAR+6 : m
        LI   R3,ID
vf_t:   LW   R1,1(R4)
        SLLI R1,R1,8
        LW   R2,0(R4)
        OR   R2,R1,R2             ; attendu : nom[2i] | nom[2i+1] << 8
        LW   R1,0(R3)             ; lu : id[i]
        CALL chk
        ADDI R4,R4,2
        INC  R3
        DEC  R5
        BNE  vf_t
        LI   R2,VAR               ; id[m] … id[n] : nom[m] … nom[n] (0 final compris), pas touchés
        LW   R4,5(R2)
        LW   R5,6(R2)
        ADD  R4,R4,R5
        LI   R3,ID
        ADD  R3,R3,R5
        LW   R1,3(R2)
        SUB  R5,R1,R5
        INC  R5
vf_r:   LW   R1,0(R3)
        LW   R2,0(R4)
        CALL chk
        INC  R3
        INC  R4
        DEC  R5
        BNE  vf_r
        LI   R1,IDG
        LLI  R2,4
        CALL vgarde               ; ID-4 … ID-1
        LI   R2,VAR
        LW   R1,3(R2)
        LI   R3,ID+1
        ADD  R1,R1,R3
        LLI  R2,8
        CALL vgarde               ; ID+n+1 … ID+n+8
        LI   R2,VAR
        LW   R1,0(R2)
        ADDI R1,R1,-3
        LLI  R2,3
        CALL vgarde               ; A-3 … A-1
        LI   R2,VAR
        LW   R1,0(R2)
        ADDI R1,R1,3
        LLI  R2,4
        CALL vgarde               ; A+3 … A+6
        LI   R2,VAR
        LW   R3,0(R2)
        INC  R3
        LW   R1,0(R3)
        LI   R2,ID
        CALL chk                  ; A+1 = id
        POP  R7
        RET

; ---- garde : R1 = 1re adresse, R2 = nombre ; y écrit adresse ^ 0x5A5A (R1, R2, R3, R5 changés) ----
garde:  LI   R5,0x5A5A
g_l:    XOR  R3,R1,R5
        SW   R3,0(R1)
        INC  R1
        DEC  R2
        BNE  g_l
        RET

; ---- vgarde : R1 = 1re adresse, R2 = nombre ; vérifie adresse ^ 0x5A5A ----
vgarde: PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4,R1
        MOV  R5,R2
v_l:    LW   R1,0(R4)
        LI   R2,0x5A5A
        XOR  R2,R2,R4
        MOV  R3,R4
        CALL chk
        INC  R4
        DEC  R5
        BNE  v_l
        POP  R5
        POP  R4
        POP  R7
        RET

; ---- chk : R1 = lu, R2 = attendu, R3 = adresse ; compte les erreurs, garde la 1re. Registres gardés (pas les drapeaux) ----
chk:    CMP  R1,R2
        BNE  c_err
        RET
c_err:  PUSH R4
        PUSH R5
        LI   R4,RES
        LW   R5,0(R4)
        TST  R5
        BNE  c_1
        SW   R3,1(R4)             ; 1re erreur : adresse, lu, attendu
        SW   R1,2(R4)
        SW   R2,3(R4)
c_1:    INC  R5
        SW   R5,0(R4)
        POP  R5
        POP  R4
        RET

; ---- relit : LW / LWX juste derrière un SW / SWX, à la même adresse et à côté ; RAM basse, RAM haute, VRAM, attributs ----
relit:  PUSH R7
        LI   R1,0x3B00
        CALL rl1
        LI   R1,0x7B00
        CALL rl1
        LI   R1,0x8100
        CALL rl1
        LI   R2,VAR
        LW   R1,15(R2)
        TST  R1
        BEQ  rl_s                 ; CPU_VIDEO = 0 : les attributs sont sur la carte graphique
        LI   R1,RES
        LLI  R2,1
        SW   R2,8(R1)             ; 0x0F88 : attributs essayés
        LI   R1,0x8C40
        CALL rl1
rl_s:   POP  R7
        RET

; rl1 : R1 = adresse de base (6 mots)
rl1:    PUSH R7
        MOV  R5,R1
        LI   R2,0xA1B2            ; SW ; LW même adresse
        SW   R2,0(R5)
        LW   R1,0(R5)
        MOV  R3,R5
        CALL chk
        LI   R2,0xC3D4            ; SW ; LWX même adresse
        LLI  R4,1
        SW   R2,1(R5)
        LWX  R1,R5,R4
        ADDI R3,R5,1
        CALL chk
        LI   R2,0x5E6F            ; SW ; LW à côté, puis LW à l'adresse écrite
        SW   R2,2(R5)
        LW   R1,1(R5)
        LI   R2,0xC3D4
        ADDI R3,R5,1
        CALL chk
        LW   R1,2(R5)
        LI   R2,0x5E6F
        ADDI R3,R5,2
        CALL chk
        LI   R1,0x7788            ; SW ; SW ; LW ; LW
        LI   R2,0x99AA
        SW   R1,3(R5)
        SW   R2,4(R5)
        LW   R1,3(R5)
        LI   R2,0x7788
        ADDI R3,R5,3
        CALL chk
        LW   R1,4(R5)
        LI   R2,0x99AA
        ADDI R3,R5,4
        CALL chk
        LI   R2,0x1357            ; SWX ; LW même adresse
        LLI  R4,5
        SWX  R2,R5,R4
        LW   R1,5(R5)
        ADDI R3,R5,5
        CALL chk
        POP  R7
        RET

; ---- automod : la k-ième instruction après un SW est changée par ce SW (LLI R4,0xAA devient LLI R4,0x55) ----
automod:
        LI   R5,AUTO
        LI   R3,NOUV
        LI   R1,x1
        LLI  R4,0
        SW   R3,0(R1)
x1:     LLI  R4,0xAA              ; k = 1
        SW   R4,0(R5)
        LI   R1,x2
        LLI  R4,0
        SW   R3,0(R1)
        NOP
x2:     LLI  R4,0xAA              ; k = 2
        SW   R4,1(R5)
        LI   R1,x3
        LLI  R4,0
        SW   R3,0(R1)
        NOP
        NOP
x3:     LLI  R4,0xAA              ; k = 3
        SW   R4,2(R5)
        LI   R1,x4
        LLI  R4,0
        SW   R3,0(R1)
        NOP
        NOP
        NOP
x4:     LLI  R4,0xAA              ; k = 4 : la nouvelle (contrat, correctif 3)
        SW   R4,3(R5)
        LI   R1,x5
        LLI  R4,0
        SW   R3,0(R1)
        NOP
        NOP
        NOP
        NOP
x5:     LLI  R4,0xAA              ; k = 5
        SW   R4,4(R5)
        RET

; ---- les noms : 1 à 7 caractères (n impair : le dernier mot tassé a 0 en octet haut) ----
t_noms: .word n_1, n_2, n_3, n_4, n_5, n_6, 0
n_1:    .string "MULHU"
n_2:    .string ".string"
n_3:    .string ".func"
n_4:    .string "LWX"
n_5:    .string "SRAI"
n_6:    .string "x"

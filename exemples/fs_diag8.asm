; =============================================================================
;  fs_diag8.asm : entre dans dir_next (moniteur) par des entrees tres proches de la copie de CLU (0x06AA..0x06B0)
;  Pour chaque entree : CLU=2, DCLU=2, DSEC=0, LBA=7E16, on empile l'adresse de retour comme le fait
;  dir_next (PUSH R7), on saute a l'entree, puis on affiche CLU a la fin de la routine.
;  La plus tardive des entrees qui donne clu=0082/0022 delimite l'instruction coupable.
;  Valeurs attendues (emulateur) : clu=0002 a toutes les entrees.
; =============================================================================
.org 0x1100
.equ CLU,   0x7EB7
.equ DCLU,  0x7EBF
.equ LBA,   0x7EB5
.equ DSEC,  0x7EC1
.equ DIDX,  0x7EC2

        PUSH R7
        LI   R1, m_titre
        CALL ps
        LLI  R1, 0                ; op 0 : monter la carte
        LLI  R5, 0x15
        JALR R7, R5, 0
        LI   R1, vars
        SW   R0, 0(R1)            ; index de l'entree = 0
lp:     LI   R1, CLU              ; --- preparation de l'etat ---
        LLI  R2, 2
        SW   R2, 0(R1)
        SW   R0, 1(R1)
        LI   R1, DCLU
        SW   R2, 0(R1)
        SW   R0, 1(R1)
        LI   R1, DSEC
        SW   R0, 0(R1)
        LI   R1, DIDX
        LLI  R2, 16               ; DIDX = 16 : comme apres le 1er incrément
        SW   R2, 0(R1)
        LI   R1, LBA
        LI   R2, 0x7E16
        SW   R2, 0(R1)
        SW   R0, 1(R1)
        LI   R1, vars             ; ligne de la table : entree, R1, R2 (3 mots par ligne)
        LW   R2, 0(R1)
        ADD  R4, R2, R2
        ADD  R4, R4, R2
        LI   R3, table
        ADD  R4, R4, R3
        LW   R5, 0(R4)            ; R5 = entree dans dir_next
        LW   R1, 1(R4)            ; R1 et R2 tels que l'attend l'entree
        LW   R2, 2(R4)
        LI   R7, retl
        PUSH R7                   ; comme le PUSH R7 de dir_next
        JALR R3, R5, 0            ; dir_next fera POP R7 ; RET vers retl
retl:   LI   R1, vars
        LW   R2, 0(R1)
        ADD  R4, R2, R2
        ADD  R4, R4, R2
        LI   R3, table
        ADD  R4, R4, R3
        LW   R1, 0(R4)
        CALL ph
        LI   R1, m_clu
        CALL ps
        LI   R1, CLU
        LW   R1, 0(R1)
        CALL ph
        LLI  R1, 13
        CALL pc
        LI   R1, vars
        LW   R2, 0(R1)
        ADDI R2, R2, 1
        SW   R2, 0(R1)
        ADDI R2, R2, -5
        BNE  lp
        LI   R1, m_fin
        CALL ps
        POP  R7
        RET

pc:     PUSH R7
        LLI  R5, 0x10
        JALR R7, R5, 0
        POP  R7
        RET
ps:     PUSH R7
        LLI  R5, 0x12
        JALR R7, R5, 0
        POP  R7
        RET
ph:     PUSH R7
        LLI  R5, 0x13
        JALR R7, R5, 0
        POP  R7
        RET

m_titre: .string "fs_diag8 : entrees intermediaires de dir_next\r"
m_clu:   .string "  clu="
m_fin:   .string "fin\r"
vars:    .word 0
table:   .word 0x06AA, 0, 0
         .word 0x06AC, 0x7EB7, 0
         .word 0x06AE, 0x7EB7, 0x7EBF
         .word 0x06AF, 0, 0
         .word 0x06B0, 0, 0

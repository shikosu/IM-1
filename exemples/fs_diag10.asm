; =============================================================================
;  fs_diag10.asm : une ecriture en A avec le bit 5 ou 7 a 1 abime-t-elle CLU (0x7EB7) ?
;  On ecrit V en A (pile, RAM utilisateur...) quelques instructions apres une ecriture en 0x7EB8,
;  puis on relit CLU. Attendu (emulateur) : clu=0002 partout.
;  ATTENTION : l'ecriture en 0x7FFE / 0x7F00 touche la pile / des variables du moniteur : le programme
;  est fait pour etre lance une fois, puis reset.
; =============================================================================
.org 0x1100
.equ CLU,   0x7EB7

        PUSH R7
        LI   R1, m_titre
        CALL ps
        ; test 0 : ecrire 0x0020 en 0x7FFE, 0 instruction(s) apres une ecriture en 0x7EB8
        LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)            ; CLU = 2
        LI   R5, 0x7FFE
        LI   R2, 0x0020
        SW   R0, 1(R1)            ; ecriture en 0x7EB8 (comme la fin de m32cp)
        SW   R2, 0(R5)            ; l'ecriture suspecte
        LI   R1, m_t0
        CALL etat
        ; test 1 : ecrire 0x0020 en 0x7FFE, 1 instruction(s) apres une ecriture en 0x7EB8
        LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)            ; CLU = 2
        LI   R5, 0x7FFE
        LI   R2, 0x0020
        SW   R0, 1(R1)            ; ecriture en 0x7EB8 (comme la fin de m32cp)
        ADDI R3, R3, 1
        SW   R2, 0(R5)            ; l'ecriture suspecte
        LI   R1, m_t1
        CALL etat
        ; test 2 : ecrire 0x0020 en 0x7FFE, 2 instruction(s) apres une ecriture en 0x7EB8
        LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)            ; CLU = 2
        LI   R5, 0x7FFE
        LI   R2, 0x0020
        SW   R0, 1(R1)            ; ecriture en 0x7EB8 (comme la fin de m32cp)
        ADDI R3, R3, 1
        ADDI R3, R3, 1
        SW   R2, 0(R5)            ; l'ecriture suspecte
        LI   R1, m_t2
        CALL etat
        ; test 3 : ecrire 0x0020 en 0x7FFE, 3 instruction(s) apres une ecriture en 0x7EB8
        LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)            ; CLU = 2
        LI   R5, 0x7FFE
        LI   R2, 0x0020
        SW   R0, 1(R1)            ; ecriture en 0x7EB8 (comme la fin de m32cp)
        ADDI R3, R3, 1
        ADDI R3, R3, 1
        ADDI R3, R3, 1
        SW   R2, 0(R5)            ; l'ecriture suspecte
        LI   R1, m_t3
        CALL etat
        ; test 4 : ecrire 0x0020 en 0x7FFE, 4 instruction(s) apres une ecriture en 0x7EB8
        LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)            ; CLU = 2
        LI   R5, 0x7FFE
        LI   R2, 0x0020
        SW   R0, 1(R1)            ; ecriture en 0x7EB8 (comme la fin de m32cp)
        ADDI R3, R3, 1
        ADDI R3, R3, 1
        ADDI R3, R3, 1
        ADDI R3, R3, 1
        SW   R2, 0(R5)            ; l'ecriture suspecte
        LI   R1, m_t4
        CALL etat
        ; test 5 : ecrire 0x0080 en 0x7FFE, 0 instruction(s) apres une ecriture en 0x7EB8
        LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)            ; CLU = 2
        LI   R5, 0x7FFE
        LI   R2, 0x0080
        SW   R0, 1(R1)            ; ecriture en 0x7EB8 (comme la fin de m32cp)
        SW   R2, 0(R5)            ; l'ecriture suspecte
        LI   R1, m_t5
        CALL etat
        ; test 6 : ecrire 0x0000 en 0x7FFE, 0 instruction(s) apres une ecriture en 0x7EB8
        LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)            ; CLU = 2
        LI   R5, 0x7FFE
        LI   R2, 0x0000
        SW   R0, 1(R1)            ; ecriture en 0x7EB8 (comme la fin de m32cp)
        SW   R2, 0(R5)            ; l'ecriture suspecte
        LI   R1, m_t6
        CALL etat
        ; test 7 : ecrire 0x0020 en 0x6FFE, 0 instruction(s) apres une ecriture en 0x7EB8
        LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)            ; CLU = 2
        LI   R5, 0x6FFE
        LI   R2, 0x0020
        SW   R0, 1(R1)            ; ecriture en 0x7EB8 (comme la fin de m32cp)
        SW   R2, 0(R5)            ; l'ecriture suspecte
        LI   R1, m_t7
        CALL etat
        ; test 8 : ecrire 0x0080 en 0x6FFE, 0 instruction(s) apres une ecriture en 0x7EB8
        LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)            ; CLU = 2
        LI   R5, 0x6FFE
        LI   R2, 0x0080
        SW   R0, 1(R1)            ; ecriture en 0x7EB8 (comme la fin de m32cp)
        SW   R2, 0(R5)            ; l'ecriture suspecte
        LI   R1, m_t8
        CALL etat
        ; test 9 : ecrire 0x0020 en 0x4000, 0 instruction(s) apres une ecriture en 0x7EB8
        LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)            ; CLU = 2
        LI   R5, 0x4000
        LI   R2, 0x0020
        SW   R0, 1(R1)            ; ecriture en 0x7EB8 (comme la fin de m32cp)
        SW   R2, 0(R5)            ; l'ecriture suspecte
        LI   R1, m_t9
        CALL etat
        ; test 10 : ecrire 0x0020 en 0x7F00, 0 instruction(s) apres une ecriture en 0x7EB8
        LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)            ; CLU = 2
        LI   R5, 0x7F00
        LI   R2, 0x0020
        SW   R0, 1(R1)            ; ecriture en 0x7EB8 (comme la fin de m32cp)
        SW   R2, 0(R5)            ; l'ecriture suspecte
        LI   R1, m_t10
        CALL etat
        LI   R1, m_fin
        CALL ps
        POP  R7
        RET

; etat : R1 = texte -> affiche le texte puis " clu=xxxx"
etat:   PUSH R7
        CALL ps
        LI   R1, m_clu
        CALL ps
        LI   R2, CLU
        LW   R1, 0(R2)
        CALL ph
        LLI  R1, 13
        CALL pc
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

m_titre: .string "fs_diag10 : une ecriture avec bit 5/7 abime-t-elle CLU ?\r"
m_clu:   .string " clu="
m_fin:   .string "fin\r"
m_t0: .string "A=7FFE V=0020 n=0"
m_t1: .string "A=7FFE V=0020 n=1"
m_t2: .string "A=7FFE V=0020 n=2"
m_t3: .string "A=7FFE V=0020 n=3"
m_t4: .string "A=7FFE V=0020 n=4"
m_t5: .string "A=7FFE V=0080 n=0"
m_t6: .string "A=7FFE V=0000 n=0"
m_t7: .string "A=6FFE V=0020 n=0"
m_t8: .string "A=6FFE V=0080 n=0"
m_t9: .string "A=4000 V=0020 n=0"
m_t10: .string "A=7F00 V=0020 n=0"

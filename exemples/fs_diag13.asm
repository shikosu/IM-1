; =============================================================================
;  fs_diag13.asm : bissection de m32cp (copie 32 bits CLU -> LBA) avec 0x1420 pousse sur la pile
;  v0 = prelude seul ; v1 = lecture CLU ; v2 = +ecriture LBA ; v3 = +lecture CLU+1 ; v4 = m32cp complet
;  v5 = ecritures seules ; v6 = vrai m32cp du moniteur ; v7 = m32cp en RAM mais ecrit en 0x6000
;  Colonnes : f = fonction, ret = adresse de retour poussee (1400 = temoin), clu / clu+1 / lba apres.
;  Attendu (emulateur) : clu=0002 clu1=0000 partout.
; =============================================================================
.org 0x1100
.equ CLU,   0x7EB7
.equ LBA,   0x7EB5

        PUSH R7
        LI   R1, m_titre
        CALL ps
        LLI  R1, 0
        LLI  R5, 0x15
        JALR R7, R5, 0
        LI   R1, vars
        SW   R0, 0(R1)
lp:     LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)
        SW   R0, 1(R1)
        LI   R1, LBA
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        LI   R1, vars
        LW   R2, 0(R1)
        LI   R3, table
        ADD  R3, R3, R2
        LW   R5, 0(R3)
        LW   R3, 1(R3)
        JALR R4, R3, 0
        LI   R1, vars
        LW   R2, 0(R1)
        LI   R3, table
        ADD  R3, R3, R2
        LW   R1, 0(R3)
        CALL ph
        LI   R1, m_t
        CALL ps
        LI   R1, vars
        LW   R2, 0(R1)
        LI   R3, table
        ADD  R3, R3, R2
        LW   R1, 1(R3)
        ADDI R1, R1, 1
        CALL ph
        LI   R1, m_clu
        CALL ps
        LI   R1, CLU
        LW   R1, 0(R1)
        CALL ph
        LI   R1, m_c1
        CALL ps
        LI   R1, CLU
        LW   R1, 1(R1)
        CALL ph
        LI   R1, m_lba
        CALL ps
        LI   R1, LBA
        LW   R1, 0(R1)
        CALL ph
        LLI  R1, 13
        CALL pc
        LI   R1, vars
        LW   R2, 0(R1)
        ADDI R2, R2, 2
        SW   R2, 0(R1)
        ADDI R2, R2, -20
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

v0:
        PUSH R7
        LI   R1, LBA
        LI   R2, CLU
        LI   R5, 0x03E1
        POP  R7
        RET
v1:
        PUSH R7
        LI   R1, LBA
        LI   R2, CLU
        LI   R5, 0x03E1
        LW   R3, 0(R2)
        POP  R7
        RET
v2:
        PUSH R7
        LI   R1, LBA
        LI   R2, CLU
        LI   R5, 0x03E1
        LW   R3, 0(R2)
        SW   R3, 0(R1)
        POP  R7
        RET
v3:
        PUSH R7
        LI   R1, LBA
        LI   R2, CLU
        LI   R5, 0x03E1
        LW   R3, 0(R2)
        SW   R3, 0(R1)
        LW   R3, 1(R2)
        POP  R7
        RET
v4:
        PUSH R7
        LI   R1, LBA
        LI   R2, CLU
        LI   R5, 0x03E1
        LW   R3, 0(R2)
        SW   R3, 0(R1)
        LW   R3, 1(R2)
        SW   R3, 1(R1)
        POP  R7
        RET
v5:
        PUSH R7
        LI   R1, LBA
        LI   R2, CLU
        LI   R5, 0x03E1
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        POP  R7
        RET
v6:
        PUSH R7
        LI   R1, LBA
        LI   R2, CLU
        LI   R5, 0x03E1
        JALR R7, R5, 0
        POP  R7
        RET
v7:
        PUSH R7
        LI   R1, 0x6000
        LI   R2, CLU
        LI   R5, 0x03E1
        LW   R3, 0(R2)
        SW   R3, 0(R1)
        LW   R3, 1(R2)
        SW   R3, 1(R1)
        POP  R7
        RET

m_titre: .string "fs_diag13 : bissection de m32cp\r"
m_t:     .string " ret="
m_clu:   .string " clu="
m_c1:    .string " clu1="
m_lba:   .string " lba="
m_fin:   .string "fin\r"
vars:    .word 0
table:
        .word v0, 0x141F
        .word v1, 0x141F
        .word v2, 0x141F
        .word v3, 0x141F
        .word v4, 0x141F
        .word v5, 0x141F
        .word v6, 0x141F
        .word v7, 0x141F
        .word v4, 0x13FF
        .word v6, 0x13FF
pad1:
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        JALR R7, R5, 0
        JR   R4
pad2:
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        .word 0
        JALR R7, R5, 0
        JR   R4

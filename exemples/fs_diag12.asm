; =============================================================================
;  fs_diag12.asm : bissection de clu2lba (adresse de retour 0x1420 = cas qui abime CLU)
;  Chaque ligne : f = fonction appelee, r6 = pile utilisee (0 = pile normale), T = adresse du thunk.
;  f=05C5 : vrai clu2lba du moniteur ; f=14xx : copie en RAM tronquee (PUSH/POP, +CP32, +SUBK, +SHL, +ADD32)
;  Attendu (emulateur) : clu=0002 partout. Sur la carte on cherche les lignes avec clu=0022 ou 0082.
; =============================================================================
.org 0x1100
.equ CLU,   0x7EB7
.equ LBA,   0x7EB5
.equ FS_SH, 0x7EA1
.equ FS_DAT,0x7EA7

        PUSH R7
        LI   R1, m_titre
        CALL ps
        LLI  R1, 0                ; op 0 : monter la carte
        LLI  R5, 0x15
        JALR R7, R5, 0
        LI   R1, vars
        SW   R0, 0(R1)
lp:     LI   R1, CLU
        LLI  R2, 2
        SW   R2, 0(R1)
        SW   R0, 1(R1)
        LI   R1, vars
        LW   R2, 0(R1)            ; R2 = 3 * numero de ligne
        LI   R3, table
        ADD  R3, R3, R2
        LW   R5, 0(R3)            ; fonction
        LW   R4, 1(R3)            ; pile (0 = normale)
        LW   R3, 2(R3)            ; debut du thunk
        LI   R1, sv6
        SW   R6, 0(R1)
        TST  R4
        BEQ  nor6
        MOV  R6, R4
nor6:   JALR R4, R3, 0
        LI   R1, sv6
        LW   R6, 0(R1)
        LI   R1, vars
        LW   R2, 0(R1)
        LI   R3, table
        ADD  R3, R3, R2
        LW   R1, 0(R3)
        CALL ph
        LI   R1, m_r6
        CALL ps
        LI   R1, vars
        LW   R2, 0(R1)
        LI   R3, table
        ADD  R3, R3, R2
        LW   R1, 1(R3)
        CALL ph
        LI   R1, m_t
        CALL ps
        LI   R1, vars
        LW   R2, 0(R1)
        LI   R3, table
        ADD  R3, R3, R2
        LW   R1, 2(R3)
        ADDI R1, R1, 1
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
        ADDI R2, R2, 3
        SW   R2, 0(R1)
        ADDI R2, R2, -30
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

; copies en RAM de clu2lba (CALL relatif remplace par LI R5 + JALR R7)
f_p0:   PUSH R7
        POP  R7
        RET
f_p1:   PUSH R7
        LI   R1, LBA
        LI   R2, CLU
        LI   R5, 0x03E1           ; m32cp
        JALR R7, R5, 0
        POP  R7
        RET
f_p2:   PUSH R7
        LI   R1, LBA
        LI   R2, CLU
        LI   R5, 0x03E1
        JALR R7, R5, 0
        LI   R1, LBA
        LLI  R2, 2
        LI   R5, 0x040E           ; m32subk
        JALR R7, R5, 0
        POP  R7
        RET
f_p3:   PUSH R7
        LI   R1, LBA
        LI   R2, CLU
        LI   R5, 0x03E1
        JALR R7, R5, 0
        LI   R1, LBA
        LLI  R2, 2
        LI   R5, 0x040E
        JALR R7, R5, 0
        LI   R1, LBA
        LI   R2, FS_SH
        LW   R2, 0(R2)
        LI   R5, 0x0416           ; m32shl
        JALR R7, R5, 0
        POP  R7
        RET
f_p4:   PUSH R7
        LI   R1, LBA
        LI   R2, CLU
        LI   R5, 0x03E1
        JALR R7, R5, 0
        LI   R1, LBA
        LLI  R2, 2
        LI   R5, 0x040E
        JALR R7, R5, 0
        LI   R1, LBA
        LI   R2, FS_SH
        LW   R2, 0(R2)
        LI   R5, 0x0416
        JALR R7, R5, 0
        LI   R1, LBA
        LI   R2, FS_DAT
        LI   R5, 0x03E6           ; m32add
        JALR R7, R5, 0
        POP  R7
        RET

m_titre: .string "fs_diag12 : bissection de clu2lba\r"
m_r6:    .string " r6="
m_t:     .string " ret="
m_clu:   .string " clu="
m_fin:   .string "fin\r"
vars:    .word 0
sv6:     .word 0
table:
        .word 0x05C5, 0x0000, 0x13FF
        .word 0x05C5, 0x0000, 0x141F
        .word 0x05C5, 0x7000, 0x141F
        .word 0x05C5, 0x5000, 0x141F
        .word f_p0, 0x0000, 0x141F
        .word f_p1, 0x0000, 0x141F
        .word f_p2, 0x0000, 0x141F
        .word f_p3, 0x0000, 0x141F
        .word f_p4, 0x0000, 0x141F
        .word f_p4, 0x0000, 0x13FF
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

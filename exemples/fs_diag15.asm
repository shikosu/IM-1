; =============================================================================
;  fs_diag15.asm : cartographie du defaut « ecriture fantome » de la RAM (BSRAM) de l'IM-1
;  Pour chaque paire (A lue, B ecrite) dans une fenetre de 16 mots (bases 7EA8, 6EA8 ... 2EA8 : memes bits bas que CLU/LBA), on fait :
;     [SCR] = S  (donnee « perimee »)  ;  LW en A  ;  SW en B (valeur D) ; puis on relit la zone.
;  Toute case differente de P (sauf B = D) est une corruption : on affiche  mode a b i valeur.
;  mode 0 : SW R4 (D en registre) ; mode 1 : SW R3 (D = valeur tout juste lue en A, comme m32cp).
;  Attendu (emulateur) : aucune ligne, n=0000 a chaque passe.
; =============================================================================
.org 0x1100
.equ SCR, 0x6FC0

        PUSH R7
        LI   R1, m_titre
        CALL ps
        LI   R1, v_pass
        SW   R0, 0(R1)
lpass:  LI   R3, ptab
        LI   R1, v_pass
        LW   R2, 0(R1)
        ADD  R3, R3, R2
        LW   R4, 0(R3)
        LI   R1, pS
        SW   R4, 0(R1)
        LW   R4, 1(R3)
        LI   R1, pD
        SW   R4, 0(R1)
        LW   R4, 2(R3)
        LI   R1, pP
        SW   R4, 0(R1)
        LI   R1, m_s
        CALL ps
        LI   R1, pS
        LW   R1, 0(R1)
        CALL ph
        LI   R1, m_d
        CALL ps
        LI   R1, pD
        LW   R1, 0(R1)
        CALL ph
        LI   R1, m_p
        CALL ps
        LI   R1, pP
        LW   R1, 0(R1)
        CALL ph
        LLI  R1, 13
        CALL pc
        LI   R1, v_cnt
        SW   R0, 0(R1)
        LI   R1, v_bi
        SW   R0, 0(R1)
lbase:  LI   R3, btab
        LI   R1, v_bi
        LW   R2, 0(R1)
        ADD  R3, R3, R2
        LW   R4, 0(R3)
        LI   R1, v_base
        SW   R4, 0(R1)
        LI   R1, v_a
        SW   R0, 0(R1)
la:     LI   R1, v_b
        SW   R0, 0(R1)
lb:     CALL trial0
        CALL trial1
        LI   R1, v_b
        LW   R2, 0(R1)
        ADDI R2, R2, 1
        SW   R2, 0(R1)
        ADDI R2, R2, -16
        BNE  lb
        LI   R1, v_a
        LW   R2, 0(R1)
        ADDI R2, R2, 1
        SW   R2, 0(R1)
        ADDI R2, R2, -16
        BNE  la
        LI   R1, v_bi
        LW   R2, 0(R1)
        ADDI R2, R2, 1
        SW   R2, 0(R1)
        ADDI R2, R2, -6
        BNE  lbase
        LI   R1, m_n
        CALL ps
        LI   R1, v_cnt
        LW   R1, 0(R1)
        CALL ph
        LLI  R1, 13
        CALL pc
        LI   R1, v_pass
        LW   R2, 0(R1)
        ADDI R2, R2, 3
        SW   R2, 0(R1)
        ADDI R2, R2, -15
        BNE  lpass
        LI   R1, m_fin
        CALL ps
        POP  R7
        RET

; rep : affiche une anomalie (mode R1, a, b, i = sv1[1], valeur = sv1[2]) ; au plus 24 lignes par passe
rep:    PUSH R7
        PUSH R1
        LI   R1, v_cnt
        LW   R2, 0(R1)
        ADDI R2, R2, 1
        SW   R2, 0(R1)
        LLI  R3, 24
        CMP  R2, R3
        BGEU rep_end              ; au-dela de 24 : on compte seulement
        POP  R1
        CALL ph
        LLI  R1, 32
        CALL pc
        LI   R1, v_a
        LW   R1, 0(R1)
        CALL ph
        LLI  R1, 32
        CALL pc
        LI   R1, v_b
        LW   R1, 0(R1)
        CALL ph
        LI   R1, m_i
        CALL ps
        LI   R1, sv1
        LW   R1, 1(R1)
        CALL ph
        LI   R1, m_v
        CALL ps
        LI   R1, sv1
        LW   R1, 2(R1)
        CALL ph
        LLI  R1, 13
        CALL pc
        POP  R7
        RET
rep_end: POP  R1
        POP  R7
        RET

trial0:
        PUSH R7
        LI   R1, v_base
        LW   R1, 0(R1)
        LI   R2, pP
        LW   R2, 0(R2)
        MOV  R3, R1
        LLI  R4, 32
        ADD  R4, R1, R4
cl0:   SW   R2, 0(R3)
        ADDI R3, R3, 1
        CMP  R3, R4
        BNE  cl0
        LI   R2, v_b
        LW   R2, 0(R2)
        ADD  R2, R2, R1           ; R2 = adresse B (ecriture)
        LI   R3, v_a
        LW   R3, 0(R3)
        ADD  R1, R1, R3           ; R1 = adresse A (lecture)
        LI   R4, pD
        LW   R4, 0(R4)            ; R4 = D
        LI   R5, pS
        LW   R5, 0(R5)            ; R5 = S
        LI   R3, SCR
        SW   R5, 0(R3)            ; donnee « perimee » = S
        LW   R3, 0(R1)            ; lecture en A
        SW   R4, 0(R2)           ; ecriture en B
        LI   R1, v_base
        LW   R1, 0(R1)
        LLI  R2, 0
sc0:   LW   R3, 0(R1)            ; valeur reelle
        LI   R4, pP
        LW   R4, 0(R4)            ; attendue = P ...
        LI   R5, v_b
        LW   R5, 0(R5)
        CMP  R2, R5
        BNE  sb0
        LI   R4, pD
        LW   R4, 0(R4)            ; ... sauf en B : D
sb0:   CMP  R3, R4
        BEQ  ok0
        LI   R5, sv1
        SW   R1, 0(R5)
        SW   R2, 1(R5)
        SW   R3, 2(R5)
        LLI  R1, 0
        CALL rep
        LI   R5, sv1
        LW   R1, 0(R5)
        LW   R2, 1(R5)
ok0:   ADDI R1, R1, 1
        ADDI R2, R2, 1
        LLI  R5, 32
        CMP  R2, R5
        BNE  sc0
        POP  R7
        RET

trial1:
        PUSH R7
        LI   R1, v_base
        LW   R1, 0(R1)
        LI   R2, pP
        LW   R2, 0(R2)
        MOV  R3, R1
        LLI  R4, 32
        ADD  R4, R1, R4
cl1:   SW   R2, 0(R3)
        ADDI R3, R3, 1
        CMP  R3, R4
        BNE  cl1
        LI   R2, pD
        LW   R2, 0(R2)
        LI   R3, v_a
        LW   R3, 0(R3)
        ADD  R3, R3, R1
        SW   R2, 0(R3)            ; mode 1 : [A] = D pour que SW R3 ecrive D
        LI   R2, v_b
        LW   R2, 0(R2)
        ADD  R2, R2, R1           ; R2 = adresse B (ecriture)
        LI   R3, v_a
        LW   R3, 0(R3)
        ADD  R1, R1, R3           ; R1 = adresse A (lecture)
        LI   R4, pD
        LW   R4, 0(R4)            ; R4 = D
        LI   R5, pS
        LW   R5, 0(R5)            ; R5 = S
        LI   R3, SCR
        SW   R5, 0(R3)            ; donnee « perimee » = S
        LW   R3, 0(R1)            ; lecture en A
        SW   R3, 0(R2)           ; ecriture en B
        LI   R1, v_base
        LW   R1, 0(R1)
        LLI  R2, 0
sc1:   LW   R3, 0(R1)            ; valeur reelle
        LI   R4, pP
        LW   R4, 0(R4)            ; attendue = P ...
        LI   R5, v_a
        LW   R5, 0(R5)
        CMP  R2, R5
        BNE  sa1
        LI   R4, pD
        LW   R4, 0(R4)
sa1:
        LI   R5, v_b
        LW   R5, 0(R5)
        CMP  R2, R5
        BNE  sb1
        LI   R4, pD
        LW   R4, 0(R4)            ; ... sauf en B : D
sb1:   CMP  R3, R4
        BEQ  ok1
        LI   R5, sv1
        SW   R1, 0(R5)
        SW   R2, 1(R5)
        SW   R3, 2(R5)
        LLI  R1, 1
        CALL rep
        LI   R5, sv1
        LW   R1, 0(R5)
        LW   R2, 1(R5)
ok1:   ADDI R1, R1, 1
        ADDI R2, R2, 1
        LLI  R5, 32
        CMP  R2, R5
        BNE  sc1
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

m_titre: .string "fs_diag15 : cartographie des ecritures fantomes\r"
m_s:     .string "S="
m_d:     .string " D="
m_p:     .string " P="
m_n:     .string " n="
m_i:     .string " i="
m_v:     .string " val="
m_fin:   .string "fin\r"
v_pass:  .word 0
v_bi:    .word 0
v_base:  .word 0
v_a:     .word 0
v_b:     .word 0
v_cnt:   .word 0
pS:      .word 0
pD:      .word 0
pP:      .word 0
sv1:     .word 0, 0, 0
btab:    .word 0x7EA8, 0x6EA8, 0x5EA8, 0x4EA8, 0x3EA8, 0x2EA8
ptab:    .word 0xFFFF, 0x0000, 0x0000
         .word 0x1420, 0x0002, 0x0000
         .word 0x0020, 0x0002, 0x0000
         .word 0xFFFF, 0xFFFF, 0x0000
         .word 0x0000, 0x0002, 0x0000

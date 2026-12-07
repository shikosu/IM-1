; =============================================================================
;  fs_diag17.asm : la donnee perimee compte-t-elle a la LECTURE de A ou juste avant l'ECRITURE de B ?
;  Meme balayage que diag16 (toutes les paires A/B d'une fenetre de 16 mots, compteurs par base).
;  Sequences (S = ecriture de la donnee perimee S loin, Z = ecriture de 0000 loin, A = lecture en A,
;  B = ecriture en B, R = lecture loin) :
;    n0 S A B      n1 S Z A B      n2 Z A S B      n3 S A S B      n4 S A Z B      n5 S A R B
;  Attendu (emulateur) : tous les compteurs a 0000.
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
        LI   R1, v_bi
        SW   R0, 0(R1)
lbase:  LI   R3, btab
        LI   R1, v_bi
        LW   R2, 0(R1)
        ADD  R3, R3, R2
        LW   R4, 0(R3)
        LI   R1, v_base
        SW   R4, 0(R1)
        LI   R1, cnt
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        SW   R0, 2(R1)
        SW   R0, 3(R1)
        SW   R0, 4(R1)
        SW   R0, 5(R1)
        LI   R1, v_a
        SW   R0, 0(R1)
la:     LI   R1, v_b
        SW   R0, 0(R1)
lb:
        CALL t0
        CALL t1
        CALL t2
        CALL t3
        CALL t4
        CALL t5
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
        LI   R1, m_b
        CALL ps
        LI   R1, v_base
        LW   R1, 0(R1)
        CALL ph
        LI   R1, m_c
        CALL ps
        LI   R1, cnt
        LW   R1, 0(R1)
        CALL ph
        LLI  R1, 32
        CALL pc
        LI   R1, cnt
        LW   R1, 1(R1)
        CALL ph
        LLI  R1, 32
        CALL pc
        LI   R1, cnt
        LW   R1, 2(R1)
        CALL ph
        LLI  R1, 32
        CALL pc
        LI   R1, cnt
        LW   R1, 3(R1)
        CALL ph
        LLI  R1, 32
        CALL pc
        LI   R1, cnt
        LW   R1, 4(R1)
        CALL ph
        LLI  R1, 32
        CALL pc
        LI   R1, cnt
        LW   R1, 5(R1)
        CALL ph
        LLI  R1, 32
        CALL pc
        LLI  R1, 13
        CALL pc
        LI   R1, v_bi
        LW   R2, 0(R1)
        ADDI R2, R2, 1
        SW   R2, 0(R1)
        ADDI R2, R2, -7
        BNE  lbase
        LI   R1, v_pass
        LW   R2, 0(R1)
        ADDI R2, R2, 2
        SW   R2, 0(R1)
        ADDI R2, R2, -6
        BNE  lpass
        LI   R1, m_fin
        CALL ps
        POP  R7
        RET

; clr : zone (32 mots) remise a 0
clr:    LI   R1, v_base
        LW   R1, 0(R1)
        MOV  R3, R1
        LLI  R4, 32
        ADD  R4, R1, R4
cl:     SW   R0, 0(R3)
        ADDI R3, R3, 1
        CMP  R3, R4
        BNE  cl
        RET

; prep : R1 = adresse A, R2 = adresse B, R4 = D, R5 = S
prep:   LI   R1, v_base
        LW   R1, 0(R1)
        LI   R2, v_b
        LW   R2, 0(R2)
        ADD  R2, R2, R1
        LI   R3, v_a
        LW   R3, 0(R3)
        ADD  R1, R1, R3
        LI   R4, pD
        LW   R4, 0(R4)
        LI   R5, pS
        LW   R5, 0(R5)
        RET

; scan : compare la zone a l'attendu (0 partout, sauf B = D quand v_wr = 1) ; compte dans cnt[v_k]
scan:   LI   R1, v_base
        LW   R1, 0(R1)
        LLI  R2, 0
sc:     LW   R3, 0(R1)
        LLI  R4, 0
        LI   R5, v_wr
        LW   R5, 0(R5)
        TST  R5
        BEQ  nw
        LI   R5, v_b
        LW   R5, 0(R5)
        CMP  R2, R5
        BNE  nw
        LI   R4, pD
        LW   R4, 0(R4)
nw:     CMP  R3, R4
        BEQ  ok
        LI   R5, v_k
        LW   R5, 0(R5)
        LI   R4, cnt
        ADD  R4, R4, R5
        LW   R5, 0(R4)
        ADDI R5, R5, 1
        SW   R5, 0(R4)
ok:     ADDI R1, R1, 1
        ADDI R2, R2, 1
        LLI  R5, 32
        CMP  R2, R5
        BNE  sc
        RET

t0:     PUSH R7
        LI   R3, v_k
        LLI  R4, 0
        SW   R4, 0(R3)
        LI   R3, v_wr
        LLI  R4, 1
        SW   R4, 0(R3)
        CALL clr
        CALL prep
        LI   R3, SCR
        SW   R5, 0(R3)            ; S : donnee perimee (ecriture RAM loin)
        LW   R3, 0(R1)            ; A : lecture en A
        SW   R4, 0(R2)            ; B : ecriture en B
        CALL scan
        POP  R7
        RET

t1:     PUSH R7
        LI   R3, v_k
        LLI  R4, 1
        SW   R4, 0(R3)
        LI   R3, v_wr
        LLI  R4, 1
        SW   R4, 0(R3)
        CALL clr
        CALL prep
        LI   R3, SCR
        SW   R5, 0(R3)            ; S : donnee perimee (ecriture RAM loin)
        LI   R3, SCR
        SW   R0, 0(R3)            ; Z : ecriture de 0000 (loin) -> le bus d_wdata repasse a 0
        LW   R3, 0(R1)            ; A : lecture en A
        SW   R4, 0(R2)            ; B : ecriture en B
        CALL scan
        POP  R7
        RET

t2:     PUSH R7
        LI   R3, v_k
        LLI  R4, 2
        SW   R4, 0(R3)
        LI   R3, v_wr
        LLI  R4, 1
        SW   R4, 0(R3)
        CALL clr
        CALL prep
        LI   R3, SCR
        SW   R0, 0(R3)            ; Z : ecriture de 0000 (loin) -> le bus d_wdata repasse a 0
        LW   R3, 0(R1)            ; A : lecture en A
        LI   R3, SCR
        SW   R5, 0(R3)            ; S : donnee perimee (ecriture RAM loin)
        SW   R4, 0(R2)            ; B : ecriture en B
        CALL scan
        POP  R7
        RET

t3:     PUSH R7
        LI   R3, v_k
        LLI  R4, 3
        SW   R4, 0(R3)
        LI   R3, v_wr
        LLI  R4, 1
        SW   R4, 0(R3)
        CALL clr
        CALL prep
        LI   R3, SCR
        SW   R5, 0(R3)            ; S : donnee perimee (ecriture RAM loin)
        LW   R3, 0(R1)            ; A : lecture en A
        LI   R3, SCR
        SW   R5, 0(R3)            ; S : donnee perimee (ecriture RAM loin)
        SW   R4, 0(R2)            ; B : ecriture en B
        CALL scan
        POP  R7
        RET

t4:     PUSH R7
        LI   R3, v_k
        LLI  R4, 4
        SW   R4, 0(R3)
        LI   R3, v_wr
        LLI  R4, 1
        SW   R4, 0(R3)
        CALL clr
        CALL prep
        LI   R3, SCR
        SW   R5, 0(R3)            ; S : donnee perimee (ecriture RAM loin)
        LW   R3, 0(R1)            ; A : lecture en A
        LI   R3, SCR
        SW   R0, 0(R3)            ; Z : ecriture de 0000 (loin) -> le bus d_wdata repasse a 0
        SW   R4, 0(R2)            ; B : ecriture en B
        CALL scan
        POP  R7
        RET

t5:     PUSH R7
        LI   R3, v_k
        LLI  R4, 5
        SW   R4, 0(R3)
        LI   R3, v_wr
        LLI  R4, 1
        SW   R4, 0(R3)
        CALL clr
        CALL prep
        LI   R3, SCR
        SW   R5, 0(R3)            ; S : donnee perimee (ecriture RAM loin)
        LW   R3, 0(R1)            ; A : lecture en A
        LI   R3, SCR
        LW   R3, 0(R3)            ; R : lecture loin
        SW   R4, 0(R2)            ; B : ecriture en B
        CALL scan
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

m_titre: .string "fs_diag17 : moment critique de la donnee perimee (n0..n5)\r"
m_s:     .string "S="
m_d:     .string " D="
m_b:     .string " base="
m_c:     .string " :"
m_fin:   .string "fin\r"
v_pass:  .word 0
v_bi:    .word 0
v_base:  .word 0
v_a:     .word 0
v_b:     .word 0
v_k:     .word 0
v_wr:    .word 0
pS:      .word 0
pD:      .word 0
cnt:     .word 0, 0, 0, 0, 0, 0
btab:    .word 0x7EA8, 0x6EA8, 0x5EA8, 0x4EA8, 0x3EA8, 0x2EA8, 0x1EA8
ptab:    .word 0xFFFF, 0x0000
         .word 0xFFFF, 0xFFFF
         .word 0x1420, 0x0002

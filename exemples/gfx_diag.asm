; =============================================================================
;  gfx_diag.asm : DIAGNOSTIC du compteur de paquets GFX_CNT (rapport 16 §28.6)
;  (aucun texte affiche ne contient « > » suivi d'une espace : im1send.py et l'emulateur y verraient l'invite du moniteur)
;
;  A lancer quand gfx_link_test ne trouve QUE des erreurs « GFX_CNT paquets d'une passe ». Il dit laquelle des trois pannes c'est :
;    REMISE A ZERO   : la carte graphique a recu un reset parasite (fil RST_N 73, masse) : ses registres sont revenus a 0
;    LECTURE FAUSSE  : une seule lecture fausse, la suivante est juste (fils AD, ACK, bruit)
;    COMPTEUR SAUTE  : le compteur lui-meme a change sans raison (horloge CLK 77 : rebonds, deux fronts pour un)
;  Phase 1 : NA x 65 536 lectures de GFX_CNT seules (chaque lecture se compte elle-meme : +1 a chaque fois).
;  Phase 2 : NB x 65 536 fois 8 ecritures de GFX_TEST puis une lecture de GFX_CNT (+9 a chaque fois).
;  Temoins : GFX_TEST = 5AA5 et GWIN_BANK = 0155 doivent survivre ; un reset les remet a 0000.
;  Lancer : python3 outils/im1send.py exemples/gfx_diag.asm -p PORT --follow     (environ 5 s)
; =============================================================================
.org 0x1100
.equ STAT,   0xF0F0           ; LINK_STAT : [2] carte graphique prete, [3] delai depasse (efface a la lecture)
.equ GFX,    0xF0A0           ; +5 GFX_TEST, +6 GFX_CNT, +7 GFX_ERR, +8 GWIN_BANK
.equ NA,     32               ; tours de la phase 1
.equ NB,     8                ; tours de la phase 2
.equ NREP,   0                ; repetitions par tour (0 = 65 536)
.equ NDET,   8                ; anomalies detaillees par phase

        PUSH R7
        LI   R1, m_titre
        CALL ps
        LI   R2, STAT
        LW   R1, 0(R2)
        LLI  R3, 4
        AND  R1, R1, R3
        BNE  la
        LI   R1, m_abs
        CALL ps
        POP  R7
        RET
la:     LI   R2, vars
        SW   R0, 9(R2)            ; total des anomalies

; ---- phase 1 : lectures seules ----
        LLI  R1, 1
        LLI  R3, NA
        CALL debut
p1_t:   LI   R4, GFX
        LW   R1, 6(R4)            ; R1 = valeur precedente
        LI   R2, NREP
p1_l:   LW   R3, 6(R4)
        SUB  R5, R3, R1
        DEC  R5                   ; ecart attendu : 1
        BEQ  p1_ok
        CALL anom                 ; R1 = precedente, R3 = lue ; garde R2, R4
        MOV  R3, R1
p1_ok:  MOV  R1, R3
        DEC  R2
        BNE  p1_l
        CALL tour
        BNE  p1_t
        CALL bilan

; ---- phase 2 : 8 ecritures puis une lecture ----
        LLI  R1, 9
        LLI  R3, NB
        CALL debut
p2_t:   LI   R4, GFX
        LW   R1, 6(R4)
        LI   R2, NREP
p2_l:   LI   R3, 0xA55A
        LI   R5, 0x5AA5
        SW   R3, 5(R4)
        SW   R5, 5(R4)
        SW   R3, 5(R4)
        SW   R5, 5(R4)
        SW   R3, 5(R4)
        SW   R5, 5(R4)
        SW   R3, 5(R4)
        SW   R5, 5(R4)
        LW   R3, 6(R4)
        SUB  R5, R3, R1
        ADDI R5, R5, -9           ; ecart attendu : 9
        BEQ  p2_ok
        CALL anom
        MOV  R3, R1
p2_ok:  MOV  R1, R3
        DEC  R2
        BNE  p2_l
        CALL tour
        BNE  p2_t
        CALL bilan

; ---- resultat ----
        LI   R1, m_err
        CALL ps
        LI   R2, GFX
        LW   R1, 7(R2)
        CALL ph
        LI   R1, m_stat
        CALL ps
        LI   R2, STAT
        LW   R1, 0(R2)
        CALL ph
        CALL nl
        LI   R2, vars
        LW   R3, 9(R2)
        LI   R1, m_ok
        CMP  R3, R0
        BEQ  fin
        LI   R1, m_ko
fin:    CALL ps
        POP  R7
        RET

; ---- debut : R1 = ecart attendu, R3 = nombre de tours ; compteurs a 0, temoins ecrits ----
debut:  LI   R2, vars
        SW   R1, 0(R2)
        SW   R3, 1(R2)
        SW   R0, 2(R2)            ; remises a zero
        SW   R0, 3(R2)            ; lectures fausses
        SW   R0, 4(R2)            ; compteur saute
        SW   R0, 5(R2)            ; anomalies detaillees
temoin: LI   R2, GFX              ; (aussi appele par anom)
        LI   R3, 0x5AA5
        SW   R3, 5(R2)
        LI   R3, 0x0155
        SW   R3, 8(R2)
        RET

; ---- tour : un tour de moins ; Z = 1 quand c'est fini ----
tour:   LI   R2, vars
        LW   R1, 1(R2)
        DEC  R1
        SW   R1, 1(R2)
        CMP  R1, R0
        RET

; ---- anom : R1 = valeur precedente a, R3 = valeur lue b. Classe l'anomalie, la note, remet les temoins ;
;      rend R1 = GFX_CNT relu (nouvelle base). Garde R2 et R4 ----
anom:   PUSH R7
        PUSH R2
        PUSH R4
        LI   R2, vars
        SW   R1, 6(R2)            ; a
        SW   R3, 7(R2)            ; b
        LLI  R3, 200              ; attente (environ 1 000 cycles) : apres un reset la carte n'est prete qu'au bout de 20 cycles
an_w:   DEC  R3
        BNE  an_w
        LI   R4, GFX
        LW   R1, 6(R4)
        SW   R1, 8(R2)            ; c : GFX_CNT relu
        LW   R1, 5(R4)
        SW   R1, 10(R2)           ; GFX_TEST
        LW   R3, 8(R4)
        SW   R3, 11(R2)           ; GWIN_BANK
        ; un temoin a 0 : reset
        CMP  R1, R0
        BEQ  an_rz
        CMP  R3, R0
        BEQ  an_rz
        ; b <= ecart alors que a etait loin de 0 : reset aussi (en phase 2 GFX_TEST vient d'etre reecrit)
        LW   R1, 7(R2)
        LW   R3, 0(R2)
        CMP  R3, R1
        BLTU an_nz                ; ecart < b
an_rz:  LLI  R1, 2
        B    an_cl
an_nz:  ; c = a + ecart + 1 : le compteur est juste, c'est la lecture b qui etait fausse
        LW   R1, 6(R2)
        ADD  R1, R1, R3
        INC  R1
        LW   R3, 8(R2)
        CMP  R1, R3
        BNE  an_cs
        LLI  R1, 3
        B    an_cl
an_cs:  LLI  R1, 4
an_cl:  SW   R1, 12(R2)           ; classe = case du compteur dans vars
        ADD  R1, R1, R2
        LW   R3, 0(R1)
        INC  R3
        BEQ  an_sat
        SW   R3, 0(R1)
an_sat: LLI  R1, 1
        SW   R1, 9(R2)
        LW   R1, 5(R2)            ; detail : NDET premieres
        LLI  R3, NDET
        CMP  R1, R3
        BGEU an_fin
        ADDI R3, R1, 1
        SW   R3, 5(R2)
        ADD  R3, R1, R1
        ADD  R3, R3, R1
        ADD  R3, R3, R3           ; 6 mots par anomalie
        LI   R1, det
        ADD  R3, R3, R1
        LW   R1, 12(R2)
        SW   R1, 0(R3)
        LW   R1, 6(R2)
        SW   R1, 1(R3)
        LW   R1, 7(R2)
        SW   R1, 2(R3)
        LW   R1, 8(R2)
        SW   R1, 3(R3)
        LW   R1, 10(R2)
        SW   R1, 4(R3)
        LW   R1, 11(R2)
        SW   R1, 5(R3)
an_fin: CALL temoin
        LI   R4, GFX
        LW   R1, 6(R4)
        POP  R4
        POP  R2
        POP  R7
        RET

; ---- bilan : les trois compteurs, puis le detail ----
bilan:  PUSH R7
        LI   R1, m_ph
        CALL ps
        LI   R2, vars
        LW   R1, 0(R2)
        CALL ph
        LI   R1, m_rz
        CALL ps
        LI   R2, vars
        LW   R1, 2(R2)
        CALL ph
        LI   R1, m_lf
        CALL ps
        LI   R2, vars
        LW   R1, 3(R2)
        CALL ph
        LI   R1, m_cs
        CALL ps
        LI   R2, vars
        LW   R1, 4(R2)
        CALL ph
        CALL nl
        LI   R4, det
bi_lp:  LI   R2, vars
        LW   R1, 5(R2)
        CMP  R1, R0
        BEQ  bi_end
        DEC  R1
        SW   R1, 5(R2)
        LI   R1, m_det
        CALL ps
        LW   R1, 0(R4)
        CALL ph
        LI   R1, m_a
        CALL ps
        LW   R1, 1(R4)
        CALL ph
        LI   R1, m_b
        CALL ps
        LW   R1, 2(R4)
        CALL ph
        LI   R1, m_c
        CALL ps
        LW   R1, 3(R4)
        CALL ph
        LI   R1, m_t
        CALL ps
        LW   R1, 4(R4)
        CALL ph
        LI   R1, m_k
        CALL ps
        LW   R1, 5(R4)
        CALL ph
        CALL nl
        ADDI R4, R4, 6
        B    bi_lp
bi_end: POP  R7
        RET

; ---- appels du moniteur (putc 0x10, puts 0x12, print_hex16 0x13) ; R4 garde ----
ps:     PUSH R7
        PUSH R4
        LLI  R5, 0x12
        JALR R7, R5, 0
        POP  R4
        POP  R7
        RET
ph:     PUSH R7
        PUSH R4
        LLI  R5, 0x13
        JALR R7, R5, 0
        POP  R4
        POP  R7
        RET
nl:     PUSH R7
        PUSH R4
        LLI  R1, 0x0D
        LLI  R5, 0x10
        JALR R7, R5, 0
        POP  R4
        POP  R7
        RET

m_titre: .string "Diagnostic de GFX_CNT (rapport 16)\r"
m_abs:   .string "Carte graphique ABSENTE\r"
m_ph:    .string "ecart attendu "
m_rz:    .string " : REMISE A ZERO "
m_lf:    .string "  LECTURE FAUSSE "
m_cs:    .string "  COMPTEUR SAUTE "
m_det:   .string "  type "
m_a:     .string "  avant "
m_b:     .string "  lu "
m_c:     .string "  relu "
m_t:     .string "  GFX_TEST "
m_k:     .string "  GWIN_BANK "
m_err:   .string "GFX_ERR = "
m_stat:  .string "  LINK_STAT = "
m_ok:    .string "RESULTAT : OK, aucune anomalie\r"
m_ko:    .string "RESULTAT : ECHEC (type 2 = remise a zero, 3 = lecture fausse, 4 = compteur saute)\r"

; ---- variables : +0 ecart attendu, +1 tours restants, +2 remises a zero, +3 lectures fausses, +4 compteur saute,
;      +5 anomalies detaillees, +6 a, +7 b, +8 c, +9 au moins une anomalie, +10 GFX_TEST, +11 GWIN_BANK, +12 classe
vars:    .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
det:     .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
         .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
         .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
         .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0

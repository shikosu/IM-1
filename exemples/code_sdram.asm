; =============================================================================
;  code_sdram.asm : DU CODE EXÉCUTÉ EN SDRAM (nouveau cœur, rapport 03 d'Irchystem §3)
;
;  0. Quel cœur ? 25 000 tours de ADDI / BNE : 6 ms sur l'ancien cœur, 2 ms sur le nouveau. Ancien cœur : le code ne peut pas
;     être en SDRAM, le programme le dit et s'arrête.
;  1. Copie la routine r_som (en RAM) dans la SDRAM : BANK1 = 100, fenêtre 0xC000 (la seule où le code peut s'exécuter) ; l'appelle là-bas (JALR) : elle écrit
;     « bonjour depuis la SDRAM » (appel du moniteur DEPUIS la SDRAM) et calcule 1 000 × pas, pas = 1.
;  2. Change une instruction de la copie en SDRAM (le pas passe à 3, par un SW dans la fenêtre) et l'appelle encore :
;     elle doit rendre 3 000 (le cache d'instructions oublie la ligne écrite).
;  3. Même boucle (60 000 tours, 10 fois) en RAM puis en SDRAM : durées (TIMER_MS), elles doivent être voisines
;     (une fois en cache, le code en SDRAM va aussi vite qu'en RAM).
;  Puis « RESULTAT : OK » ou « RESULTAT : ECHEC ». BANK1 est remis comme avant. Écran et UART.
;  Lancer : « run codesdr.imx » (fabriqué par python3 outils/mkimx.py exemples/code_sdram.asm CODESDR.IMX).
; =============================================================================
.org 0x1100
.equ TIMER, 0xF020
.equ BANK1, 0xF061
.equ WIN1,  0xC000
.equ VARS,  0x6000            ; +0 erreurs, +1 BANK1 d'avant, +2 heure de départ, +3 durée en RAM
        PUSH R7
        LI   R1, m_titre
        CALL ps
        LI   R2, VARS
        SW   R0, 0(R2)
        LI   R1, BANK1
        LW   R1, 0(R1)
        SW   R1, 1(R2)
; ---- 0. quel cœur ? ----
        CALL t_dep
        LI   R1, 25000
c0_l:   ADDI R1, R1, -1
        BNE  c0_l
        CALL t_dur                ; R1 = ms
        LLI  R2, 4
        CMP  R1, R2
        BLTU c0_ok
        LI   R1, m_ancien
        CALL ps
        POP  R7
        RET
c0_ok:  LI   R1, m_nouveau
        CALL ps
; ---- 1. copie dans la SDRAM et appel ----
        LI   R1, BANK1
        LLI  R2, 100
        SW   R2, 0(R1)            ; BANK1 = 100
        LI   R1, r_som
        LI   R2, WIN1
        LI   R3, r_fin
cp_l:   LW   R4, 0(R1)
        SW   R4, 0(R2)
        ADDI R1, R1, 1
        ADDI R2, R2, 1
        CMP  R1, R3
        BNE  cp_l
        LI   R1, m_e1
        CALL ps
        LI   R1, 1000
        LI   R5, WIN1
        JALR R7, R5, 0            ; r_som EN SDRAM
        LI   R2, 1000
        CALL verif
; ---- 2. une instruction changée en SDRAM ----
        LI   R1, m_e2
        CALL ps
        LI   R1, r_pas
        LW   R2, 0(R1)            ; « LLI R3, 1 »
        ADDI R2, R2, 2            ; « LLI R3, 3 »
        LI   R3, r_som
        SUB  R1, R1, R3
        LI   R3, WIN1
        ADD  R1, R1, R3
        SW   R2, 0(R1)            ; écrit dans la copie en SDRAM
        LI   R1, 1000
        LI   R5, WIN1
        JALR R7, R5, 0
        LI   R2, 3000
        CALL verif
; ---- 3. vitesse : RAM puis SDRAM ----
        LI   R1, m_e3
        CALL ps
        CALL t_dep
        LLI  R4, 10
v1_l:   PUSH R4
        LI   R1, 60000
        CALL r_som                ; en RAM
        POP  R4
        ADDI R4, R4, -1
        BNE  v1_l
        CALL t_dur
        LI   R2, VARS
        SW   R1, 3(R2)
        CALL pdec
        LI   R1, m_e3b
        CALL ps
        CALL t_dep
        LLI  R4, 10
v2_l:   PUSH R4
        LI   R1, 60000
        LI   R5, WIN1
        JALR R7, R5, 0            ; en SDRAM
        POP  R4
        ADDI R4, R4, -1
        BNE  v2_l
        CALL t_dur
        PUSH R1
        CALL pdec
        LI   R1, m_ms
        CALL ps
        POP  R1                   ; SDRAM : au plus 10 % de plus qu'en RAM
        LI   R2, VARS
        LW   R3, 3(R2)
        SUB  R1, R1, R3
        BLT  v_ok
        LLI  R2, 10
        MUL  R1, R1, R2
        CMP  R1, R3
        BLTU v_ok
        BEQ  v_ok
        LI   R2, VARS
        LW   R1, 0(R2)
        ADDI R1, R1, 1
        SW   R1, 0(R2)
        LI   R1, m_lent
        CALL ps
v_ok:
; ---- fin ----
        LI   R2, VARS
        LW   R1, 1(R2)
        LI   R3, BANK1
        SW   R1, 0(R3)            ; BANK1 comme avant
        LW   R1, 0(R2)
        TST  R1
        BNE  f_ko
        LI   R1, m_ok
        J    f_fin
f_ko:   LI   R1, m_ko
f_fin:  CALL ps
        POP  R7
        RET

; verif : R1 = rendu, R2 = attendu : écrit « = n OK » ou « = n ECHEC (attendu m) ». Détruit R1-R5.
verif:  PUSH R7
        PUSH R2
        PUSH R1
        LI   R1, m_egal
        CALL ps
        POP  R1
        CALL pdec
        POP  R2
        LI   R1, VARS
        LW   R1, 4(R1)            ; (pdec a laissé le nombre écrit en VARS+4)
        CMP  R1, R2
        BNE  vf_ko
        LI   R1, m_bon
        CALL ps
        POP  R7
        RET
vf_ko:  PUSH R2
        LI   R2, VARS
        LW   R1, 0(R2)
        ADDI R1, R1, 1
        SW   R1, 0(R2)
        LI   R1, m_att
        CALL ps
        POP  R1
        CALL pdec
        LI   R1, m_par
        CALL ps
        POP  R7
        RET

; ---- r_som : COPIÉE en SDRAM. R1 = n → R1 = n × pas ; écrit le message la 1re fois (n = 1000). Indépendante de sa place :
;      sauts relatifs seulement ; le message et la pile sont en RAM. Détruit R1-R5. ----
r_som:  PUSH R7
r_pas:  LLI  R3, 1                ; pas (changé en SDRAM par l'étape 2)
        LI   R4, 1000
        CMP  R1, R4
        BNE  rs_c
        PUSH R1
        PUSH R3
        LI   R1, m_bonj
        LLI  R5, 0x12
        JALR R7, R5, 0            ; puts du moniteur, appelé depuis la SDRAM
        POP  R3
        POP  R1
rs_c:   MOV  R2, R0
rs_l:   ADD  R2, R2, R3
        ADDI R1, R1, -1
        BNE  rs_l
        MOV  R1, R2
        POP  R7
        RET
r_fin:

; t_dep : attend le changement de milliseconde, puis garde l'heure (VARS+2). Détruit R1-R3.
t_dep:  LI   R2, TIMER
        LW   R1, 0(R2)
td_l:   LW   R3, 0(R2)
        CMP  R3, R1
        BEQ  td_l
        LI   R1, VARS
        SW   R3, 2(R1)
        RET
; t_dur : R1 = millisecondes depuis t_dep. Détruit R2.
t_dur:  LI   R1, TIMER
        LW   R1, 0(R1)
        LI   R2, VARS
        LW   R2, 2(R2)
        SUB  R1, R1, R2
        RET

; pdec : écrit R1 en décimal, et le garde en VARS+4. Détruit R1-R5.
pdec:   PUSH R7
        LI   R2, VARS
        SW   R1, 4(R2)
        LI   R2, VARS+8
        MOV  R3, R2
pd_l:   LLI  R4, 10
        REMU R5, R1, R4
        DIVU R1, R1, R4
        LLI  R4, 0x30
        ADD  R5, R5, R4
        SW   R5, 0(R3)
        ADDI R3, R3, 1
        TST  R1
        BNE  pd_l
pd_o:   ADDI R3, R3, -1
        LW   R1, 0(R3)
        PUSH R3
        LLI  R5, 0x10
        JALR R7, R5, 0
        POP  R3
        LI   R2, VARS+8
        CMP  R3, R2
        BNE  pd_o
        POP  R7
        RET
ps:     PUSH R7
        LLI  R5, 0x12
        JALR R7, R5, 0
        POP  R7
        RET

m_titre:   .string "CODE EN SDRAM (nouveau coeur)\r"
m_ancien:  .string "ancien coeur : le code ne peut pas etre en SDRAM. Charger cpu_rapide_vid1.fs\r"
m_nouveau: .string "nouveau coeur\r"
m_e1:      .string "1. routine copiee en SDRAM (banque 100), appel : "
m_bonj:    .string "bonjour depuis la SDRAM\r"
m_e2:      .string "2. une instruction changee en SDRAM, appel : "
m_e3:      .string "3. 60 000 tours x 10 : en RAM "
m_e3b:     .string " ms, en SDRAM "
m_ms:      .string " ms\r"
m_lent:    .string "   ECHEC : en SDRAM, plus de 10 % plus lent qu'en RAM\r"
m_egal:    .string "   resultat = "
m_bon:     .string " OK\r"
m_att:     .string " ECHEC (attendu "
m_par:     .string ")\r"
m_ok:      .string "RESULTAT : OK\r"
m_ko:      .string "RESULTAT : ECHEC\r"

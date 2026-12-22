; =============================================================================
;  snip.asm : test du SON seul avec de la vraie musique prise dans la mémoire (généré par outils/gen_snip.py)
;    1 = musique telle quelle      2 = échantillons de chaque mot échangés
;    3 = aigus coupés (2 kHz)      4 = note pure 492 Hz
;    5 = la musique (mode 1) par PETITS BLOCS : le CPU ne fait presque rien pendant que ça joue
;    6 = mélodie synthétique propre (6 notes pures)         autre touche = arrêt
; =============================================================================
.org 0x1100
.equ VAR,  0x6000               ; VAR = adresse de début du morceau en cours ; VAR+1 = 1 si mode 5 (blocs)
.equ VOLC, 0x13                 ; PLAY + AMP + volume ÷2

        PUSH R7
        LI   R1, texte
        LLI  R5, 0x12           ; puts du moniteur
        JALR R7, R5, 0
        LI   R4, 0xF070         ; R4 = registres du son
        LI   R3, t1             ; R3 = adresse du mot suivant
        LI   R5, t1_end         ; R5 = fin du morceau
        LI   R2, VAR
        SW   R3, 0(R2)
        SW   R0, 1(R2)         ; pas en mode blocs
        LLI  R1, 0x82
        SW   R1, 0(R4)          ; FIFO vidée, ampli allumé, pas de lecture
main:   LW   R1, 2(R4)          ; AUD_STAT
        LI   R2, 0x07FF
        AND  R1, R1, R2         ; nombre de mots dans la FIFO
        LI   R2, 800
        CMP  R1, R2
        BGEU nopush
        LW   R2, 0(R3)          ; mot suivant du morceau
        SW   R2, 1(R4)          ; AUD_DATA
        ADDI R3, R3, 1
        CMP  R3, R5
        BNE  nopush
        LI   R2, VAR
        LW   R3, 0(R2)          ; fin du morceau : on reprend au début
nopush: LW   R1, 2(R4)
        LI   R2, 0x07FF
        AND  R1, R1, R2
        LI   R2, 512
        CMP  R1, R2
        BLTU key                ; pas encore 512 mots : on attend avant de jouer
        LI   R2, VOLC
        SW   R2, 0(R4)          ; PLAY + AMP + volume
key:    LI   R2, 0xF000
        LW   R1, 0(R2)          ; KBD_STATUS
        ADDI R2, R0, 1
        AND  R1, R1, R2
        BEQ  main               ; pas de touche
keyrd:  LI   R2, 0xF000
        LW   R1, 1(R2)          ; KBD_DATA : consomme la touche
        LLI  R2, 0xFF
        AND  R1, R1, R2         ; code HID
        TST  R1
        BNE  kdisp
        LI   R2, VAR
        LW   R2, 1(R2)
        TST  R2
        BNE  bst                ; code 0 : on ignore (en mode blocs on y retourne)
        J    main
kdisp:
        LLI  R2, 0x1E           ; touche 1
        CMP  R1, R2
        BEQ  m1
        LLI  R2, 0x1F           ; touche 2
        CMP  R1, R2
        BEQ  m2
        LLI  R2, 0x20           ; touche 3
        CMP  R1, R2
        BEQ  m3
        LLI  R2, 0x21           ; touche 4
        CMP  R1, R2
        BEQ  m4
        LLI  R2, 0x22           ; touche 5
        CMP  R1, R2
        BEQ  m5
        LLI  R2, 0x23           ; touche 6
        CMP  R1, R2
        BEQ  m6
        LLI  R1, 0x80
        SW   R1, 0(R4)          ; arrêt : son éteint
        POP  R7
        RET
m1:     LI   R3, t1
        LI   R5, t1_end
        J    setm
m2:     LI   R3, t2
        LI   R5, t2_end
        J    setm
m3:     LI   R3, t3
        LI   R5, t3_end
        J    setm
m4:     LI   R3, t4
        LI   R5, t4_end
m6:     LI   R3, t6
        LI   R5, t6_end
        J    setm
m5:     LI   R3, t1
        LI   R5, t1_end
        LI   R2, VAR
        SW   R3, 0(R2)
        ADDI R1, R0, 1
        SW   R1, 1(R2)         ; mode blocs
        J    bst
setm:   LI   R2, VAR
        SW   R3, 0(R2)
        SW   R0, 1(R2)         ; mode continu
        LLI  R1, 0x82
        SW   R1, 0(R4)          ; vide la FIFO : le nouveau morceau repart de zéro
        J    main
; ---- mode 5 : blocs de 1000 mots (0,127 s), CPU presque au repos pendant la lecture ----
bst:    LLI  R1, 0x82
        SW   R1, 0(R4)          ; FIFO vidée, pas de lecture
        LI   R7, 1000
bfill:  LW   R2, 0(R3)
        SW   R2, 1(R4)          ; AUD_DATA
        ADDI R3, R3, 1
        CMP  R3, R5
        BNE  bnw
        LI   R3, t1
bnw:    ADDI R7, R7, -1
        BNE  bfill
        LI   R2, VOLC
        SW   R2, 0(R4)          ; PLAY : ça joue tout seul ; le CPU attend sans toucher à la mémoire
bwait:  LW   R1, 2(R4)
        LI   R2, 0x07FF
        AND  R1, R1, R2
        BNE  bwait              ; FIFO pas encore vide
        LI   R7, 350            ; laisse jouer le dernier échantillon : 350 tours de 26 cycles (ancien cœur, ≈ 6 périodes
bdl:    DIVU R1, R7, R7         ; d'échantillon) ou de 20 (nouveau cœur, ≈ 4 périodes) ; la division dure presque autant
        ADDI R7, R7, -1         ; sur les deux cœurs
        BNE  bdl
        LLI  R1, 0x82
        SW   R1, 0(R4)          ; lecture arrêtée : silence numérique
        LI   R2, 0xF020         ; courte pause : 15 ms (TIMER_MS)
        LW   R7, 0(R2)          ; R7 = heure du début
bpause: LW   R1, 0(R2)
        SUB  R1, R1, R7
        ADDI R1, R1, -15
        BLT  bpause
        LI   R2, 0xF000
        LW   R1, 0(R2)          ; KBD_STATUS
        ADDI R2, R0, 1
        AND  R1, R1, R2
        BEQ  bst                ; pas de touche : bloc suivant
        J    keyrd
texte:  .string "1 musique 2 echanges 3 sans aigus 4 note 5 blocs 6 melodie autre=stop\r"

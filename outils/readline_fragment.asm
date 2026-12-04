; =============================================================================
; readline : saisie d'une ligne dans BUF avec écho, curseur mobile et historique.
;   ← → déplacent le curseur, Début / Fin, Suppr, retour arrière et insertion à n'importe quelle position,
;   ↑ ↓ rappellent les 4 dernières lignes (31 caractères au plus). Entrée valide.
;   Codes internes (clavier USB : voir les tables ; terminal : Ctrl-A/B/D/E/F/N/P ou flèches ESC [ A..H) :
;   1 Début, 2 ←, 4 Suppr, 5 Fin, 6 →, 14 ↓, 16 ↑.
; Point d'entrée : readline (relais au début du moniteur) → rl_main (ici, vers la fin).
; Renvoie R1 = longueur. BUF est terminé par 0 (VARS+1 = longueur). Passe à la ligne à la fin. Préserve R4, R5.
;   Dans la routine : R4 = longueur, R5 = position du curseur.
; Variables RLV : +0 prochaine case de l'historique (0..3), +1 nombre de lignes mémorisées (0..4),
;   +2 position de consultation (0 = ligne en cours), +3 heure (rl_pol).
; Historique : 4 entrées de 32 mots à HIST (mot 0 = longueur, puis les caractères).
; La suite de l'éditeur (historique, séquences ESC, mémorisation) est dans la page 0x0F60 : voir PARTIE 2.
; =============================================================================
.equ RLV,   0x0F0A
.equ HIST,  0x7E00
.equ TIMER, 0xF020

rl_main:
        PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R0             ; longueur
        MOV  R5, R0             ; position du curseur
        LI   R2, RLV
        SW   R0, 2(R2)          ; on n'est pas dans l'historique
rl_lp:  CALL fp_getc
rl_dp:  ADDI R2, R0, 13
        CMP  R1, R2
        BEQ  rl_end
        ADDI R2, R0, 8
        CMP  R1, R2
        BEQ  rl_bs
        ADDI R2, R0, 2
        CMP  R1, R2
        BEQ  rl_lf
        ADDI R2, R0, 6
        CMP  R1, R2
        BEQ  rl_rt
        LLI  R2, 16
        CMP  R1, R2
        BEQ  rl_up
        ADDI R2, R0, 14
        CMP  R1, R2
        BEQ  rl_dn
        ADDI R2, R0, 1
        CMP  R1, R2
        BEQ  rl_hm
        ADDI R2, R0, 5
        CMP  R1, R2
        BEQ  rl_nd
        ADDI R2, R0, 4
        CMP  R1, R2
        BEQ  rl_dl
        LLI  R2, 27
        CMP  R1, R2
        BEQ  rl_esc
        LLI  R2, 0x20
        CMP  R1, R2
        BLTU rl_lp              ; autres codes de contrôle ignorés
        LLI  R2, 79
        CMP  R4, R2
        BGEU rl_lp              ; tampon plein
        PUSH R1                 ; --- insertion du caractère R1 à la position R5
        MOV  R3, R4
rl_i1:  CMP  R3, R5
        BEQ  rl_i2
        LI   R2, BUF
        ADD  R2, R2, R3
        LW   R1, -1(R2)
        SW   R1, 0(R2)
        ADDI R3, R3, -1
        J    rl_i1
rl_i2:  POP  R1
        LI   R2, BUF
        ADD  R2, R2, R5
        SW   R1, 0(R2)
        ADDI R4, R4, 1
        ADDI R5, R5, 1
        CALL fp_putc               ; écho du caractère
        MOV  R1, R0
        CALL rl_tl              ; réécrit la suite de la ligne (rien si on est en bout de ligne)
        J    rl_lp

rl_bs:  TST  R5                 ; retour arrière : recule d'une case puis supprime
        BEQ  rl_lp
        CALL rl_l1
        J    rl_del
rl_dl:  CMP  R5, R4             ; Suppr : supprime le caractère sous le curseur
        BGEU rl_lp
rl_del: MOV  R3, R5
        ADDI R4, R4, -1
rl_d1:  CMP  R3, R4
        BGEU rl_d2
        LI   R2, BUF
        ADD  R2, R2, R3
        LW   R1, 1(R2)
        SW   R1, 0(R2)
        ADDI R3, R3, 1
        J    rl_d1
rl_d2:  ADDI R1, R0, 1         ; réécrit la suite, plus un espace pour effacer le dernier caractère
        CALL rl_tl
        J    rl_lp

rl_lf:  CALL rl_l1
        J    rl_lp
rl_rt:  CALL rl_r1
        J    rl_lp
rl_hm:  TST  R5
        BEQ  rl_lp
        CALL rl_l1
        J    rl_hm
rl_nd:  CALL rl_ed
        J    rl_lp
rl_up:  JAL  rl_up2             ; historique et séquences ESC : PARTIE 2 (trop loin pour un Bcc)
rl_dn:  JAL  rl_dn2
rl_esc: JAL  rl_esc2

rl_end: JAL  rl_end2            ; validation de la ligne : PARTIE 2

; rl_l1 : curseur d'une case à gauche (sans effacer). rl_r1 : d'une case à droite (en réécrivant le caractère).
; rl_ed : curseur tout à droite.
rl_l1:  TST  R5
        BEQ  rl_ret
        ADDI R5, R5, -1
        LLI  R1, 2
        J    fp_putc
rl_r1:  CMP  R5, R4
        BGEU rl_ret
        LI   R2, BUF
        ADD  R2, R2, R5
        LW   R1, 0(R2)
        ADDI R5, R5, 1
        J    fp_putc            ; saut sans lien : retour direct à l'appelant
rl_ed:  PUSH R7
rl_ed1: CMP  R5, R4
        BGEU rl_ed2
        CALL rl_r1
        J    rl_ed1
rl_ed2: POP  R7
rl_ret: RET

; rl_tl : réécrit BUF[R5..R4), puis R1 espace(s) (0 ou 1), puis ramène le curseur à la position R5.
rl_tl:  PUSH R7
        PUSH R5
        PUSH R1
rl_t1:  CMP  R5, R4
        BGEU rl_t2
        LI   R2, BUF
        ADD  R2, R2, R5
        LW   R1, 0(R2)
        ADDI R5, R5, 1
        CALL fp_putc
        J    rl_t1
rl_t2:  POP  R1
        TST  R1
        BEQ  rl_t3
        LLI  R1, 32
        CALL fp_putc
        ADDI R5, R5, 1
rl_t3:  LW   R2, 0(R6)          ; position d'origine
        CMP  R5, R2
        BEQ  rl_t4
        ADDI R5, R5, -1
        LLI  R1, 2
        CALL fp_putc
        J    rl_t3
rl_t4:  POP  R5
        POP  R7
        RET
;@@PART2@@
; =============================================================================
; PARTIE 2 de l'éditeur de ligne (placée à la fin de la zone du moniteur, à partir de 0x0F60)
; =============================================================================
.org 0x0F60
rp_lp:  JAL  rl_lp

rl_end2: LI   R2, BUF
        ADD  R2, R2, R4
        SW   R0, 0(R2)          ; 0 final
        LI   R2, VARS
        SW   R4, 1(R2)          ; LONGUEUR
        CALL rl_sv              ; mémorise la ligne dans l'historique
        ADDI R1, R0, 13
        CALL fp_putc
        MOV  R1, R4
        POP  R5
        POP  R4
        POP  R7
        RET

rl_up2: LI   R2, RLV            ; ↑ : ligne plus ancienne
        LW   R1, 2(R2)
        LW   R3, 1(R2)
        CMP  R1, R3
        BGEU rp_lp
        ADDI R1, R1, 1
        J    rl_hs
rl_dn2: LI   R2, RLV            ; ↓ : ligne plus récente (0 = ligne vide)
        LW   R1, 2(R2)
        TST  R1
        BEQ  rp_lp
        ADDI R1, R1, -1
rl_hs:  SW   R1, 2(R2)          ; R1 = nouvelle position dans l'historique
        CALL rl_ed              ; curseur en fin de ligne
rl_h1:  TST  R4                 ; efface la ligne affichée (retour arrière en boucle)
        BEQ  rl_h2
        ADDI R4, R4, -1
        ADDI R1, R0, 8
        CALL fp_putc
        J    rl_h1
rl_h2:  MOV  R5, R0
        LI   R2, RLV
        LW   R1, 2(R2)
        TST  R1
        BEQ  rp_lp              ; position 0 : ligne vide
        LW   R3, 0(R2)
        SUB  R3, R3, R1
        ADDI R2, R0, 3
        AND  R3, R3, R2         ; (prochaine case - position) modulo 4
        LLI  R2, 5
        SLL  R3, R3, R2
        LI   R2, HIST
        ADD  R3, R3, R2         ; R3 = adresse de l'entrée
        LW   R4, 0(R3)          ; sa longueur
rl_h3:  CMP  R5, R4
        BGEU rl_h4
        ADD  R1, R3, R5
        LW   R1, 1(R1)
        LI   R2, BUF
        ADD  R2, R2, R5
        SW   R1, 0(R2)
        ADDI R5, R5, 1
        J    rl_h3
rl_h4:  MOV  R5, R0
        CALL rl_ed              ; réaffiche la ligne rappelée, curseur à la fin
        J    rp_lp

rl_esc2: CALL rl_pol            ; ESC [ lettre : flèches du terminal (un ESC seul est ignoré après 10 ms)
        LLI  R2, 0x5B
        CMP  R1, R2
        BNE  rp_lp
        CALL rl_pol
        LLI  R2, 0x41
        SUB  R1, R1, R2         ; A B C D E F G H → 0..7
        LLI  R2, 8
        CMP  R1, R2
        BGEU rp_lp
        LI   R2, rl_et
        ADD  R2, R2, R1
        LW   R1, 0(R2)
        TST  R1
        BEQ  rp_lp
        JAL  rl_dp              ; même traitement qu'une touche
rl_et:  .word 16, 14, 6, 2, 0, 5, 0, 1     ; ↑ ↓ → ← . Fin . Début

; rl_sv : mémorise BUF (R4 caractères) dans la case suivante de l'historique (lignes vides ou > 31 caractères : non)
rl_sv:  TST  R4
        BEQ  rl_sr
        LLI  R2, 32
        CMP  R4, R2
        BGEU rl_sr
        LI   R2, RLV
        LW   R3, 0(R2)
        LLI  R1, 5
        SLL  R3, R3, R1
        LI   R1, HIST
        ADD  R3, R3, R1         ; R3 = entrée à remplir
        SW   R4, 0(R3)
        MOV  R5, R0
rl_s1:  CMP  R5, R4
        BGEU rl_s2
        LI   R1, BUF
        ADD  R1, R1, R5
        LW   R1, 0(R1)
        ADD  R2, R3, R5
        SW   R1, 1(R2)
        ADDI R5, R5, 1
        J    rl_s1
rl_s2:  LI   R2, RLV
        LW   R3, 0(R2)
        ADDI R3, R3, 1
        ADDI R1, R0, 3
        AND  R3, R3, R1
        SW   R3, 0(R2)          ; case suivante (modulo 4)
        LW   R3, 1(R2)
        ADDI R1, R0, 4
        CMP  R3, R1
        BGEU rl_sr
        ADDI R3, R3, 1
        SW   R3, 1(R2)          ; une ligne de plus en mémoire (4 au plus)
rl_sr:  RET

; rl_pol : attend un octet de l'UART au plus 10 ms → R1 = octet, ou 0xFFFF
rl_pol: LI   R2, TIMER
        LW   R3, 0(R2)
        LI   R2, RLV
        SW   R3, 3(R2)
rl_p1:  LI   R2, UART_STATUS
        LW   R1, 0(R2)
        ADDI R3, R0, 1
        AND  R1, R1, R3
        BEQ  rl_p2
        LW   R1, 1(R2)
        RET
rl_p2:  LI   R2, TIMER
        LW   R1, 0(R2)
        LI   R2, RLV
        LW   R3, 3(R2)
        SUB  R1, R1, R3
        LLI  R2, 10
        CMP  R1, R2
        BLTU rl_p1
        ADDI R1, R0, -1
        RET

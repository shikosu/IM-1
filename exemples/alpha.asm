; alpha.asm : affiche A B C ... Z puis passe à la ligne
.org 0x1100
        PUSH R7                 ; sauve l'adresse de retour (putc va écraser R7)
        PUSH R4
        PUSH R5
        LLI  R5, 0x10           ; R5 = adresse de putc dans la table de saut
        LLI  R4, 0x41           ; R4 = 'A'
boucle: MOV  R1, R4             ; R1 = lettre à afficher
        JALR R7, R5, 0          ; putc(R1)
        ADDI R4, R4, 1          ; lettre suivante
        LLI  R2, 0x5B           ; le caractère après 'Z'
        CMP  R4, R2
        BNE  boucle
        ADDI R1, R0, 13         ; retour à la ligne
        JALR R7, R5, 0
        POP  R5
        POP  R4
        POP  R7
        RET

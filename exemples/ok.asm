; ok.asm : affiche "OK" (le programme du banc de test), à 0x1100
.org 0x1100
        ADDI R6, R6, -1         ; empile R7 : SP = SP - 1 ...
        SW   R7, 0(R6)          ; ... puis mem[SP] = R7 (adresse de retour vers le moniteur)
        LLI  R1, 0x4F           ; R1 = 'O'
        LLI  R5, 0x10           ; R5 = 0x0010 = putc dans la table de saut du moniteur
        JALR R7, R5, 0          ; appelle putc : saute à R5, R7 = adresse de retour
        LLI  R1, 0x4B           ; R1 = 'K'
        JALR R7, R5, 0          ; appelle putc
        LW   R7, 0(R6)          ; dépile R7 ...
        ADDI R6, R6, 1          ; ... SP = SP + 1
        JALR R0, R7, 0          ; RET : saute à R7 (le lien est jeté dans R0)

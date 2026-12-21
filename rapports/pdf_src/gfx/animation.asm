; animation.asm : un carre jaune traverse l'ecran, en double tampon
.org 0x1100
.equ GFX, 0xF0A0

start:  LI   R5, GFX
        LLI  R1, 5
        SW   R1, 9(R5)       ; GFX_DISP : image F16, agrandie deux fois
        LI   R4, liste

image:  LW   R1, 2(R5)       ; GFX_FREE : places libres dans la file
        LLI  R2, 17          ; il en faut 17 pour une image
        CMP  R1, R2
        BLTU image           ; pas assez de place : on attend

        MOV  R3, R4
envoi:  LW   R1, 0(R3)
        SW   R1, 3(R5)       ; GFX_CMD
        ADDI R3, R3, 1
        ADDI R2, R2, -1
        BNE  envoi

        LW   R1, 9(R4)       ; x du carre : 4 points plus a droite
        ADDI R1, R1, 4
        SW   R1, 9(R4)
        LW   R1, 1(R4)       ; tampon suivant : 0x000000 <-> 0x040000
        LLI  R2, 4
        XOR  R1, R1, R2
        SW   R1, 1(R4)       ; adresse haute de SET_TARGET
        SW   R1, 15(R4)      ; adresse haute de SWAP
        LW   R1, 17(R4)      ; encore une image ?
        ADDI R1, R1, -1
        SW   R1, 17(R4)
        BNE  image           ; (SW ne touche pas aux drapeaux)
fin:    RET

liste:  .word 0x0100, 4, 0, 640, 360           ; mots 0 a 4   : SET_TARGET
        .word 0x0201, 0x0008, 0                ; mots 5 a 7   : CLEAR
        .word 0x0300, 0, 160, 40, 40, 0xFFE0   ; mots 8 a 13  : FILL_RECT
        .word 0x0701, 4, 0                     ; mots 14 a 16 : SWAP, avec attente
        .word 140                              ; mot 17       : images a faire

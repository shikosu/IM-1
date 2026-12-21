; triangle.asm : le plus petit programme de dessin de la carte graphique
.org 0x1100
.equ GFX,  0xF0A0            ; premier registre de la carte graphique
.equ LINK, 0xF0F0            ; LINK_STAT, lu dans la carte CPU

start:  LI   R5, LINK
        LW   R1, 0(R5)
        LLI  R2, 4           ; bit 2 : carte graphique prete
        AND  R1, R1, R2
        BEQ  fin             ; carte absente : on rend la main

        LI   R5, GFX
        LI   R2, 0x0100      ; GFX_STAT[8] : auto-test de la SDRAM fini
att:    LW   R1, 1(R5)
        AND  R1, R1, R2
        BEQ  att

        LI   R3, liste       ; la liste tient dans la FIFO (23 mots sur 1 024)
        LLI  R4, 23
envoi:  LW   R1, 0(R3)
        SW   R1, 3(R5)       ; GFX_CMD : un mot de commande
        ADDI R3, R3, 1
        ADDI R4, R4, -1
        BNE  envoi

        LLI  R2, 2           ; GFX_STAT[1] : moteur occupe
dess:   LW   R1, 1(R5)
        AND  R1, R1, R2
        BNE  dess

        LLI  R1, 5           ; GFX_DISP : image F16, agrandie deux fois
        SW   R1, 9(R5)
fin:    RET

liste:  .word 0x0100, 0, 0, 640, 360        ; SET_TARGET : base 0, 640 x 360
        .word 0x0201, 0x0008, 0             ; CLEAR couleur : bleu tres sombre
        .word 0x0900, 0x0014                ; SET_STATE : Gouraud + tramage
        .word 0x1000                        ; TRI_2D : x, y, z, couleur (x 3)
        .word 5120, 640,  0, 0xF800         ;   (320, 40)  rouge
        .word 8960, 5120, 0, 0x07E0         ;   (560, 320) vert
        .word 1280, 5120, 0, 0x001F         ;   (80, 320)  bleu

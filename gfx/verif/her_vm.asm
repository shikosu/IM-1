; =============================================================================
;  her_vm.asm : petite machine a script du CPU pour les bancs tb_gher* (rapport 16, etape 8)
;  Place en 0x0000 A LA PLACE du moniteur. Le generateur gfx/verif/gen_her.py y joint le script (enregistrements de 4 mots :
;  op, a, b, c) en SCRIPT1 / SCRIPT2 et les donnees (VRAM, attributs, images 4 bits...) en 0x2000 et suivants, puis
;  ecrit le fichier hex (format $readmemh).
;
;  Ops (chaque enregistrement = 4 mots) :
;    0 FIN                    : ecrit 0xD0E5 en 0x0F43, HALT
;    1 WR  a, b               : mem[a] = b                                   (un SW : ecriture miroir ou non, c'est le materiel qui decide)
;    2 CPY a, b, c            : copie c mots de la RAM (a partir de b) vers a, a + 1, ... (c >= 1)
;    3 SYNC a                 : lit GFX_ID (flush : les ecritures postees sont passees), ecrit a en 0x0F40 puis attend que le
;                               banc ecrive a en 0x0F41
;    4 RD  a, b               : mem[b] = lecture de a
;    5 STAT a                 : GFX_STAT et GFX_VFRAME avant, ecrit FB_SHOW (0xF015) = a, relit GFX_STAT, attend GFX_STAT[7] = 1,
;                               relit GFX_VFRAME et GFX_STAT. Resultats 0x0F20 stat avant, 0x0F21 vframe avant, 0x0F22 stat juste apres
;                               l'ecriture, 0x0F23 compteur d'essais (25536 + essais rates ; 0 = abandon), 0x0F24 vframe apres, 0x0F25 stat final
;    6 FILL a, b, c           : ecrit b dans c mots a partir de a
;    7 DBL a, b               : GFX_STAT avant (0x0F20), FB_SHOW = a puis FB_SHOW = b (deux ecritures de suite), GFX_STAT apres (0x0F22)
;  Au debut : attend GFX_STAT[8] (auto-test de la SDRAM de la carte fini) au plus 3000 essais (carte absente : on continue).
;  0x0F42 = nombre de demarrages : 0 -> script SCRIPT1, sinon SCRIPT2 (le banc remet le CPU a zero au milieu de certains cas).
; =============================================================================
.equ SCRIPT1, 0x1000
.equ SCRIPT2, 0x1800
.org 0x0000
start:  LI   R5, 0x0F40           ; cellules de synchro et de resultats
        LW   R1, 2(R5)            ; nombre de demarrages
        LI   R6, SCRIPT1
        TST  R1
        BEQ  go
        LI   R6, SCRIPT2
go:     INC  R1
        SW   R1, 2(R5)
        ; attendre GFX_STAT[8], 5 ms au plus (TIMER_MS : meme duree sur les deux coeurs ; l'ancien coeur faisait 3000 essais = 3,5 ms)
        LI   R7, 0xF0A1
        LI   R4, 0xF020
        LW   R4, 0(R4)            ; R4 = TIMER_MS au depart
        LI   R3, 0x0100
w_st:   LW   R1, 0(R7)
        AND  R1, R1, R3
        BNE  next
        LI   R1, 0xF020
        LW   R1, 0(R1)
        SUB  R1, R1, R4           ; ms ecoulees
        ADDI R1, R1, -5
        BLT  w_st

next:   LW   R1, 0(R6)            ; op
        LW   R2, 1(R6)            ; a
        LW   R3, 2(R6)            ; b
        LW   R4, 3(R6)            ; c
        ADDI R6, R6, 4
        TST  R1
        BEQ  fin
        DEC  R1
        BEQ  o_wr
        DEC  R1
        BEQ  o_cpy
        DEC  R1
        BEQ  o_sync
        DEC  R1
        BEQ  o_rd
        DEC  R1
        BEQ  o_stat
        DEC  R1
        BEQ  o_fill
        DEC  R1
        BEQ  o_dbl
        J    next

o_wr:   SW   R3, 0(R2)
        J    next

o_cpy:  LW   R1, 0(R3)
        SW   R1, 0(R2)
        INC  R2
        INC  R3
        DEC  R4
        BNE  o_cpy
        J    next

o_fill: SW   R3, 0(R2)
        INC  R2
        DEC  R4
        BNE  o_fill
        J    next

o_rd:   LW   R1, 0(R2)
        SW   R1, 0(R3)
        J    next

o_sync: LI   R7, 0xF0A0
        LW   R1, 0(R7)            ; GFX_ID : lecture ordonnee derriere les ecritures postees (carte absente : 0, tout de suite)
        SW   R2, 0(R5)            ; 0x0F40 : numero de synchro
w_sy:   LW   R1, 1(R5)            ; 0x0F41 : acquittement du banc
        CMP  R1, R2
        BNE  w_sy
        J    next

o_stat: LI   R7, 0xF0A1
        LW   R1, 0(R7)            ; GFX_STAT avant
        SW   R1, -32(R5)          ; 0x0F20
        LW   R1, 3(R7)            ; GFX_VFRAME avant (0xF0A4)
        SW   R1, -31(R5)          ; 0x0F21
        LI   R3, 0xF015
        SW   R2, 0(R3)            ; FB_SHOW = a
        LW   R1, 0(R7)            ; GFX_STAT juste apres
        SW   R1, -30(R5)          ; 0x0F22
        MOV  R4, R0               ; 65 536 essais au plus (>= 1,2 M cycles sur les deux coeurs : 2,9 images de 480p au moins)
        LI   R3, 0x0080
p_lp:   LW   R1, 0(R7)
        AND  R1, R1, R3
        BNE  p_ok
        INC  R4
        BNE  p_lp
p_ok:   SW   R4, -29(R5)          ; 0x0F23 : essais
        LW   R1, 3(R7)
        SW   R1, -28(R5)          ; 0x0F24 : GFX_VFRAME apres
        LW   R1, 0(R7)
        SW   R1, -27(R5)          ; 0x0F25 : GFX_STAT final
        J    next

o_dbl:  LI   R7, 0xF0A1
        LW   R1, 0(R7)
        SW   R1, -32(R5)          ; 0x0F20
        LI   R1, 0xF015
        SW   R2, 0(R1)            ; FB_SHOW = a
        SW   R3, 0(R1)            ; FB_SHOW = b
        LW   R1, 0(R7)
        SW   R1, -30(R5)          ; 0x0F22
        J    next

fin:    LI   R1, 0xD0E5
        SW   R1, 3(R5)            ; 0x0F43
        HALT

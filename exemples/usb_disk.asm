; =============================================================================
;  usb_disk.asm : programme des bancs tb_usb6_* (rapport 15, etape 6 : lecture de secteurs d'une cle USB)
;  Place en 0x0000 A LA PLACE du moniteur ; resultats en RAM, puis HALT. Registres de la carte E/S (distants) :
;    0xF080 USB_PORTS   0xF081 DSK_STAT   0xF082 DSK_CMD   0xF083/84 DSK_LBA_LO/HI   0xF085 DSK_DATA   0xF086 DSK_PTR
;    0xF087/88 DSK_SIZE_LO/HI   0xF089 DSK_ERR   0xF08A DSK_DBG
;  1. attend que la cle soit « prete » (DSK_STAT bit 0), 30 000 essais au plus (sans cle, on continue quand meme)
;  2. releve USB_PORTS, DSK_STAT, la taille ; puis 6 commandes, chacune rangeant 4 mots de resultat (R2 avance) :
;       [DSK_STAT juste apres l'ecriture de DSK_CMD, DSK_STAT a la fin, DSK_ERR, DSK_PTR apres 256 lectures de DSK_DATA]
;     a. lire le secteur 0     -> mots recopies en 0x1000..0x10FF
;     b. lire le secteur 7     -> 0x1100..
;     c. lire le secteur 999   -> 0x1200..
;     d. lire le secteur 1000  (hors limites : erreur 0x21)           -> 0x1300..
;     e. DSK_CMD = 3 (commande inconnue ; l'ecriture, 2, existe depuis l'etape 8 : erreur 0x20) -> 0x1400..
;     f. lire le secteur 3 (apres les erreurs : tout redevient normal) -> 0x1500..
;  Resultats :   0x0F80 USB_PORTS   0x0F81 DSK_STAT au depart   0x0F82/83 taille   0x0F84.. les 6 x 4 mots   0x0FA0 = 0xD0E6 (fini)
;                0x0FA1 DSK_DBG a la fin
;  Fabriquer : python3 outils/im1asm.py exemples/usb_disk.asm build/disk_prog.hex
; =============================================================================
.org 0x0000

        LI   R2, 0x0F80           ; zone des resultats (avance)
        LI   R3, 0xF080           ; USB_PORTS ; +1 DSK_STAT, +2 DSK_CMD, +3/+4 DSK_LBA, +5 DSK_DATA, +6 DSK_PTR, +7/+8 DSK_SIZE, +9 DSK_ERR, +10 DSK_DBG

; ---- 1. attendre que la cle soit prete (35 ms au plus : TIMER_MS, meme duree sur les deux coeurs) ----
        LLI  R7, 1
        LI   R6, 0xF020
        LW   R6, 0(R6)            ; R6 = TIMER_MS au depart (l'ancien coeur faisait 30000 essais = 33 ms)
w_rdy:  LW   R1, 1(R3)
        AND  R1, R1, R7
        BNE  w_ok
        LI   R1, 0xF020
        LW   R1, 0(R1)
        SUB  R1, R1, R6           ; ms ecoulees
        ADDI R1, R1, -30
        ADDI R1, R1, -5
        BLT  w_rdy
w_ok:

; ---- 2. releves de depart ----
        LW   R1, 0(R3)
        SW   R1, 0(R2)            ; 0x0F80 USB_PORTS
        INC  R2
        LW   R1, 1(R3)
        SW   R1, 0(R2)            ; 0x0F81 DSK_STAT
        INC  R2
        LW   R1, 7(R3)
        SW   R1, 0(R2)            ; 0x0F82 DSK_SIZE_LO
        INC  R2
        LW   R1, 8(R3)
        SW   R1, 0(R2)            ; 0x0F83 DSK_SIZE_HI
        INC  R2

        LI   R5, 0x1000
        LI   R6, 0
        LLI  R4, 1
        CALL rds                  ; a. secteur 0
        LI   R5, 0x1100
        LI   R6, 7
        LLI  R4, 1
        CALL rds                  ; b. secteur 7
        LI   R5, 0x1200
        LI   R6, 999
        LLI  R4, 1
        CALL rds                  ; c. secteur 999
        LI   R5, 0x1300
        LI   R6, 1000
        LLI  R4, 1
        CALL rds                  ; d. hors limites
        LI   R5, 0x1400
        LI   R6, 0
        LLI  R4, 3
        CALL rds                  ; e. commande inconnue (0x20)
        LI   R5, 0x1500
        LI   R6, 3
        LLI  R4, 1
        CALL rds                  ; f. secteur 3

        LW   R1, 10(R3)
        LI   R2, 0x0FA1
        SW   R1, 0(R2)            ; 0x0FA1 DSK_DBG
        LI   R1, 0xD0E6
        SW   R1, -1(R2)           ; 0x0FA0 = fini
        HALT

; ---- rds : R4 = commande, R6 = secteur, R5 = destination ; R2 = pointeur de resultats ; R7 = retour ----
rds:    SW   R6, 3(R3)            ; DSK_LBA_LO
        LLI  R1, 0
        SW   R1, 4(R3)            ; DSK_LBA_HI
        SW   R4, 2(R3)            ; DSK_CMD
        LW   R1, 1(R3)            ; DSK_STAT juste apres (occupe si la commande est partie)
        SW   R1, 0(R2)
        INC  R2
w_idle: LW   R1, 1(R3)
        LLI  R4, 2
        AND  R1, R1, R4           ; bit 1 = occupe
        BNE  w_idle
        LW   R1, 1(R3)
        SW   R1, 0(R2)            ; DSK_STAT a la fin
        INC  R2
        LW   R1, 9(R3)
        SW   R1, 0(R2)            ; DSK_ERR
        INC  R2
        LLI  R1, 0
        SW   R1, 6(R3)            ; DSK_PTR = 0
        LI   R4, 256
cp:     LW   R1, 5(R3)            ; DSK_DATA (le pointeur avance tout seul)
        SW   R1, 0(R5)
        INC  R5
        DEC  R4
        BNE  cp
        LW   R1, 6(R3)            ; DSK_PTR apres 256 lectures (0 : 8 bits)
        SW   R1, 0(R2)
        INC  R2
        RET

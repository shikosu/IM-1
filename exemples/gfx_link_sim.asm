; =============================================================================
;  gfx_link_sim.asm : programme des bancs tb_glink_sys / tb_glink_sys_absent (rapport 16, etape 1)
;  Place en 0x0000 A LA PLACE du moniteur : pas d'appel au moniteur, resultats en RAM, puis HALT.
;  Trafic melange : carte graphique (0xF0Ax, ecritures postees) ET carte E/S (0xF09x) sur le meme bus.
;  N'ecrit ni la VRAM (0x8000-0x8D7F, miroir) ni 0xF010-0xF017 (registres video miroir) : chaque paquet
;  graphique est compte ci-dessous.
;
;  Resultats (relus par le banc ; « absente » = sans carte graphique) :
;    0x0F80 LINK_STAT apres l'attente (0x0005 ; absente 0x0001)
;    0x0F81 GFX_ID (0x6F01 ; absente 0)          0x0F82 GFX_STAT & 0x21 (0x0021 en 720p ; absente 0)
;    0x0F83 erreurs GFX_TEST de la boucle (0 ; absente NLOOP)
;    0x0F84 erreurs LINK_TEST de la boucle (0)    0x0F85 LINK_ID lu juste apres la rafale (0xE501)
;    0x0F86 GFX_TEST apres la rafale (0xA5CE)     0x0F87 GWIN_BANK relu (0x02B7)
;    0x0F88 GFX_DISP relu (0x000A)                0x0F89 GFX_ERR (0)
;    0x0F8A GFX_CNT (2 x NLOOP + 23 ; absente 0)  0x0F8B LINK_CNT (2 x NLOOP + 2)
;    0x0F8C LINK_ERR (0)                          0x0F8D LINK_STAT a la fin (0x0005 ; absente 0x0001)
;    0x0F8E = 0xD0E5 (le programme est alle au bout)
;    0x0F90 mots faux par la fenetre 0xE000 (0 ; absente 2 x NWIN)   0x0F91 dernier mot relu (0x6AAA + NWIN - 1 ; absente 0)
;    (fenetre : apres la lecture de GFX_CNT, donc hors du compte ci-dessous ; GFX_WIN = 1 de im1r_top est ainsi verifie)
;
;  Paquets graphiques (GFX_CNT se compte lui-meme, comme LINK_CNT) :
;    GFX_ID + GFX_STAT 2, boucle 2 x NLOOP, rafale 12 + relecture 1, GWIN_BANK 2 + GFX_DISP 2 + remises a 0 2,
;    GFX_ERR 1, GFX_CNT 1  =  2 x NLOOP + 23
;  Paquets E/S : boucle 2 x NLOOP, LINK_ID 1, LINK_CNT 1  =  2 x NLOOP + 2
;
;  Fabriquer : python3 outils/im1asm.py exemples/gfx_link_sim.asm build/verif/gfx_link_prog.hex
; =============================================================================
.org 0x0000
.equ NLOOP, 100
.equ NWIN,  64
.equ WFIN,  0xE040           ; 0xE000 + NWIN

        LI   R4, 0xF0A0           ; registres de la carte graphique
        LI   R5, 0xF090           ; registres de test de la carte E/S
        LI   R2, 0x0F80           ; zone des resultats

; ---- attendre LINK_STAT & 5 = 5 (carte E/S et carte graphique pretes), 2 ms au plus (TIMER_MS : meme duree sur les deux coeurs ;
;      entre 1 et 2 ms selon la phase du compteur, ici 2 : on part juste apres le reset) ----
        LI   R3, 0xF0F0
        LLI  R7, 5
        LI   R6, 0xF020
        LW   R6, 0(R6)            ; R6 = TIMER_MS au depart (l'ancien coeur faisait 2000 essais = 1,6 ms)
w_rdy:  LW   R1, 0(R3)
        AND  R1, R1, R7
        CMP  R1, R7
        BEQ  w_ok
        LI   R1, 0xF020
        LW   R1, 0(R1)
        SUB  R1, R1, R6           ; ms ecoulees
        ADDI R1, R1, -2
        BLT  w_rdy
w_ok:   LW   R1, 0(R3)            ; relu : remet aussi a 0 les bits de delai depasse [1] et [3]
        SW   R1, 0(R2)            ; 0x0F80 : LINK_STAT

        LW   R1, 0(R4)
        SW   R1, 1(R2)            ; 0x0F81 : GFX_ID
        LW   R1, 1(R4)
        LLI  R7, 0x21
        AND  R1, R1, R7
        SW   R1, 2(R2)            ; 0x0F82 : GFX_STAT & 0x21

; ---- NLOOP fois : GFX_TEST = v (postee), LINK_TEST = ~v, relecture des deux ----
        MOV  R1, R0
        SW   R1, 4(R2)            ; 0x0F84 : compteur d'erreurs E/S (en RAM : plus de registre libre)
        LI   R3, 0x1234           ; v (jamais 0 sur les NLOOP premiers pas : une carte absente lit 0)
        LI   R6, NLOOP
        MOV  R7, R0               ; erreurs graphiques
loop:   SW   R3, 5(R4)            ; GFX_TEST = v : ecriture postee, peut-etre encore dans la FIFO ...
        SUB  R1, R0, R3
        DEC  R1                   ; R1 = ~v
        SW   R1, 0(R5)            ; ... quand part l'ecriture vers la carte E/S (LINK_TEST = ~v)
        LW   R1, 5(R4)            ; GFX_TEST (lecture ordonnee derriere l'ecriture postee)
        CMP  R1, R3
        BEQ  g_ok
        INC  R7
g_ok:   LW   R1, 0(R5)            ; LINK_TEST
        ADD  R1, R1, R3           ; ~v + v = 0xFFFF si juste
        INC  R1                   ; 0 si juste
        TST  R1
        BEQ  e_ok
        LW   R1, 4(R2)
        INC  R1
        SW   R1, 4(R2)
e_ok:   LI   R1, 0x9E37
        ADD  R3, R3, R1           ; v suivant (pas impair)
        DEC  R6
        BNE  loop
        SW   R7, 3(R2)            ; 0x0F83 : erreurs graphiques

; ---- rafale de 12 ecritures postees (3 cycles chacune : la FIFO de 8 deborde, le CPU attend) ----
        LI   R1, 0xA5C1
        LI   R3, 0xA5C3
        LI   R6, 0xA5C6
        LI   R7, 0xA5CE
        SW   R1, 5(R4)
        SW   R3, 5(R4)
        SW   R6, 5(R4)
        SW   R7, 5(R4)
        SW   R3, 5(R4)
        SW   R1, 5(R4)
        SW   R7, 5(R4)
        SW   R6, 5(R4)
        SW   R1, 5(R4)
        SW   R6, 5(R4)
        SW   R3, 5(R4)
        SW   R7, 5(R4)            ; derniere : 0xA5CE
        LW   R1, 1(R5)            ; LINK_ID (carte E/S) pendant que la FIFO graphique se vide : la carte E/S passe d'abord
        SW   R1, 5(R2)            ; 0x0F85
        LW   R1, 5(R4)            ; GFX_TEST : voit la derniere ecriture
        SW   R1, 6(R2)            ; 0x0F86

; ---- registres du coeur (domaine clk_core, derriere la FIFO asynchrone) : ecriture puis lecture immediate ----
        LI   R3, 0x02B7
        SW   R3, 8(R4)            ; GWIN_BANK
        LW   R1, 8(R4)
        SW   R1, 7(R2)            ; 0x0F87
        LLI  R3, 0x0A
        SW   R3, 9(R4)            ; GFX_DISP = mire + texte par-dessus
        LW   R1, 9(R4)
        SW   R1, 8(R2)            ; 0x0F88
        SW   R0, 9(R4)            ; GFX_DISP = 0 (modes herites)
        SW   R0, 8(R4)            ; GWIN_BANK = 0

; ---- compteurs ----
        LW   R1, 7(R4)
        SW   R1, 9(R2)            ; 0x0F89 : GFX_ERR
        LW   R1, 6(R4)
        SW   R1, 10(R2)           ; 0x0F8A : GFX_CNT
        LW   R1, 2(R5)
        SW   R1, 11(R2)           ; 0x0F8B : LINK_CNT
        LW   R1, 3(R5)
        SW   R1, 12(R2)           ; 0x0F8C : LINK_ERR

; ---- fenetre 0xE000-0xEFFF : NWIN mots dans les pages 0x001 et 0x2AA, puis relecture des deux ----
        LI   R6, 0xF020           ; attendre GFX_STAT[8] (auto-test de la SDRAM fini), jusqu'au prochain changement
        LW   R6, 0(R6)            ; de milliseconde (TIMER_MS, 0 a 1 ms ; l'ancien coeur faisait 500 essais = 0,6 ms ; carte absente :
                                  ; 1 ms juste, car w_rdy finit sur un changement ; tb_glink_sys_absent veut le tout en moins de 4 ms)
        LI   R3, 0x0100
w_st:   LW   R1, 1(R4)
        AND  R1, R1, R3
        BNE  w_sto
        LI   R1, 0xF020
        LW   R1, 0(R1)
        SUB  R1, R1, R6           ; ms ecoulees
        ADDI R1, R1, -1
        BLT  w_st
w_sto:  LLI  R3, 1                ; page 0x001 : mot n = 0x4001 + n
        SW   R3, 8(R4)
        LI   R3, 0x4001
        CALL w_ecr
        LI   R3, 0x02AA           ; page 0x2AA : mot n = 0x6AAA + n
        SW   R3, 8(R4)
        LI   R3, 0x6AAA
        CALL w_ecr
        MOV  R5, R0               ; mots faux
        LLI  R3, 1
        SW   R3, 8(R4)
        LI   R3, 0x4001
        CALL w_lec
        LI   R3, 0x02AA
        SW   R3, 8(R4)
        LI   R3, 0x6AAA
        CALL w_lec
        SW   R5, 16(R2)           ; 0x0F90 : mots faux
        SW   R1, 17(R2)           ; 0x0F91 : dernier mot relu
        B    w_fin

w_ecr:  LI   R6, 0xE000           ; ecrit NWIN mots R3, R3 + 1, ... dans la fenetre (ecritures postees)
we_l:   SW   R3, 0(R6)
        INC  R3
        INC  R6
        LI   R1, WFIN
        CMP  R6, R1
        BNE  we_l
        RET
w_lec:  LI   R6, 0xE000           ; relit et compare ; R5 += mots faux ; R1 = dernier mot relu
wl_l:   LW   R1, 0(R6)
        CMP  R1, R3
        BEQ  wl_ok
        INC  R5
wl_ok:  INC  R3
        INC  R6
        LI   R1, WFIN
        CMP  R6, R1
        BNE  wl_l
        LW   R1, -1(R6)
        RET
w_fin:
        LI   R3, 0xF0F0
        LW   R1, 0(R3)
        SW   R1, 13(R2)           ; 0x0F8D : LINK_STAT a la fin
        LI   R1, 0xD0E5
        SW   R1, 14(R2)           ; 0x0F8E : fini
        HALT

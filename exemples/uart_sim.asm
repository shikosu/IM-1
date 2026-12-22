; =============================================================================
;  uart_sim.asm : programme du banc tb_uart_sys / tb_uart_sys_absent (rapport 15, etape 2)
;  Place en 0x0000 A LA PLACE du moniteur : resultats en RAM, puis HALT.
;  L'UART (0xF040 STATUS, 0xF041 DATA) est sur la carte E/S ; le banc joue le Mac et envoie « ABC ».
;
;  Resultats (relus par le banc), carte E/S presente / absente :
;    0x0F80 LINK_STAT                        0001 / 0000
;    0x0F81 UART_STATUS au repos             0002 / 0002   ([0] octet recu, [1] emetteur libre)
;    0x0F82 UART_STATUS, 3 octets en FIFO    0003 / 0002
;    0x0F83..0x0F85 3 lectures de UART_DATA  0041 0042 0043 / 0000 0000 0000
;                  (chaque lecture RETIRE un octet : ni 2 fois le meme, ni un octet saute)
;    0x0F86 UART_STATUS, FIFO vide           0002 / 0002
;    0x0F87 LINK_STAT a la fin               0001 / 0000
;    0x0F88 = 0xD0E5 (le programme est alle au bout)
;  Carte absente : une lecture ratee rend 0002 pour UART_STATUS (rien recu, emetteur libre : le moniteur ne
;  se bloque pas) et 0000 pour UART_DATA, jamais FFFF (REMOTE_SAFE).
;  Puis le programme emet 0x55 et 0xA7 (le banc les relit sur la broche TX de la carte E/S).
;  Fabriquer : python3 outils/im1asm.py exemples/uart_sim.asm build/uart_prog.hex
; =============================================================================
.org 0x0000

        LI   R2, 0x0F80           ; zone des resultats
        LI   R4, 0xF040           ; UART_STATUS ; +1 = UART_DATA (distants)

; ---- attendre que la carte E/S soit prete (LINK_STAT bit 0), 3 ms au plus (TIMER_MS : meme duree sur les deux coeurs) ----
        LI   R3, 0xF0F0
        LLI  R7, 1
        LI   R6, 0xF020
        LW   R6, 0(R6)            ; R6 = TIMER_MS au depart : garde-fou de 3 ms (l'ancien coeur faisait 2000 essais = 1,4 ms)
w_rdy:  LW   R1, 0(R3)
        AND  R1, R1, R7
        BNE  w_ok
        LI   R1, 0xF020
        LW   R1, 0(R1)
        SUB  R1, R1, R6           ; ms ecoulees
        ADDI R1, R1, -3
        BLT  w_rdy
w_ok:   LW   R1, 0(R3)
        SW   R1, 0(R2)            ; 0x0F80 : LINK_STAT
        LW   R1, 0(R4)
        SW   R1, 1(R2)            ; 0x0F81 : UART_STATUS au repos

; ---- attendre le 1er octet recu (8 ms au plus), puis laisser arriver les deux autres ----
        LI   R6, 0xF020
        LW   R6, 0(R6)            ; R6 = TIMER_MS au depart : garde-fou de 8 ms (l'ancien coeur faisait 6000 essais = 6,7 ms)
w_rx:  LW   R1, 0(R4)
        AND  R1, R1, R7
        BNE  g_rx
        LI   R1, 0xF020
        LW   R1, 0(R1)
        SUB  R1, R1, R6           ; ms ecoulees
        ADDI R1, R1, -8
        BLT  w_rx
g_rx:   LI   R6, 920
d_lp:   DIVU R1, R6, R6           ; 920 tours de 26 cycles (ancien coeur) ou de 20 (nouveau) : la division (16 etapes)
        DEC  R6                   ; dure presque autant sur les deux coeurs
        BNE  d_lp                 ; environ 0,7 a 0,95 ms : les 3 octets sont dans la FIFO
        LW   R1, 0(R4)
        SW   R1, 2(R2)            ; 0x0F82 : UART_STATUS, 3 octets

; ---- 3 lectures de suite de UART_DATA : chacune retire UN octet ----
        LW   R1, 1(R4)
        SW   R1, 3(R2)            ; 0x0F83
        LW   R1, 1(R4)
        SW   R1, 4(R2)            ; 0x0F84
        LW   R1, 1(R4)
        SW   R1, 5(R2)            ; 0x0F85
        LW   R1, 0(R4)
        SW   R1, 6(R2)            ; 0x0F86 : UART_STATUS, FIFO vide

; ---- emission de 2 octets (attendre l'emetteur libre, 6000 essais au plus) ----
        LLI  R7, 2
        LI   R6, 0xF020
        LW   R6, 0(R6)            ; R6 = TIMER_MS au depart : garde-fou de 8 ms (l'ancien coeur faisait 6000 essais = 6,7 ms)
w_t1:  LW   R1, 0(R4)
        AND  R1, R1, R7
        BNE  s_t1
        LI   R1, 0xF020
        LW   R1, 0(R1)
        SUB  R1, R1, R6           ; ms ecoulees
        ADDI R1, R1, -8
        BLT  w_t1
s_t1:   LLI  R1, 0x55
        SW   R1, 1(R4)            ; UART_DATA : envoie 0x55
        LI   R6, 0xF020
        LW   R6, 0(R6)            ; R6 = TIMER_MS au depart : garde-fou de 8 ms (l'ancien coeur faisait 6000 essais = 6,7 ms)
w_t2:  LW   R1, 0(R4)
        AND  R1, R1, R7
        BNE  s_t2
        LI   R1, 0xF020
        LW   R1, 0(R1)
        SUB  R1, R1, R6           ; ms ecoulees
        ADDI R1, R1, -8
        BLT  w_t2
s_t2:   LI   R1, 0x00A7
        SW   R1, 1(R4)            ; UART_DATA : envoie 0xA7

        LW   R1, 0(R3)
        SW   R1, 7(R2)            ; 0x0F87 : LINK_STAT a la fin
        LI   R1, 0xD0E5
        SW   R1, 8(R2)            ; 0x0F88 : fini
        HALT

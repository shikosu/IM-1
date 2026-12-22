; =============================================================================
;  aud_sim.asm : programme du banc tb_aud_sys / tb_aud_sys_absent / tb_aud_sys_nosafe (rapport 15, etape 4)
;  Place en 0x0000 A LA PLACE du moniteur : resultats en RAM, puis HALT.
;  Le son (0xF070 AUD_CTRL, +1 AUD_DATA, +2 AUD_STAT) est sur la carte E/S : FIFO de 1 024 mots, emetteur I2S, ampli.
;  Le banc decode la sortie I2S de la carte E/S avec un recepteur independant et compare au flux attendu.
;
;  A. registres (resultats relus par le banc ; carte E/S presente / absente) :
;    0x0F80 LINK_STAT                                      0001 / 0000
;    0x0F81 AUD_CTRL apres « vider » (0x80)                0000 / 0000   (le bit 7 n'est pas memorise)
;    0x0F82 AUD_CTRL apres ecriture de 0x12                0012 / 0000   (AMP + volume 1, sans PLAY)
;    0x0F83 AUD_STAT apres 16 mots                         0010 / 0000
;    0x0F84 AUD_STAT, FIFO pleine + 4 mots refuses         4400 / 0000   ([14] debordement, niveau 1024)
;    0x0F85 AUD_STAT relu                                  0400 / 0000   (la lecture a efface le drapeau)
;    0x0F86 AUD_STAT apres « vider »                       0000 / 0000
;    0x0F87 AUD_CTRL apres 0x92 (vider + AMP + vol 1)      0012 / 0000
;    0x0F88 lecture de AUD_DATA (ecriture seule)           0000 / 0000
;  B. lecture : 64 mots 0x4041, 0x4243 ... (echantillons 0x40 .. 0xBF), PLAY + AMP, attente que la FIFO se vide :
;    0x0F89 OU des AUD_STAT lus pendant ~800 lectures apres la FIFO vide, bits [15:14]   8000 / 0000   (sous-debit, pas de debordement)
;    0x0F8A AUD_STAT lu deux fois apres « vider » (la 2e lecture)                        0000 / 0000
;  C. flux continu (comme play.asm) : 1 400 mots 0, 1, 2 ... (echantillons : octet haut puis octet bas du compteur),
;     650 mots avant PLAY (puis 2 echantillons d'attente et une lecture qui efface le faux « sous-debit » du depart, comme film.asm),
;     puis 3 salves de 250 mots des que la FIFO descend sous 300 mots ; a la fin, son eteint une trame au moins avant HALT :
;    0x0F8D nombre de lectures de AUD_STAT avec le bit « sous-debit »                    0000 / 0000
;    0x0F8E nombre de lectures avec le bit « debordement »                               0000 / 0000
;    0x0F8C = 0xD0E6 (le programme est alle au bout)
;  Carte absente : une lecture ratee rend 0000 (REMOTE_SAFE) : « FIFO vide, aucun drapeau », jamais FFFF ; le programme
;  va au bout sans carte (les ecritures sont perdues).
;  Fabriquer : python3 outils/im1asm.py exemples/aud_sim.asm build/aud_prog.hex
; =============================================================================
.org 0x0000

        LI   R2, 0x0F80           ; zone des resultats
        LI   R3, 0xF0F0           ; LINK_STAT
        LI   R4, 0xF070           ; AUD_CTRL ; +1 = AUD_DATA, +2 = AUD_STAT (distants)

; ---- attendre que la carte E/S soit prete (LINK_STAT bit 0), 3 ms au plus (TIMER_MS : meme duree sur les deux coeurs) ----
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

; ============================ A. registres ============================
        LLI  R1, 0x80
        SW   R1, 0(R4)            ; AUD_CTRL = 0x80 : vide la FIFO
        LW   R1, 0(R4)
        SW   R1, 1(R2)            ; 0x0F81
        LLI  R1, 0x12
        SW   R1, 0(R4)            ; AMP + volume 1 (PLAY = 0 : la FIFO ne se vide pas)
        LW   R1, 0(R4)
        SW   R1, 2(R2)            ; 0x0F82
        LI   R5, 0x1000           ; mot courant
        LLI  R6, 16
a_p:    SW   R5, 1(R4)            ; AUD_DATA
        INC  R5
        DEC  R6
        BNE  a_p
        LW   R1, 2(R4)
        SW   R1, 3(R2)            ; 0x0F83 : 16 mots, aucun drapeau
        LI   R6, 1012             ; 1024 - 16 = 1008 pour remplir, + 4 refuses
a_o:    SW   R5, 1(R4)
        INC  R5
        DEC  R6
        BNE  a_o
        LW   R1, 2(R4)
        SW   R1, 4(R2)            ; 0x0F84 : pleine + debordement
        LW   R1, 2(R4)
        SW   R1, 5(R2)            ; 0x0F85 : drapeau efface par la lecture
        LLI  R1, 0x80
        SW   R1, 0(R4)            ; vide
        LW   R1, 2(R4)
        SW   R1, 6(R2)            ; 0x0F86
        LLI  R1, 0x92
        SW   R1, 0(R4)            ; vider + AMP + volume 1
        LW   R1, 0(R4)
        SW   R1, 7(R2)            ; 0x0F87
        LW   R1, 1(R4)
        SW   R1, 8(R2)            ; 0x0F88 : AUD_DATA se lit 0

; ============================ B. lecture ============================
        LLI  R1, 0x80
        SW   R1, 0(R4)            ; vide, son eteint
        LI   R5, 0x4041
        LI   R3, 0x0202
        LLI  R6, 64
b_p:    SW   R5, 1(R4)
        ADD  R5, R5, R3
        DEC  R6
        BNE  b_p
        LLI  R1, 0x03
        SW   R1, 0(R4)            ; PLAY + AMP, plein volume
        LI   R7, 0x07FF
b_w:    LW   R1, 2(R4)            ; attendre que la FIFO soit vide (niveau 0)
        AND  R1, R1, R7
        BNE  b_w
        MOV  R3, R0               ; OU des drapeaux
        LI   R6, 800
b_u:    LW   R1, 2(R4)
        OR   R3, R3, R1
        DEC  R6
        BNE  b_u
        LI   R7, 0xC000
        AND  R3, R3, R7
        SW   R3, 9(R2)            ; 0x0F89
        LLI  R1, 0x80
        SW   R1, 0(R4)            ; vide, son eteint
        LW   R1, 2(R4)            ; (une lecture pour effacer ce qui restait)
        LW   R1, 2(R4)
        SW   R1, 10(R2)           ; 0x0F8A

; ============================ C. flux continu ============================
        SW   R0, 13(R2)           ; compteurs a 0
        SW   R0, 14(R2)
        MOV  R5, R0               ; prochain mot (compteur)
        LI   R6, 650
c_f:    SW   R5, 1(R4)
        INC  R5
        DEC  R6
        BNE  c_f
        LLI  R1, 0x03
        SW   R1, 0(R4)            ; PLAY + AMP : le son part
        LI   R6, 180              ; le drapeau « sous-debit » ment au depart : le circuit le leve si PLAY arrive entre les 2 temps
c_z:    DIVU R7, R6, R6           ; d'un echantillon (1 cas sur 4, voir film.asm). On attend plus de 2 echantillons (3 200 cycles :
        ADDI R6, R6, -1           ; 180 tours de 26 cycles sur l'ancien coeur, de 20 sur le nouveau ; la division dure presque autant
        BNE  c_z                  ; sur les deux), puis une lecture l'efface. La FIFO a 650 mots : aucun vrai sous-debit possible ici.
        LW   R1, 2(R4)
        LLI  R3, 3                ; 3 salves a envoyer
c_lp:   LW   R1, 2(R4)            ; AUD_STAT
        TST  R1
        BGE  c_ok                 ; bit 15 = 0 : pas de sous-debit
        LW   R6, 13(R2)
        INC  R6
        SW   R6, 13(R2)           ; 0x0F8D
c_ok:   LI   R7, 0x4000
        AND  R6, R1, R7
        BEQ  c_ov
        LW   R6, 14(R2)
        INC  R6
        SW   R6, 14(R2)           ; 0x0F8E
c_ov:   LI   R7, 0x07FF
        AND  R1, R1, R7           ; niveau
        LI   R7, 300
        CMP  R1, R7
        BGEU c_lp                 ; assez plein : on interroge a nouveau
        LI   R6, 250              ; sous 300 mots : salve de 250 mots, sans interrogation entre deux
c_b:    SW   R5, 1(R4)
        INC  R5
        DEC  R6
        BNE  c_b
        DEC  R3
        BNE  c_lp
        LI   R7, 0x07FF           ; tout est envoye : attendre que la FIFO soit vide
c_d:    LW   R1, 2(R4)
        AND  R1, R1, R7
        BNE  c_d
        LI   R6, 400              ; encore quelques echantillons (le dernier mot est en cours)
c_w:    LW   R1, 2(R4)
        DEC  R6
        BNE  c_w
        LLI  R1, 0x80
        SW   R1, 0(R4)            ; son eteint
        LI   R6, 100              ; au moins une trame I2S (1 600 cycles) avec pa_en = 0 avant HALT (le banc regarde la derniere) :
c_e:    DIVU R7, R6, R6           ; 100 tours de 26 cycles (ancien coeur) ou de 20 (nouveau)
        ADDI R6, R6, -1
        BNE  c_e

        LI   R1, 0xD0E6
        SW   R1, 12(R2)           ; 0x0F8C : fini
        HALT

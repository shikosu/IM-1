; =============================================================================
;  gfx_link_test.asm : TEST DE LA LIAISON carte CPU - carte GRAPHIQUE (rapport 16, etape 1)
;  (aucun texte affiche ne contient « > » suivi d'une espace : im1send.py et l'emulateur y verraient l'invite du moniteur)
;
;    1. LINK_STAT (0xF0F0) [2] : la carte graphique est-elle prete ?  GFX_ID (0xF0A0) doit valoir 0x6F01.
;       Carte absente : message, fin (les lectures rendent 0 tout de suite, rien ne se bloque).
;       Carte prete mais muette (GFX_ID lu 0 et LINK_STAT[3] = delai depasse : fil REQ ou ACK) : message, fin.
;    2. GFX_STAT, GFX_FREE, GFX_ERR au depart
;    3. NOUT x NIN passes ; chaque passe envoie KPASS paquets entre deux lectures de GFX_CNT :
;         bits baladeurs a 1 puis a 0 dans GFX_TEST (32 valeurs, ecriture + relecture)
;         0x0000, 0xFFFF, 0x5555, 0xAAAA dans GFX_TEST
;         16 valeurs pseudo-aleatoires dans GFX_TEST (xorshift 16 bits, la suite continue d'une passe a l'autre)
;         rafale de 8 puis de 32 ecritures POSTEES (GFX_TEST et GWIN_BANK a tour de role), suivie de la relecture des deux
;         bits baladeurs dans GWIN_BANK (registre du domaine du coeur, 10 bits : on attend valeur ET 0x3FF)
;         GFX_CNT (fin) - GFX_CNT (debut) doit valoir KPASS
;       Le bus fait 8 bits : un fil AD[n] coupe ou colle touche les bits n ET n+8 (et aussi les adresses).
;       Aucun affichage pendant une passe : chaque caractere affiche envoie lui aussi des paquets (miroir de la VRAM).
;       Un point a l'ecran et les LEDs de la carte graphique (GFX_LEDS, bit 6 = prise de main) comptent les tours.
;    4. erreurs (les 4 premieres en detail : attendu / lu), GFX_CNT, GFX_ERR, LINK_STAT, duree
;       -> « RESULTAT : OK » ou « RESULTAT : ECHEC » ; LEDs de la carte graphique : 6 allumees = OK, 0 2 4 = ECHEC
;       (elles restent ainsi jusqu'au prochain reset : S1 de la carte CPU)
;
;  Lancer : python3 outils/im1send.py exemples/gfx_link_test.asm --timeout 10    (ou --follow, puis Ctrl-C a la fin)
;  Duree de la partie 3 : environ 2,5 s (6 400 passes de 214 paquets = 1,4 million ; 387 us par passe dans l'emulateur,
;  avec une lecture = 5 + 12 cycles, rapport 16 §5.2) ; NOUT = 1, NIN = 1 : une seule passe.
; =============================================================================
.org 0x1100
.equ STAT,   0xF0F0           ; LINK_STAT : [2] carte graphique prete, [3] delai depasse cote graphique (efface a la lecture)
.equ GFX,    0xF0A0           ; +0 GFX_ID, +1 GFX_STAT, +2 GFX_FREE, +5 GFX_TEST, +6 GFX_CNT, +7 GFX_ERR, +8 GWIN_BANK, +15 GFX_LEDS
.equ TEST,   0xF0A5           ; GFX_TEST
.equ BANK,   0xF0A8           ; GWIN_BANK
.equ TIMER,  0xF020
.equ NOUT,   16               ; tours exterieurs = points a l'ecran (1 a 63)
.equ NIN,    400              ; passes par point (1 a 65535 ; 0 = 65 536)
.equ KPASS,  213              ; paquets d'une passe apres la 1re lecture de GFX_CNT, la 2e comprise :
                              ; 64 (bits, GFX_TEST) + 8 (fixes) + 32 (aleatoires) + 10 (rafale 8) + 34 (rafale 32)
                              ; + 64 (bits, GWIN_BANK) + 1 (lecture de GFX_CNT)

        PUSH R7
        LI   R2, vars
        SW   R0, 1(R2)            ; erreurs
        SW   R0, 10(R2)           ; erreurs detaillees
        LI   R1, m_titre
        CALL ps

; ---- 1. la carte est-elle prete ? quel identifiant ? ----
        LI   R2, STAT
        LW   R1, 0(R2)            ; (efface aussi un ancien « delai depasse »)
        LI   R2, vars
        SW   R1, 0(R2)
        LI   R1, m_stat
        CALL ps
        LI   R2, vars
        LW   R1, 0(R2)
        CALL ph
        LI   R1, m_id
        CALL ps
        LI   R2, GFX
        LW   R1, 0(R2)            ; GFX_ID (carte absente : 0x0000 tout de suite)
        LI   R2, vars
        SW   R1, 13(R2)
        CALL ph
        LI   R2, vars
        LW   R1, 0(R2)
        LLI  R3, 4
        AND  R1, R1, R3
        BNE  present
        CALL nl
        LI   R1, m_absent
        CALL ps
        POP  R7
        RET
present: LI  R2, STAT
        LW   R1, 0(R2)            ; [3] = 1 : un paquet est reste sans reponse depuis la 1re lecture
        LLI  R3, 8
        AND  R1, R1, R3
        BEQ  repond
        LI   R2, vars
        LW   R1, 13(R2)
        CMP  R1, R0
        BNE  repond               ; GFX_ID est arrive : la carte repond (la suite dira ce qui ne va pas)
        CALL nl
        LI   R1, m_muette
        CALL ps
        POP  R7
        RET
repond: LI   R2, vars
        LW   R5, 13(R2)           ; lu
        LI   R3, 0x6F01           ; attendu
        CMP  R5, R3
        BEQ  id_ok
        LLI  R1, 8                ; erreur n° 8 : GFX_ID
        SW   R1, 11(R2)
        CALL err
        LI   R1, m_badid
        CALL ps
        B    etat
id_ok:  LI   R1, m_idok
        CALL ps

; ---- 2. etat de depart ----
etat:   LI   R1, m_gstat
        CALL ps
        LI   R2, GFX
        LW   R1, 1(R2)            ; GFX_STAT
        LI   R2, vars
        SW   R1, 0(R2)
        CALL ph
        LI   R2, vars
        LW   R1, 0(R2)
        LLI  R3, 0x20
        AND  R1, R1, R3
        BEQ  et_480
        LI   R1, m_720
        B    et_res
et_480: LI   R1, m_480
et_res: CALL ps
        LI   R1, m_free
        CALL ps
        LI   R2, GFX
        LW   R1, 2(R2)            ; GFX_FREE
        CALL ph
        LI   R1, m_gerr
        CALL ps
        LI   R2, GFX
        LW   R1, 7(R2)            ; GFX_ERR au depart
        LI   R2, vars
        SW   R1, 8(R2)
        CALL ph
        CALL nl

; ---- 3. la grande boucle ----
        LI   R1, m_big
        CALL ps
        LI   R2, vars
        LLI  R1, NOUT
        SW   R1, 2(R2)            ; tours exterieurs restants
        LI   R1, 0xACE1
        SW   R1, 3(R2)            ; graine de la suite pseudo-aleatoire (jamais 0)
        LI   R3, TIMER
        LW   R1, 0(R3)
        SW   R1, 7(R2)            ; heure de depart (ms)
        LI   R3, GFX
        LLI  R1, 0x40
        SW   R1, 15(R3)           ; GFX_LEDS : prise de main, toutes eteintes
outer:  LI   R2, vars
        LI   R1, NIN
        SW   R1, 4(R2)            ; passes restantes dans ce tour
inner:  CALL pass
        LI   R2, vars
        LW   R1, 4(R2)
        DEC  R1
        SW   R1, 4(R2)
        CMP  R1, R0
        BNE  inner
        LW   R1, 2(R2)
        DEC  R1
        SW   R1, 2(R2)
        LLI  R3, NOUT
        SUB  R1, R3, R1           ; tours faits
        LLI  R3, 0x3F
        AND  R1, R1, R3
        LLI  R3, 0x40
        OR   R1, R1, R3
        LI   R3, GFX
        SW   R1, 15(R3)           ; les LEDs de la carte graphique comptent les tours
        LLI  R1, 0x2E             ; '.'
        CALL pc
        LI   R2, vars
        LW   R1, 2(R2)
        CMP  R1, R0
        BNE  outer
        CALL nl
        LI   R3, GFX
        SW   R0, 8(R3)            ; GWIN_BANK = 0 (sa valeur au reset)

; ---- 4. bilan ----
        LI   R3, TIMER
        LW   R1, 0(R3)
        LI   R2, vars
        LW   R3, 7(R2)
        SUB  R1, R1, R3
        SW   R1, 7(R2)            ; duree (ms)
        LI   R3, GFX
        LW   R1, 7(R3)
        SW   R1, 9(R2)            ; GFX_ERR a la fin
        LI   R3, STAT
        LW   R1, 0(R3)
        SW   R1, 5(R2)            ; LINK_STAT a la fin ([3] = un delai depasse pendant le test)
        LI   R1, m_nerr
        CALL ps
        LI   R2, vars
        LW   R1, 1(R2)
        CALL ph
        CALL nl
        LLI  R4, 0                ; erreurs detaillees affichees
dt_lp:  LI   R2, vars
        LW   R1, 10(R2)
        CMP  R4, R1
        BGEU dt_end
        ADD  R1, R4, R4
        ADD  R1, R1, R4
        LI   R3, errs
        ADD  R1, R1, R3
        SW   R1, 0(R2)            ; vars+0 = entree (code, attendu, lu)
        LI   R1, m_err
        CALL ps
        LI   R2, vars
        LW   R2, 0(R2)
        LW   R1, 0(R2)            ; code
        LI   R2, codes-1
        ADD  R2, R2, R1
        LW   R1, 0(R2)            ; nom du sous-test
        CALL ps
        LI   R1, m_att
        CALL ps
        LI   R2, vars
        LW   R2, 0(R2)
        LW   R1, 1(R2)            ; attendu
        CALL ph
        LI   R1, m_lu
        CALL ps
        LI   R2, vars
        LW   R2, 0(R2)
        LW   R1, 2(R2)            ; lu
        CALL ph
        CALL nl
        INC  R4
        B    dt_lp
dt_end: LI   R1, m_cnt
        CALL ps
        LI   R2, GFX
        LW   R1, 6(R2)            ; GFX_CNT (pour information)
        CALL ph
        LI   R1, m_gerr2
        CALL ps
        LI   R2, vars
        LW   R1, 9(R2)
        CALL ph
        LI   R1, m_debut
        CALL ps
        LI   R2, vars
        LW   R1, 8(R2)
        CALL ph
        LI   R1, m_stat2
        CALL ps
        LI   R2, vars
        LW   R1, 5(R2)
        CALL ph
        CALL nl
        LI   R1, m_dur
        CALL ps
        LI   R2, vars
        LW   R1, 7(R2)
        CALL ph
        LI   R1, m_ms
        CALL ps
        ; OK = aucune erreur, GFX_ERR n'a pas bouge, LINK_STAT[3:2] = 01 (prete, aucun delai depasse)
        LI   R2, vars
        LW   R1, 1(R2)
        CMP  R1, R0
        BNE  ko
        LW   R1, 8(R2)
        LW   R3, 9(R2)
        CMP  R1, R3
        BNE  ko
        LW   R1, 5(R2)
        LLI  R3, 0x0C
        AND  R1, R1, R3
        LLI  R3, 4
        CMP  R1, R3
        BNE  ko
        LI   R1, m_ok
        CALL ps
        LLI  R1, 0x7F             ; LEDs : prise de main, les 6 allumees
        B    fin
ko:     LI   R1, m_ko
        CALL ps
        LLI  R1, 0x55             ; LEDs : prise de main, 0, 2 et 4 allumees
fin:    LI   R2, GFX
        SW   R1, 15(R2)
        LI   R1, m_fin
        CALL ps
        POP  R7
        RET

; ---- pass : une passe (KPASS + 1 paquets, aucun affichage) ----
pass:   PUSH R7
        LI   R4, GFX
        LW   R1, 6(R4)            ; GFX_CNT au debut (ce paquet est compte dedans)
        LI   R2, vars
        SW   R1, 6(R2)
        LLI  R1, 1                ; 1 : bits baladeurs dans GFX_TEST
        SW   R1, 11(R2)
        LI   R1, 0xFFFF
        SW   R1, 12(R2)           ; masque
        LI   R2, TEST
        CALL walk
        LI   R2, vars
        LLI  R1, 2                ; 2 : valeurs fixes
        SW   R1, 11(R2)
        LI   R2, TEST
        LLI  R4, 0
pa_k:   LI   R5, consts
        ADD  R5, R5, R4
        LW   R1, 0(R5)
        LI   R3, 0xFFFF
        CALL chk
        INC  R4
        LLI  R5, 4
        CMP  R4, R5
        BNE  pa_k
        LI   R2, vars
        LLI  R1, 3                ; 3 : suite pseudo-aleatoire
        SW   R1, 11(R2)
        LLI  R4, 16
pa_r:   CALL rnd
        LI   R2, TEST
        LI   R3, 0xFFFF
        CALL chk
        DEC  R4
        BNE  pa_r
        LI   R2, vars
        LLI  R1, 4                ; 4 : rafale de 8
        SW   R1, 11(R2)
        LLI  R4, 8
        CALL raf
        LI   R2, vars
        LLI  R1, 5                ; 5 : rafale de 32
        SW   R1, 11(R2)
        LLI  R4, 32
        CALL raf
        LI   R2, vars
        LLI  R1, 6                ; 6 : bits baladeurs dans GWIN_BANK (10 bits)
        SW   R1, 11(R2)
        LI   R1, 0x03FF
        SW   R1, 12(R2)
        LI   R2, BANK
        CALL walk
        LI   R4, GFX
        LW   R1, 6(R4)            ; GFX_CNT a la fin
        LI   R2, vars
        LW   R3, 6(R2)
        SUB  R5, R1, R3           ; lu : paquets comptes par la carte
        LI   R3, KPASS            ; attendu : paquets envoyes
        LLI  R1, 7                ; 7 : GFX_CNT
        SW   R1, 11(R2)
        CMP  R5, R3
        BEQ  pa_end
        CALL err
pa_end: POP  R7
        RET

; ---- walk : bits baladeurs a 1 puis a 0 dans le registre d'adresse R2 (32 valeurs, 64 paquets) ; masque en vars+12 ----
walk:   PUSH R7
        LLI  R4, 1                ; 1 << b
wk_lp:  MOV  R1, R4
        LI   R3, vars
        LW   R3, 12(R3)
        CALL chk
        LI   R3, 0xFFFF
        XOR  R1, R4, R3           ; ~(1 << b)
        LI   R3, vars
        LW   R3, 12(R3)
        CALL chk
        ADD  R4, R4, R4
        BNE  wk_lp                ; apres le bit 15, R4 devient 0
        POP  R7
        RET

; ---- raf : rafale de R4 ecritures postees (R4 multiple de 8), GFX_TEST et GWIN_BANK a tour de role, puis relecture
;      des deux : ils doivent valoir les DERNIERES valeurs ecrites (R4 + 2 paquets). Les valeurs sont preparees avant,
;      dans « burst », pour que les ecritures se suivent de pres (LW + SW = 8 cycles par ecriture, le bus en prend 12 :
;      la FIFO de 8 du pont se remplit pendant la rafale de 32 et le CPU attend) ----
raf:    PUSH R7
        PUSH R4
rf_f:   CALL rnd                  ; R1 = valeur suivante (garde R4)
        LI   R2, burst-1
        ADD  R2, R2, R4
        SW   R1, 0(R2)
        DEC  R4
        BNE  rf_f
        LW   R3, 0(R6)            ; R3 = R4 du depart
        LLI  R1, 3
        SRL  R3, R3, R1           ; groupes de 8 ecritures
        LI   R2, burst
        LI   R4, GFX
rf_w:   LW   R1, 0(R2)
        SW   R1, 5(R4)            ; GFX_TEST
        LW   R1, 1(R2)
        SW   R1, 8(R4)            ; GWIN_BANK
        LW   R1, 2(R2)
        SW   R1, 5(R4)
        LW   R1, 3(R2)
        SW   R1, 8(R4)
        LW   R1, 4(R2)
        SW   R1, 5(R4)
        LW   R1, 5(R2)
        SW   R1, 8(R4)
        LW   R1, 6(R2)
        SW   R1, 5(R4)
        LW   R1, 7(R2)
        SW   R1, 8(R4)
        ADDI R2, R2, 8
        DEC  R3
        BNE  rf_w
        LW   R3, -2(R2)           ; attendu : derniere valeur de GFX_TEST
        LW   R5, 5(R4)            ; lu (cette lecture part apres toutes les ecritures de la rafale)
        CMP  R5, R3
        BEQ  rf_b
        CALL err
rf_b:   LW   R3, -1(R2)           ; derniere valeur de GWIN_BANK, sur 10 bits
        LI   R1, 0x03FF
        AND  R3, R3, R1
        LW   R5, 8(R4)
        CMP  R5, R3
        BEQ  rf_end
        CALL err
rf_end: POP  R4
        POP  R7
        RET

; ---- rnd : R1 = valeur suivante de la suite xorshift 16 bits (7, 9, 8) gardee en vars+3. Garde R4 ; detruit R2, R3, R5 ----
rnd:    LI   R2, vars
        LW   R1, 3(R2)
        LLI  R3, 7
        SLL  R5, R1, R3
        XOR  R1, R1, R5
        LLI  R3, 9
        SRL  R5, R1, R3
        XOR  R1, R1, R5
        LLI  R3, 8
        SLL  R5, R1, R3
        XOR  R1, R1, R5
        SW   R1, 3(R2)
        RET

; ---- chk : ecrit R1 a l'adresse R2 puis relit (2 paquets) ; attendu = R1 ET R3. Garde R1, R2, R4 ; R3 = attendu, R5 = lu ----
chk:    AND  R3, R1, R3
        SW   R1, 0(R2)
        LW   R5, 0(R2)
        CMP  R5, R3
        BNE  err                  ; err revient directement a l'appelant de chk
        RET

; ---- err : une erreur du sous-test vars+11 (R3 = attendu, R5 = lu) : compte (sature a FFFF), garde les 4 premieres.
;      Aucun acces a la carte, aucun affichage. Garde R1 a R5 ----
err:    PUSH R1
        PUSH R2
        PUSH R4
        LI   R2, vars
        LW   R1, 1(R2)
        INC  R1
        BEQ  er_sat               ; deja 0xFFFF erreurs : on ne compte plus
        SW   R1, 1(R2)
er_sat: LW   R1, 10(R2)           ; erreurs deja detaillees
        LLI  R4, 4
        CMP  R1, R4
        BGEU er_ret
        ADDI R4, R1, 1
        SW   R4, 10(R2)
        ADD  R4, R1, R1
        ADD  R4, R4, R1           ; 3 x n
        LW   R1, 11(R2)           ; code du sous-test
        LI   R2, errs
        ADD  R2, R2, R4
        SW   R1, 0(R2)
        SW   R3, 1(R2)            ; attendu
        SW   R5, 2(R2)            ; lu
er_ret: POP  R4
        POP  R2
        POP  R1
        RET

; ---- appels du moniteur (table de saut : putc 0x10, puts 0x12, print_hex16 0x13) ----
pc:     PUSH R7
        LLI  R5, 0x10
        JALR R7, R5, 0
        POP  R7
        RET
ps:     PUSH R7
        LLI  R5, 0x12
        JALR R7, R5, 0
        POP  R7
        RET
ph:     PUSH R7
        LLI  R5, 0x13
        JALR R7, R5, 0
        POP  R7
        RET
nl:     PUSH R7
        LLI  R1, 0x0D
        CALL pc
        POP  R7
        RET

; ---- donnees ----
consts: .word 0x0000, 0xFFFF, 0x5555, 0xAAAA
codes:  .word m_c1, m_c2, m_c3, m_c4, m_c5, m_c6, m_c7, m_c8

; ---- textes ----
m_titre:  .string "Test de la liaison carte CPU - carte graphique (rapport 16, etape 1)\r"
m_stat:   .string "LINK_STAT = "
m_id:     .string "  GFX_ID = "
m_absent: .string "Carte graphique ABSENTE (LINK_STAT[2] = 0) : rien a tester. Verifier : carte graphique programmee,\rmasse commune, CLK (77), RST_N (73), fil RDY_N : CPU 41 <- 48. LED 4 de la carte graphique = horloge\ret reset du bus recus. Sans carte graphique, le reste d'IM-1 marche comme avant.\rfin du test\r"
m_muette: .string "La carte graphique est prete mais NE REPOND PAS (LINK_STAT[3] = delai depasse).\rVerifier les fils REQ : CPU 72 vers 80, ACK : CPU 71 <- 86, et WE (74).\rRESULTAT : ECHEC\rfin du test\r"
m_idok:   .string " (carte graphique, version 01)\r"
m_badid:  .string " : ATTENDU 6F01. Verifier les fils AD[0..7] (75 27 28 25 26 29 30 31) et ACK (CPU 71 <- 86)\r"
m_gstat:  .string "GFX_STAT = "
m_720:    .string " (1280x720)"
m_480:    .string " (640x480)"
m_free:   .string "  GFX_FREE = "
m_gerr:   .string "  GFX_ERR = "
m_big:    .string "ecritures + relectures (un point = NIN passes) :\r"
m_nerr:   .string "erreurs : "
m_err:    .string "  ERREUR "
m_att:    .string " : attendu "
m_lu:     .string " lu "
m_cnt:    .string "GFX_CNT = "
m_gerr2:  .string "  GFX_ERR = "
m_debut:  .string " (au depart "
m_stat2:  .string ")  LINK_STAT = "
m_dur:    .string "duree : "
m_ms:     .string " ms (hexa)\r"
m_ok:     .string "RESULTAT : OK, la liaison avec la carte graphique est juste\r"
m_ko:     .string "RESULTAT : ECHEC (voir les lignes au-dessus ; un fil AD[n] abime touche les bits n et n+8)\r"
m_fin:    .string "LEDs de la carte graphique : 6 allumees = OK, 0 2 4 = ECHEC (jusqu'au prochain reset)\rfin du test\r"
m_c1:     .string "GFX_TEST bits baladeurs"
m_c2:     .string "GFX_TEST valeur fixe"
m_c3:     .string "GFX_TEST suite pseudo-aleatoire"
m_c4:     .string "rafale de 8"
m_c5:     .string "rafale de 32"
m_c6:     .string "GWIN_BANK bits baladeurs"
m_c7:     .string "GFX_CNT paquets d'une passe"
m_c8:     .string "GFX_ID"

; ---- variables : +0 tampon, +1 erreurs, +2 tours exterieurs restants, +3 graine, +4 passes restantes,
;      +5 LINK_STAT final, +6 GFX_CNT au debut de la passe, +7 heure de depart puis duree, +8 GFX_ERR au depart,
;      +9 GFX_ERR a la fin, +10 erreurs detaillees (0 a 4), +11 code du sous-test, +12 masque, +13 GFX_ID lu
vars:   .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
errs:   .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
burst:  .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0

; =============================================================================
;  gfx_sdram.asm : ESSAI DE LA SDRAM DE LA CARTE GRAPHIQUE (rapport 16, etape 3)
;  (aucun texte affiche ne contient « > » suivi d'une espace : im1send.py et l'emulateur y verraient l'invite du moniteur)
;
;  La carte graphique a sa propre SDRAM : 4 M mots de 16 bits (§7.1), vue par le CPU a travers la FENETRE 0xE000-0xEFFF :
;  mot n° GWIN_BANK x 4 096 + (A - 0xE000). A la mise sous tension la carte ecrit un motif dans toute la SDRAM puis le relit
;  (AUTO-TEST, ≈ 58 ms) : GFX_STAT[8] = fini, [4] = SDRAM prete (aucune erreur), [9] = erreur ; LED 3 de la carte graphique.
;  La capture des lectures est reglable (GFX_SDCAL : [2] front de clk_core, [1:0] rd_extra : 8 reglages) : sur la vraie
;  carte on ne sait pas d'avance lequel convient (§9). Ce programme le cherche, puis verifie la fenetre.
;
;    1. AUTO-TEST : attend GFX_STAT[8] (au plus 300 ms), affiche le resultat et GFX_SDCAL. Puis essaie les 8 reglages de
;       capture (chacun relance l'auto-test par GFX_SDCAL[15] = 1 : ≈ 58 ms), affiche lesquels passent, et garde le reglage
;       du MILIEU de la plage qui passe (le plus loin des deux bords). Si le reglage de depart passait deja, il est garde
;       (la liste montre la marge). Si AUCUN reglage ne passe, la capture n'est pas seule en cause (fil DQ, ligne
;       d'adresse) : le meilleur reglage est cherche par la fenetre (256 mots relus avec chaque reglage), le test continue.
;    2. FENETRE : 8 motifs ecrits puis relus sur 5 banques de la fenetre (GWIN_BANK = 0, 1, 0x155, 0x2AA, 0x3FF) :
;         adresse, adresse inversee, damier 5555/AAAA, damier AAAA/5555, 0000, FFFF, un 1 qui se promene, un 0 qui se promene
;       (toutes les banques sont ecrites avant d'etre relues : deux banques repliees l'une sur l'autre se voient).
;       FILS DQ : le mot pair passe par DQ0-15, le mot impair par DQ16-31 ; un bit toujours lu 0 (ou 1) alors que le motif
;       dit 1 (ou 0) = fil DQ n colle : le numero est affiche (16 x parite + bit).
;       LIGNES D'ADRESSE : pour chacune des 22 lignes A16[0..21] (A[0..11] du CPU, puis les 10 bits de GWIN_BANK) on ecrit
;       un mot en 0, un autre a l'adresse 2^k, et on relit : si le mot de 0 a change, la ligne k est coupee ou collee ;
;       le numero est affiche, avec sa place dans la puce (colonne, banque, ligne). Les bits DQ deja trouves defectueux
;       sont ignores dans cette comparaison.
;    3. VITESSE (mesure grossiere avec TIMER_MS, 0xF020) : 15 x 4 096 mots ecrits, puis 8 x 4 096 mots lus, en k mots/s
;       (a 25,2 MHz : une ecriture tient 12 cycles de bus ≈ 2 100 k mots/s ; une lecture 5 + 12 + ≈ 7 cycles ≈ 1 000).
;    4. « RESULTAT : OK » ou « RESULTAT : ECHEC (...) » a l'ecran de la carte CPU et sur l'UART.
;       Une touche (clavier USB ou terminal) : retour au moniteur.
;  Carte graphique absente (LINK_STAT[2] = 0) : message, fin (rien ne se bloque).
;  Le reglage GFX_SDCAL trouve reste dans la carte jusqu'a sa mise hors tension (il survit au reset du bus) : pour le garder,
;  le recopier dans le parametre SDCAL_INIT du bitstream de la carte graphique.
;
;  Lancer : python3 outils/im1send.py exemples/gfx_sdram.asm --follow     (ou « run gfx_sdram.imx »)
;  Duree : environ 1 s (auto-test relance 9 fois = 0,55 s, motifs 0,5 s, vitesse 0,1 s).
;  Memoire : le tampon BUF (0x4000-0x4FFF) sert a preparer les motifs ; la pile est celle du moniteur.
; =============================================================================
.org 0x1100
.equ GFX,    0xF0A0           ; +0 GFX_ID, +1 GFX_STAT, +8 GWIN_BANK, +14 GFX_SDCAL
.equ STATL,  0xF0F0           ; LINK_STAT : [2] carte graphique prete
.equ TIMER,  0xF020           ; TIMER_MS : millisecondes
.equ BANK,   0xF0A8           ; GWIN_BANK
.equ WIN,    0xE000           ; fenetre sur la SDRAM de la carte graphique
.equ KBD,    0xF000
.equ UART,   0xF040
.equ BUF,    0x4000           ; tampon de 4 096 mots (RAM utilisateur)
.equ NBK,    5                ; banques essayees (table « banks »)
.equ NREPW,  15               ; passes d'ecriture de la mesure de vitesse (x 4 096 mots = 61 440 mots)
.equ NREPR,  8                ; passes de lecture (x 4 096 mots = 32 768 mots)
.equ TLIM,   300              ; ms : delai maximum d'un auto-test
; variables (« vars », 32 mots)
.equ V_FAIL,   0              ; bits d'echec : 1 auto-test, 2 motifs, 4 lignes d'adresse, 8 auto-test sans fin, 16 fil DQ
.equ V_SD0,    1              ; GFX_SDCAL au depart
.equ V_CHOIX,  2              ; reglage retenu
.equ V_MASK,   3              ; reglages qui passent (bit k = reglage k)
.equ V_K,      4              ; compteur de boucle
.equ V_STAT,   5              ; derniere GFX_STAT lue en fin d'auto-test
.equ V_T0,     6              ; heure de depart (TIMER_MS)
.equ V_DUREE,  7              ; duree du dernier auto-test (ms)
.equ V_P0,     8              ; l'auto-test de depart a reussi
.equ V_FIRST,  9              ; 1er instant qui passe + 1 (0 = aucun)
.equ V_LAST,   10             ; dernier instant qui passe + 1
.equ V_NBAD,   11             ; mots faux (recherche par la fenetre)
.equ V_MIN,    12             ; plus petit nombre de mots faux
.equ V_NERR,   13             ; mots faux des motifs
.equ V_S0E,    14             ; bits lus 0 au lieu de 1, mots pairs
.equ V_S1E,    15             ; bits lus 1 au lieu de 0, mots pairs
.equ V_S0O,    16             ; idem, mots impairs
.equ V_S1O,    17
.equ V_NFIRST, 18             ; erreurs gardees en detail (0 a 3)
.equ V_PID,    19             ; motif en cours
.equ V_BI,     20             ; indice de la banque en cours
.equ V_CURBANK, 21            ; banque en cours
.equ V_N0,     22             ; V_NERR avant le motif
.equ V_NDQ,    23             ; fils DQ defectueux
.equ V_GM0,    24             ; bits sains, mots pairs
.equ V_GM1,    25             ; bits sains, mots impairs
.equ V_ABK,    26             ; banque de la ligne d'adresse essayee
.equ V_AOF,    27             ; adresse de la fenetre de la ligne d'adresse essayee
.equ V_ABL,    28             ; lignes d'adresse suspectes, A16[15:0]
.equ V_ABH,    29             ; A16[21:16]
.equ V_MSW,    30             ; ms de la mesure d'ecriture
.equ V_MSR,    31             ; ms de la mesure de lecture

        PUSH R7
        LI   R2, vars
        LLI  R3, 32
cl_v:   SW   R0, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, -1
        BNE  cl_v
        CALL drain                ; touches en attente (fin de la commande qui a lance le programme)
        LI   R1, m_titre
        CALL ps

; ---- 0. la carte graphique est-elle la ? ----
        LI   R2, STATL
        LW   R1, 0(R2)
        LLI  R3, 4
        AND  R1, R1, R3
        BNE  c_pres
        LI   R1, m_abs
        CALL ps
        POP  R7
        RET
c_pres: LI   R2, GFX
        LW   R1, 0(R2)            ; GFX_ID
        LI   R3, 0x6F01
        CMP  R1, R3
        BEQ  c_id
        PUSH R1
        LI   R1, m_bad1
        CALL ps
        POP  R1
        CALL ph
        LI   R1, m_bad2
        CALL ps
        POP  R7
        RET
c_id:   LI   R1, m_id
        CALL ps
        CALL ph_auto
        LI   R2, vars
        LW   R1, V_FAIL(R2)
        LLI  R3, 8
        AND  R1, R1, R3
        BNE  c_fin                ; auto-test sans fin : la fenetre ne peut pas marcher, on n'insiste pas
        CALL ph_fen
        CALL ph_vit
c_fin:  CALL ph_fin
        CALL getc
        POP  R7
        RET

; =============================================================================
;  1. auto-test et reglage de la capture
; =============================================================================
ph_auto: PUSH R7
        LI   R1, m_t1
        CALL ps
        LI   R2, GFX
        LW   R1, 14(R2)           ; GFX_SDCAL
        LLI  R3, 7
        AND  R1, R1, R3
        LI   R2, vars
        SW   R1, V_SD0(R2)
        SW   R1, V_CHOIX(R2)
        LI   R1, m_sd0
        CALL ps
        LI   R2, vars
        LW   R1, V_SD0(R2)
        CALL pset
        LI   R1, m_cr
        CALL ps
        CALL waitfin              ; R1 = 1 si GFX_STAT[8] = 1 dans les TLIM ms
        TST  R1
        BNE  pa_fin
        LI   R1, m_nofin
        CALL ps
        LI   R2, vars
        LLI  R1, 8
        SW   R1, V_FAIL(R2)
        POP  R7
        RET
pa_fin: LI   R1, m_fini
        CALL ps
        LI   R2, vars
        LW   R1, V_STAT(R2)
        CALL ph
        CALL pverd                ; R1 = 1 si [4] = 1 et [9] = 0
        LI   R2, vars
        SW   R1, V_P0(R2)
        LI   R1, m_cr
        CALL ps
        CALL scan                 ; V_MASK = les reglages qui passent
        LI   R2, vars
        LW   R1, V_P0(R2)
        TST  R1
        BNE  pa_keep
        LW   R1, V_MASK(R2)
        TST  R1
        BEQ  pa_none
        CALL mid                  ; milieu de la plage
        B    pa_set
pa_keep: LI  R2, vars
        LW   R1, V_SD0(R2)        ; le reglage de depart passait : on le garde
pa_set: LI   R2, vars
        SW   R1, V_CHOIX(R2)
        LI   R1, m_choix
        CALL ps
        LI   R2, vars
        LW   R1, V_CHOIX(R2)
        CALL pset
        LI   R1, m_cr
        CALL ps
        LI   R2, vars
        LW   R1, V_CHOIX(R2)
        CALL relance              ; auto-test avec ce reglage (et GFX_SDCAL le garde)
        TST  R1
        BNE  ps_f2
        LI   R1, m_nofin
        CALL ps
        LI   R2, vars
        LLI  R1, 9
        SW   R1, V_FAIL(R2)
        POP  R7
        RET
ps_f2:  LI   R1, m_conf
        CALL ps
        LI   R2, vars
        LW   R1, V_STAT(R2)
        CALL ph
        CALL pverd
        TST  R1
        BNE  pa_ok2
        LI   R2, vars
        LW   R1, V_FAIL(R2)
        LLI  R3, 1
        OR   R1, R1, R3
        SW   R1, V_FAIL(R2)
pa_ok2: LI   R1, m_dur1
        CALL ps
        LI   R2, vars
        LW   R1, V_DUREE(R2)
        CALL pd
        LI   R1, m_dur2
        CALL ps
        LI   R2, vars
        LW   R1, V_CHOIX(R2)
        LW   R3, V_SD0(R2)
        CMP  R1, R3
        BEQ  pa_end
        LI   R1, m_garde          ; le reglage a change : le dire
        CALL ps
pa_end: POP  R7
        RET
pa_none: LI  R1, m_aucun
        CALL ps
        LI   R2, vars
        LW   R1, V_FAIL(R2)
        LLI  R3, 1
        OR   R1, R1, R3
        SW   R1, V_FAIL(R2)
        CALL winscan              ; R1 = reglage, 0xFFFF = aucun
        LI   R3, 0xFFFF
        CMP  R1, R3
        BNE  pn_ok
        LI   R2, vars
        LW   R1, V_SD0(R2)
pn_ok:  LI   R2, vars
        SW   R1, V_CHOIX(R2)
        LI   R2, GFX
        SW   R1, 14(R2)           ; GFX_SDCAL = reglage retenu (sans relancer l'auto-test)
        LI   R1, m_choixw
        CALL ps
        LI   R2, vars
        LW   R1, V_CHOIX(R2)
        CALL pset
        LI   R1, m_cr
        CALL ps
        POP  R7
        RET

; ---- waitfin : attend GFX_STAT[8] pendant TLIM ms. Rend R1 = 1 (fini, GFX_STAT dans V_STAT) ou 0. Detruit R1 a R5 ----
waitfin: LI  R5, TIMER
        LW   R3, 0(R5)            ; heure de depart
        LI   R2, GFX
wf_lp:  LW   R1, 1(R2)            ; GFX_STAT
        LI   R4, 0x0100
        AND  R4, R1, R4
        BNE  wf_ok
        LW   R4, 0(R5)
        SUB  R4, R4, R3
        LI   R1, TLIM
        CMP  R4, R1
        BLTU wf_lp
        MOV  R1, R0
        RET
wf_ok:  LI   R2, vars
        SW   R1, V_STAT(R2)
        LLI  R1, 1
        RET

; ---- relance : R1 = reglage ; ecrit GFX_SDCAL = 0x8000 + reglage (relance l'auto-test), attend la fin.
;      Rend R1 = 1 si fini (V_STAT, V_DUREE en ms) ou 0. Detruit R1 a R5 ----
relance: PUSH R7
        LI   R5, TIMER
        LW   R3, 0(R5)
        LI   R4, vars
        SW   R3, V_T0(R4)
        LI   R3, 0x8000
        OR   R1, R1, R3
        LI   R2, GFX
        SW   R1, 14(R2)
        LW   R3, 0(R5)
        ADDI R3, R3, 2
rl_w:   LW   R4, 0(R5)            ; on laisse passer 1 a 2 ms : GFX_STAT[8] a le temps de retomber
        SUB  R4, R4, R3
        TST  R4                   ; V = 0 : le signe de l'ecart seul (juste aussi quand le compteur passe 0x8000)
        BLT  rl_w
        CALL waitfin
        TST  R1
        BEQ  rl_end
        LI   R5, TIMER
        LW   R3, 0(R5)
        LI   R4, vars
        LW   R2, V_T0(R4)
        SUB  R3, R3, R2
        SW   R3, V_DUREE(R4)
        LLI  R1, 1
rl_end: POP  R7
        RET

; ---- pverd : « : OK » ou « : ERREUR » d'apres V_STAT ; R1 = 1 si [4] = 1 et [9] = 0 ----
pverd:  PUSH R7
        LI   R2, vars
        LW   R1, V_STAT(R2)
        LI   R3, 0x0210
        AND  R1, R1, R3
        LI   R3, 0x0010
        CMP  R1, R3
        BEQ  pv_ok
        LI   R1, m_erreur
        CALL ps
        LLI  R1, 0
        POP  R7
        RET
pv_ok:  LI   R1, m_okv
        CALL ps
        LLI  R1, 1
        POP  R7
        RET

; ---- pset : R1 = reglage 0 a 7 : « 4 : front descendant, rd_extra 0 » ----
pset:   PUSH R7
        PUSH R1
        LLI  R3, 0x30
        ADD  R1, R1, R3
        CALL pc
        LI   R1, m_fr
        CALL ps
        LW   R1, 0(R6)
        LLI  R3, 4
        AND  R1, R1, R3
        BNE  pt_d
        LI   R1, m_mont
        B    pt_e
pt_d:   LI   R1, m_desc
pt_e:   CALL ps
        LI   R1, m_rdx
        CALL ps
        POP  R1
        LLI  R3, 3
        AND  R1, R1, R3
        LLI  R3, 0x30
        ADD  R1, R1, R3
        CALL pc
        POP  R7
        RET

; ---- scan : les 8 reglages ; V_MASK = ceux qui passent ----
scan:   PUSH R7
        LI   R1, m_scan
        CALL ps
        LI   R2, vars
        SW   R0, V_MASK(R2)
        SW   R0, V_K(R2)
sc_lp:  LI   R1, m_sp
        CALL ps
        LI   R2, vars
        LW   R1, V_K(R2)
        CALL pset
        LI   R2, vars
        LW   R1, V_K(R2)
        CALL relance
        TST  R1
        BNE  sc_f
        LI   R1, m_nofin2
        CALL ps
        B    sc_n
sc_f:   CALL pverd
        TST  R1
        BEQ  sc_d
        LI   R2, vars
        LW   R3, V_K(R2)
        LLI  R4, 1
        SLL  R4, R4, R3
        LW   R3, V_MASK(R2)
        OR   R3, R3, R4
        SW   R3, V_MASK(R2)
sc_d:   LI   R1, m_dur1
        CALL ps
        LI   R2, vars
        LW   R1, V_DUREE(R2)
        CALL pd
        LI   R1, m_dur2
        CALL ps
sc_n:   LI   R2, vars
        LW   R1, V_K(R2)
        INC  R1
        SW   R1, V_K(R2)
        LLI  R3, 8
        CMP  R1, R3
        BNE  sc_lp
        LI   R1, m_pass
        CALL ps
        LI   R2, vars
        LW   R1, V_MASK(R2)
        TST  R1
        BNE  sc_l
        LI   R1, m_aucun0
        CALL ps
        B    sc_e
sc_l:   LLI  R4, 0
sl_lp:  LI   R2, vars
        LW   R1, V_MASK(R2)
        SRL  R1, R1, R4
        LLI  R3, 1
        AND  R1, R1, R3
        BEQ  sl_nx
        MOV  R1, R4
        LLI  R3, 0x30
        ADD  R1, R1, R3
        CALL pc
        LLI  R1, 0x20
        CALL pc
sl_nx:  INC  R4
        LLI  R3, 8
        CMP  R4, R3
        BNE  sl_lp
sc_e:   LI   R1, m_cr
        CALL ps
        POP  R7
        RET

; ---- mid : R1 = masque des reglages qui passent -> R1 = reglage du MILIEU de la plage, dans l'ordre des instants de
;      capture (montant/0, descendant/0, montant/1, descendant/1, ... = reglages 0, 4, 1, 5, 2, 6, 3, 7) ; 0xFFFF si aucun ----
mid:    LI   R4, vars
        SW   R0, V_FIRST(R4)
        SW   R0, V_LAST(R4)
        LLI  R2, 0                ; instant o
mi_lp:  LI   R5, tab_oreg
        ADD  R5, R5, R2
        LW   R5, 0(R5)            ; reglage de l'instant o
        SRL  R5, R1, R5
        LLI  R4, 1
        AND  R5, R5, R4
        BEQ  mi_nx
        LI   R4, vars
        LW   R3, V_FIRST(R4)
        TST  R3
        BNE  mi_l
        ADDI R3, R2, 1
        SW   R3, V_FIRST(R4)
mi_l:   ADDI R3, R2, 1
        SW   R3, V_LAST(R4)
mi_nx:  INC  R2
        LLI  R3, 8
        CMP  R2, R3
        BNE  mi_lp
        LI   R4, vars
        LW   R2, V_FIRST(R4)
        TST  R2
        BNE  mi_go
        LI   R1, 0xFFFF
        RET
mi_go:  LW   R3, V_LAST(R4)
        ADD  R2, R2, R3           ; (premier + 1) + (dernier + 1)
        LLI  R3, 1
        SRL  R2, R2, R3           ; = (premier + dernier) / 2 + 1
        ADDI R2, R2, -1
        LI   R5, tab_oreg
        ADD  R5, R5, R2
        LW   R1, 0(R5)
        RET

; ---- winscan : cherche le reglage par la fenetre (quand l'auto-test echoue avec les 8 reglages) : 256 mots ecrits en banque
;      0x155, relus avec chaque reglage ; les reglages dont le nombre de mots faux est a 16 pres le plus petit sont "bons".
;      Rend R1 = milieu de leur plage (0xFFFF si aucun) ----
winscan: PUSH R7
        LI   R5, BANK
        LI   R1, 0x0155
        SW   R1, 0(R5)
        LI   R2, WIN
        LLI  R3, 1
        LI   R4, 0x9E37
ws_w:   MUL  R1, R3, R4
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        INC  R3
        LI   R5, WIN+256
        CMP  R2, R5
        BNE  ws_w
        LI   R2, vars
        LI   R1, 0xFFFF
        SW   R1, V_MIN(R2)
        SW   R0, V_K(R2)
ws_r:   LI   R2, vars
        LW   R1, V_K(R2)
        LI   R3, GFX
        SW   R1, 14(R3)           ; GFX_SDCAL = reglage essaye, sans relance
        SW   R0, V_NBAD(R2)
        LI   R2, WIN
        LLI  R3, 1
        LI   R4, 0x9E37
ws_c:   LW   R1, 0(R2)
        MUL  R5, R3, R4
        CMP  R1, R5
        BEQ  ws_n
        LI   R5, vars
        LW   R1, V_NBAD(R5)
        INC  R1
        SW   R1, V_NBAD(R5)
ws_n:   ADDI R2, R2, 1
        INC  R3
        LI   R5, WIN+256
        CMP  R2, R5
        BNE  ws_c
        LI   R2, vars
        LW   R1, V_NBAD(R2)
        LW   R3, V_K(R2)
        LI   R4, wcnt
        ADD  R4, R4, R3
        SW   R1, 0(R4)
        LW   R4, V_MIN(R2)
        CMP  R1, R4
        BGEU ws_nm
        SW   R1, V_MIN(R2)
ws_nm:  INC  R3
        SW   R3, V_K(R2)
        LLI  R4, 8
        CMP  R3, R4
        BNE  ws_r
        LLI  R4, 0                ; masque des bons reglages -> V_MASK
        SW   R0, V_MASK(R2)
ws_m:   LI   R2, vars
        LI   R3, wcnt
        ADD  R3, R3, R4
        LW   R1, 0(R3)
        LW   R3, V_MIN(R2)
        ADDI R3, R3, 16
        CMP  R1, R3
        BGEU ws_x
        LLI  R3, 1
        SLL  R3, R3, R4
        LW   R1, V_MASK(R2)
        OR   R1, R1, R3
        SW   R1, V_MASK(R2)
ws_x:   INC  R4
        LLI  R3, 8
        CMP  R4, R3
        BNE  ws_m
        LW   R1, V_MASK(R2)
        CALL mid
        POP  R7
        RET

; =============================================================================
;  2. la fenetre 0xE000
; =============================================================================
ph_fen: PUSH R7
        LI   R1, m_t2
        CALL ps
        LI   R2, vars
        SW   R0, V_PID(R2)
pf_lp:  CALL pat
        LI   R2, vars
        LW   R1, V_PID(R2)
        INC  R1
        SW   R1, V_PID(R2)
        LLI  R3, 8
        CMP  R1, R3
        BNE  pf_lp
        CALL dqrep
        CALL errrep
        CALL adtest
        LI   R2, BANK
        SW   R0, 0(R2)            ; GWIN_BANK remis a 0
        POP  R7
        RET

; ---- pat : le motif V_PID : ecrit les NBK banques, puis les relit ; affiche une ligne ----
pat:    PUSH R7
        LI   R2, vars
        LW   R1, V_PID(R2)
        LI   R3, names
        ADD  R3, R3, R1
        LW   R1, 0(R3)
        CALL ps
        LI   R2, vars
        LW   R1, V_NERR(R2)
        SW   R1, V_N0(R2)
        SW   R0, V_BI(R2)
pt_w:   CALL getpb                ; R1 = motif, R2 = banque
        CALL gen
        LI   R4, vars
        LW   R2, V_CURBANK(R4)
        CALL wfill
        LI   R4, vars
        LW   R1, V_BI(R4)
        INC  R1
        SW   R1, V_BI(R4)
        LLI  R3, NBK
        CMP  R1, R3
        BNE  pt_w
        LI   R4, vars
        SW   R0, V_BI(R4)
pt_r:   CALL getpb
        CALL gen
        LI   R4, vars
        LW   R2, V_CURBANK(R4)
        CALL wchk
        LI   R4, vars
        LW   R1, V_BI(R4)
        INC  R1
        SW   R1, V_BI(R4)
        LLI  R3, NBK
        CMP  R1, R3
        BNE  pt_r
        LI   R4, vars
        LW   R1, V_NERR(R4)
        LW   R3, V_N0(R4)
        SUB  R1, R1, R3
        BEQ  pt_ok
        PUSH R1
        LI   R1, m_err1
        CALL ps
        POP  R1
        CALL pd
        LI   R1, m_err2
        CALL ps
        LI   R4, vars
        LW   R1, V_FAIL(R4)
        LLI  R3, 2
        OR   R1, R1, R3
        SW   R1, V_FAIL(R4)
        POP  R7
        RET
pt_ok:  LI   R1, m_okv
        CALL ps
        LI   R1, m_cr
        CALL ps
        POP  R7
        RET

; ---- getpb : R1 = motif en cours, R2 = banque numero V_BI (aussi dans V_CURBANK) ----
getpb:  LI   R4, vars
        LW   R1, V_PID(R4)
        LW   R2, V_BI(R4)
        LI   R3, banks
        ADD  R2, R2, R3
        LW   R2, 0(R2)
        SW   R2, V_CURBANK(R4)
        RET

; ---- gen : R1 = motif, R2 = banque -> remplit BUF (4 096 mots) avec les mots attendus ----
;      0 : mot = decalage XOR H(banque), H = banque x 0x9E37 (la banque se lit dans les valeurs) ; 1 : le contraire
;      2 : 5555 (pair) AAAA (impair) ; 3 : AAAA 5555 ; 4 : 0000 ; 5 : FFFF ; 6 : un 1 qui se promene (change tous les 2 mots,
;      chaque bit est vu par les mots pairs ET impairs) ; 7 : un 0 qui se promene
gen:    LLI  R3, 2
        CMP  R1, R3
        BGEU gn_c
        LI   R3, 0x9E37
        MUL  R3, R2, R3           ; H(banque)
        TST  R1
        BEQ  gn_k
        LI   R4, 0xFFFF
        XOR  R3, R3, R4
gn_k:   LI   R4, BUF              ; mot = adresse du tampon XOR K, K = H XOR BUF (BUF n'a qu'un bit : 14)
        XOR  R3, R3, R4
        LI   R2, BUF
        LI   R5, BUF+4096
gn_a:   XOR  R4, R2, R3
        SW   R4, 0(R2)
        ADDI R2, R2, 1
        CMP  R2, R5
        BNE  gn_a
        RET
gn_c:   LLI  R3, 6
        CMP  R1, R3
        BGEU gn_w
        ADD  R3, R1, R1
        LI   R4, tab_pair-4
        ADD  R3, R3, R4
        LW   R4, 0(R3)            ; mot pair
        LW   R3, 1(R3)            ; mot impair
        LI   R2, BUF
        LI   R5, BUF+4096
gn_p:   SW   R4, 0(R2)
        SW   R3, 1(R2)
        ADDI R2, R2, 2
        CMP  R2, R5
        BNE  gn_p
        RET
gn_w:   LLI  R3, 6
        SUB  R3, R1, R3           ; 0 (un 1) ou 1 (un 0)
        NEG  R3, R3               ; masque : 0000 ou FFFF
        LLI  R4, 1
        LI   R2, BUF
        LI   R5, BUF+4096
gn_ww:  XOR  R1, R4, R3
        SW   R1, 0(R2)
        SW   R1, 1(R2)
        ADDI R2, R2, 2
        ADD  R4, R4, R4
        BNE  gn_wk
        LLI  R4, 1
gn_wk:  CMP  R2, R5
        BNE  gn_ww
        RET

; ---- wfill : GWIN_BANK = R2, puis BUF -> fenetre (4 096 ecritures) ----
wfill:  LI   R3, BANK
        SW   R2, 0(R3)
        LI   R2, BUF
        LI   R3, WIN
        LI   R5, BUF+4096
wf_c:   LW   R1, 0(R2)
        SW   R1, 0(R3)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        CMP  R2, R5
        BNE  wf_c
        RET

; ---- wchk : GWIN_BANK = R2, puis compare la fenetre a BUF (4 096 lectures) ; les ecarts vont a werr ----
wchk:   PUSH R7
        LI   R3, BANK
        SW   R2, 0(R3)
        LI   R2, BUF
        LI   R3, WIN
        LI   R5, BUF+4096
wk_c:   LW   R1, 0(R3)            ; lu
        LW   R4, 0(R2)            ; attendu
        CMP  R1, R4
        BNE  wk_e
wk_n:   ADDI R2, R2, 1
        ADDI R3, R3, 1
        CMP  R2, R5
        BNE  wk_c
        POP  R7
        RET
wk_e:   CALL werr
        B    wk_n

; ---- werr : R1 = lu, R4 = attendu, R3 = adresse dans la fenetre. Garde R2, R3, R5. Compte, retient les bits colles
;      (par parite de l'adresse) et les 3 premieres erreurs ----
werr:   PUSH R2
        PUSH R3
        PUSH R5
        LI   R2, vars
        LW   R5, V_PID(R2)
        LLI  R2, 2
        CMP  R5, R2
        BLTU we_cnt               ; motifs 0 et 1 (adresse) : pas de bits colles (une ligne d'adresse les fausserait)
        LLI  R5, 1
        AND  R5, R3, R5
        ADD  R5, R5, R5           ; 2 x parite
        LI   R2, vars+V_S0E
        ADD  R2, R2, R5
        LI   R5, 0xFFFF
        XOR  R3, R1, R5           ; ~lu
        AND  R3, R3, R4           ; attendu 1, lu 0
        LW   R5, 0(R2)
        OR   R5, R5, R3
        SW   R5, 0(R2)
        LI   R5, 0xFFFF
        XOR  R3, R4, R5           ; ~attendu
        AND  R3, R3, R1           ; attendu 0, lu 1
        LW   R5, 1(R2)
        OR   R5, R5, R3
        SW   R5, 1(R2)
we_cnt: LI   R2, vars
        LW   R5, V_NERR(R2)
        INC  R5
        BEQ  we_sat               ; deja 0xFFFF : on ne compte plus
        SW   R5, V_NERR(R2)
we_sat: LW   R5, V_NFIRST(R2)
        LLI  R3, 3
        CMP  R5, R3
        BGEU we_end
        ADD  R3, R5, R5
        ADD  R3, R3, R3           ; 4 x n
        LI   R2, ferr
        ADD  R2, R2, R3
        SW   R1, 3(R2)            ; lu
        SW   R4, 2(R2)            ; attendu
        LW   R3, 1(R6)            ; adresse (R3 de l'appelant)
        LI   R1, 0x0FFF
        AND  R3, R3, R1
        SW   R3, 1(R2)            ; numero du mot dans la banque
        LI   R1, vars
        LW   R3, V_CURBANK(R1)
        SW   R3, 0(R2)            ; banque
        LW   R3, V_NFIRST(R1)
        INC  R3
        SW   R3, V_NFIRST(R1)
we_end: POP  R5
        POP  R3
        POP  R2
        RET

; ---- dqrep : les fils DQ colles (bit b des mots pairs = DQb, des mots impairs = DQ(16 + b)) ----
dqrep:  PUSH R7
        LLI  R4, 0                ; k = 16 x (2 x parite + sorte) + bit, 0 a 63
dq_lp:  LLI  R3, 4
        SRL  R2, R4, R3
        LI   R1, vars+V_S0E
        ADD  R2, R2, R1
        LW   R1, 0(R2)            ; masque
        LLI  R3, 15
        AND  R3, R4, R3
        SRL  R1, R1, R3
        LLI  R3, 1
        AND  R1, R1, R3
        BEQ  dq_nx
        CALL dqline
dq_nx:  INC  R4
        LLI  R3, 64
        CMP  R4, R3
        BNE  dq_lp
        LI   R2, vars
        LW   R1, V_NDQ(R2)
        TST  R1
        BNE  dq_bad
        LI   R1, m_dq0
        CALL ps
        POP  R7
        RET
dq_bad: LLI  R3, 4
        CMP  R1, R3
        BLTU dq_few
        LI   R1, m_dqmany
        CALL ps
dq_few: LI   R2, vars
        LW   R1, V_FAIL(R2)
        LLI  R3, 16
        OR   R1, R1, R3
        SW   R1, V_FAIL(R2)
        POP  R7
        RET

; dqline : R4 = k ; « fil DQn colle a 0|1 »
dqline: PUSH R7
        PUSH R4
        LI   R2, vars
        LW   R1, V_NDQ(R2)
        INC  R1
        SW   R1, V_NDQ(R2)
        LI   R1, m_dq1
        CALL ps
        LW   R4, 0(R6)
        LLI  R3, 5
        SRL  R1, R4, R3           ; parite
        LLI  R3, 4
        SLL  R1, R1, R3
        LLI  R3, 15
        AND  R3, R4, R3
        OR   R1, R1, R3           ; n = 16 x parite + bit
        CALL pd
        LW   R4, 0(R6)
        LLI  R3, 4
        SRL  R1, R4, R3
        LLI  R3, 1
        AND  R1, R1, R3
        BNE  dl_1
        LI   R1, m_a0
        B    dl_e
dl_1:   LI   R1, m_a1
dl_e:   CALL ps
        POP  R4
        POP  R7
        RET

; ---- errrep : les 3 premieres erreurs de mot, si il y en a ----
errrep: PUSH R7
        LLI  R4, 0
er_lp:  LI   R2, vars
        LW   R1, V_NFIRST(R2)
        CMP  R4, R1
        BGEU er_end
        LI   R1, m_e1
        CALL ps
        ADD  R3, R4, R4
        ADD  R3, R3, R3
        LI   R2, ferr
        ADD  R2, R2, R3
        PUSH R2
        LW   R1, 0(R2)
        CALL ph
        LI   R1, m_e2
        CALL ps
        LW   R2, 0(R6)
        LW   R1, 1(R2)
        CALL ph
        LI   R1, m_e3
        CALL ps
        LW   R2, 0(R6)
        LW   R1, 2(R2)
        CALL ph
        LI   R1, m_e4
        CALL ps
        POP  R2
        LW   R1, 3(R2)
        CALL ph
        LI   R1, m_cr
        CALL ps
        INC  R4
        B    er_lp
er_end: POP  R7
        RET

; ---- adtest : les 22 lignes d'adresse A16[0..21] ----
adtest: PUSH R7
        LI   R2, vars
        LW   R1, V_S0E(R2)        ; bits sains = ni colles a 0 ni a 1 (par parite)
        LW   R3, V_S1E(R2)
        OR   R1, R1, R3
        LI   R3, 0xFFFF
        XOR  R1, R1, R3
        SW   R1, V_GM0(R2)
        LW   R1, V_S0O(R2)
        LW   R3, V_S1O(R2)
        OR   R1, R1, R3
        LI   R3, 0xFFFF
        XOR  R1, R1, R3
        SW   R1, V_GM1(R2)
        LW   R1, V_NDQ(R2)
        LLI  R3, 4
        CMP  R1, R3
        BLTU ad_gm                ; 4 fils DQ ou plus : ce n'est pas un fil collé, les masques ne valent rien :
        LI   R1, 0xFFFF           ; on compare tous les bits
        SW   R1, V_GM0(R2)
        SW   R1, V_GM1(R2)
ad_gm:  SW   R0, V_K(R2)
ad_lp:  LI   R2, vars
        LW   R4, V_K(R2)
        LLI  R3, 12
        CMP  R4, R3
        BGEU ad_hi
        LLI  R3, 1
        SLL  R3, R3, R4           ; A[k] : mot 2^k de la banque 0
        LI   R1, WIN
        ADD  R3, R3, R1
        SW   R3, V_AOF(R2)
        SW   R0, V_ABK(R2)
        B    ad_go
ad_hi:  LLI  R3, 12
        SUB  R3, R4, R3
        LLI  R1, 1
        SLL  R1, R1, R3           ; GWIN_BANK = 2^(k - 12), mot 0
        SW   R1, V_ABK(R2)
        LI   R3, WIN
        SW   R3, V_AOF(R2)
ad_go:  CALL adchk                ; R1 = 1 si la ligne est suspecte
        TST  R1
        BEQ  ad_nx
        LI   R2, vars
        LW   R4, V_K(R2)
        LLI  R3, 16
        CMP  R4, R3
        BGEU ad_h
        LLI  R1, 1
        SLL  R1, R1, R4
        LW   R3, V_ABL(R2)
        OR   R3, R3, R1
        SW   R3, V_ABL(R2)
        B    ad_nx
ad_h:   LLI  R3, 16
        SUB  R4, R4, R3
        LLI  R1, 1
        SLL  R1, R1, R4
        LW   R3, V_ABH(R2)
        OR   R3, R3, R1
        SW   R3, V_ABH(R2)
ad_nx:  LI   R2, vars
        LW   R1, V_K(R2)
        INC  R1
        SW   R1, V_K(R2)
        LLI  R3, 22
        CMP  R1, R3
        BNE  ad_lp
        LI   R2, vars             ; rapport
        LW   R1, V_ABL(R2)
        LW   R3, V_ABH(R2)
        OR   R1, R1, R3
        BNE  ar_go
        LI   R1, m_al0
        CALL ps
        POP  R7
        RET
ar_go:  LW   R1, V_FAIL(R2)
        LLI  R3, 4
        OR   R1, R1, R3
        SW   R1, V_FAIL(R2)
        LLI  R4, 0
ar_lp:  LI   R2, vars
        LLI  R3, 16
        CMP  R4, R3
        BGEU ar_h
        LW   R1, V_ABL(R2)
        SRL  R1, R1, R4
        B    ar_t
ar_h:   LW   R1, V_ABH(R2)
        LLI  R3, 16
        SUB  R3, R4, R3
        SRL  R1, R1, R3
ar_t:   LLI  R3, 1
        AND  R1, R1, R3
        BEQ  ar_nx
        CALL adline
ar_nx:  INC  R4
        LLI  R3, 22
        CMP  R4, R3
        BNE  ar_lp
        POP  R7
        RET

; ---- adchk : ecrit A en (banque 0, mot 0), B en (V_ABK, V_AOF), relit ; R1 = 1 si le mot 0 a change ou si B est faux ----
adchk:  LI   R5, BANK
        LI   R4, WIN
        LI   R1, vars
        LW   R3, V_ABK(R1)
        LW   R2, V_AOF(R1)
        SW   R0, 0(R5)
        LI   R1, 0xA5C3
        SW   R1, 0(R4)            ; A
        SW   R3, 0(R5)
        LI   R1, 0x5A3C
        SW   R1, 0(R2)            ; B (le complement de A : tous les bits different)
        SW   R0, 0(R5)
        LW   R1, 0(R4)            ; doit rendre A
        LI   R4, 0xA5C3
        XOR  R1, R1, R4
        LI   R4, vars
        LW   R4, V_GM0(R4)
        AND  R1, R1, R4
        BNE  ac_bad
        SW   R3, 0(R5)
        LW   R1, 0(R2)            ; doit rendre B
        LI   R4, 0x5A3C
        XOR  R1, R1, R4
        LLI  R4, 1
        AND  R4, R2, R4           ; parite de l'adresse
        LI   R3, vars+V_GM0
        ADD  R3, R3, R4
        LW   R3, 0(R3)
        AND  R1, R1, R3
        BNE  ac_bad
        LLI  R1, 0
        RET
ac_bad: LLI  R1, 1
        RET

; ---- adline : R4 = k ; « ligne d'adresse A16[k] suspecte : adresse A[k] du CPU (ou GWIN_BANK bit k - 12) ; puce : ... » ----
adline: PUSH R7
        PUSH R4
        LI   R1, m_al1
        CALL ps
        LW   R1, 0(R6)
        CALL pd
        LI   R1, m_al2
        CALL ps
        LW   R4, 0(R6)
        LLI  R3, 12
        CMP  R4, R3
        BGEU al_b
        LI   R1, m_alA
        CALL ps
        LW   R1, 0(R6)
        CALL pd
        LI   R1, m_alA2
        CALL ps
        B    al_p
al_b:   LI   R1, m_alB
        CALL ps
        LW   R1, 0(R6)
        ADDI R1, R1, -12
        CALL pd
al_p:   LI   R1, m_al3
        CALL ps
        LW   R4, 0(R6)
        TST  R4
        BNE  al_c1
        LI   R1, m_p0
        CALL ps
        B    al_e
al_c1:  LLI  R3, 9
        CMP  R4, R3
        BGEU al_bk
        LI   R1, m_pc
        CALL ps
        LW   R1, 0(R6)
        ADDI R1, R1, -1
        CALL pd
        B    al_e
al_bk:  LLI  R3, 11
        CMP  R4, R3
        BGEU al_r
        LI   R1, m_pb
        CALL ps
        LW   R1, 0(R6)
        ADDI R1, R1, -9
        CALL pd
        B    al_e
al_r:   LI   R1, m_pr
        CALL ps
        LW   R1, 0(R6)
        ADDI R1, R1, -11
        CALL pd
al_e:   LI   R1, m_cr
        CALL ps
        POP  R4
        POP  R7
        RET

; =============================================================================
;  3. vitesse (mesure grossiere, TIMER_MS)
; =============================================================================
ph_vit: PUSH R7
        LI   R1, m_t3
        CALL ps
        LI   R5, BANK
        SW   R0, 0(R5)
        LI   R5, TIMER
        LW   R1, 0(R5)
        LI   R2, vars
        SW   R1, V_T0(R2)
        LLI  R4, NREPW
vw_o:   LI   R2, WIN
        LI   R3, 512
vw_i:   SW   R1, 0(R2)
        SW   R1, 1(R2)
        SW   R1, 2(R2)
        SW   R1, 3(R2)
        SW   R1, 4(R2)
        SW   R1, 5(R2)
        SW   R1, 6(R2)
        SW   R1, 7(R2)
        ADDI R2, R2, 8
        ADDI R3, R3, -1
        BNE  vw_i
        ADDI R4, R4, -1
        BNE  vw_o
        LW   R1, 0(R5)            ; heure de fin d'ecriture (la FIFO du pont finit de se vider : 8 x 12 cycles, negligeable)
        LI   R2, vars
        LW   R3, V_T0(R2)
        SUB  R3, R1, R3
        SW   R3, V_MSW(R2)
        SW   R1, V_T0(R2)
        LLI  R4, NREPR
vr_o:   LI   R2, WIN
        LI   R3, 512
vr_i:   LW   R1, 0(R2)
        LW   R1, 1(R2)
        LW   R1, 2(R2)
        LW   R1, 3(R2)
        LW   R1, 4(R2)
        LW   R1, 5(R2)
        LW   R1, 6(R2)
        LW   R1, 7(R2)
        ADDI R2, R2, 8
        ADDI R3, R3, -1
        BNE  vr_i
        ADDI R4, R4, -1
        BNE  vr_o
        LW   R1, 0(R5)
        LI   R2, vars
        LW   R3, V_T0(R2)
        SUB  R3, R1, R3
        SW   R3, V_MSR(R2)
        LI   R1, m_vw
        CALL ps
        LI   R1, 61440            ; NREPW x 4096
        LI   R2, vars
        LW   R2, V_MSW(R2)
        CALL prate
        LI   R1, m_vr
        CALL ps
        LI   R1, 32768            ; NREPR x 4096
        LI   R2, vars
        LW   R2, V_MSR(R2)
        CALL prate
        POP  R7
        RET

; ---- prate : R1 = mots, R2 = ms : « R1 mots en R2 ms = N k mots/s » ----
prate:  PUSH R7
        PUSH R1
        PUSH R2
        CALL pd
        LI   R1, m_mots
        CALL ps
        LW   R1, 0(R6)
        CALL pd
        LI   R1, m_ms
        CALL ps
        POP  R2
        POP  R1
        TST  R2
        BEQ  pr_0
        DIVU R1, R1, R2           ; mots par ms = milliers de mots par seconde
        CALL pd
        LI   R1, m_kmots
        CALL ps
        POP  R7
        RET
pr_0:   LI   R1, m_trop
        CALL ps
        POP  R7
        RET

; =============================================================================
;  4. resultat
; =============================================================================
ph_fin: PUSH R7
        LI   R2, vars
        LW   R1, V_FAIL(R2)
        TST  R1
        BNE  pf_ko
        LI   R1, m_ok
        CALL ps
        LI   R2, vars
        LW   R1, V_CHOIX(R2)
        CALL pset
        LI   R1, m_ok2
        CALL ps
        B    pf_end
pf_ko:  LI   R1, m_ko
        CALL ps
        LLI  R4, 0
pk_lp:  LI   R2, vars
        LW   R1, V_FAIL(R2)
        SRL  R1, R1, R4
        LLI  R3, 1
        AND  R1, R1, R3
        BEQ  pk_nx
        LI   R2, fnames
        ADD  R2, R2, R4
        LW   R1, 0(R2)
        CALL ps
pk_nx:  INC  R4
        LLI  R3, 5
        CMP  R4, R3
        BNE  pk_lp
        LI   R1, m_ko2
        CALL ps
pf_end: LI   R1, m_touche
        CALL ps
        POP  R7
        RET

; =============================================================================
;  Sous-programmes communs
; =============================================================================
; pd : R1 en decimal (non signe) sur l'ecran et l'UART ; detruit R1 a R3 ; garde R4
pd:     PUSH R7
        PUSH R4
        MOV  R2, R1
        LLI  R4, 0
pd_a:   LLI  R3, 10
        REMU R1, R2, R3
        DIVU R2, R2, R3
        PUSH R1
        INC  R4
        TST  R2
        BNE  pd_a
pd_b:   POP  R1
        LLI  R3, 0x30
        ADD  R1, R1, R3
        CALL pc
        ADDI R4, R4, -1
        BNE  pd_b
        POP  R4
        POP  R7
        RET

; ---- appels du moniteur (table de saut : putc 0x10, getc 0x11, puts 0x12, print_hex16 0x13 ; R1 a R3 detruits, R4 garde) ----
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
getc:   PUSH R7
        LLI  R5, 0x11
        JALR R7, R5, 0
        POP  R7
        RET

; drain : vide les touches en attente (clavier USB et UART)
drain:  LI   R2, KBD
        LLI  R3, 1
dr_k:   LW   R1, 0(R2)
        AND  R1, R1, R3
        BEQ  dr_u
        LW   R1, 1(R2)
        B    dr_k
dr_u:   LI   R2, UART
dr_u2:  LW   R1, 0(R2)
        AND  R1, R1, R3
        BEQ  dr_end
        LW   R1, 1(R2)
        B    dr_u2
dr_end: RET

; ---- donnees ----
banks:    .word 0x0000, 0x0001, 0x0155, 0x02AA, 0x03FF
tab_oreg: .word 0, 4, 1, 5, 2, 6, 3, 7          ; instant de capture (2 x rd_extra + front) -> valeur de GFX_SDCAL
tab_pair: .word 0x5555, 0xAAAA, 0xAAAA, 0x5555, 0x0000, 0x0000, 0xFFFF, 0xFFFF
names:    .word n0, n1, n2, n3, n4, n5, n6, n7
fnames:   .word f0, f1, f2, f3, f4

; ---- textes (ASCII : ils passent aussi par l'UART) ----
m_titre:  .string "gfx_sdram : la SDRAM de la carte graphique (rapport 16, etape 3)\r"
m_abs:    .string "Carte graphique ABSENTE (LINK_STAT[2] = 0) : rien a tester. Verifier : carte graphique programmee,\rmasse commune, CLK, RST_N, fil RDY_N. Sans carte graphique, le reste d'IM-1 marche comme avant.\rfin du test\r"
m_bad1:   .string "Carte graphique EN PANNE : GFX_ID = "
m_bad2:   .string " au lieu de 6F01 (lancer gfx_link_test)\rRESULTAT : ECHEC (liaison)\rfin du test\r"
m_id:     .string "carte graphique : GFX_ID = 6F01\r"
m_t1:     .string "1. auto-test de la SDRAM (GFX_STAT[8] = fini, [4] = prete, [9] = erreur)\r"
m_sd0:    .string "GFX_SDCAL au depart : "
m_nofin:  .string "L'auto-test ne finit pas (GFX_STAT[8] reste a 0 apres 300 ms) : SDRAM non initialisee ? horloge du coeur ?\rLa fenetre ne sera pas essayee.\r"
m_fini:   .string "auto-test fini : GFX_STAT = "
m_erreur: .string " : ERREUR"
m_okv:    .string " : OK"
m_scan:   .string "essai des 8 reglages de capture (chacun relance l'auto-test par GFX_SDCAL[15]) :\r"
m_sp:     .string "  "
m_nofin2: .string " : ne finit pas\r"
m_dur1:   .string " ("
m_dur2:   .string " ms)\r"
m_pass:   .string "reglages qui passent : "
m_aucun0: .string "aucun"
m_choix:  .string "reglage retenu : "
m_choixw: .string "reglage choisi par la fenetre : "
m_conf:   .string "auto-test avec ce reglage : GFX_STAT = "
m_garde:  .string "(GFX_SDCAL garde ce reglage tant que la carte est sous tension : le recopier dans SDCAL_INIT du bitstream)\r"
m_aucun:  .string "AUCUN des 8 reglages ne passe l'auto-test : la capture n'est pas seule en cause (fil DQ, ligne d'adresse, puce).\rRecherche du meilleur reglage par la fenetre, puis diagnostic :\r"
m_fr:     .string " : front "
m_mont:   .string "montant"
m_desc:   .string "descendant"
m_rdx:    .string ", rd_extra "
m_t2:     .string "2. fenetre 0xE000 : 8 motifs sur 5 banques de 4096 mots (GWIN_BANK = 0, 1, 155, 2AA, 3FF)\r"
n0:       .string "  adresse (mot = rang XOR H(banque))      "
n1:       .string "  adresse inversee                        "
n2:       .string "  damier 5555 / AAAA                      "
n3:       .string "  damier AAAA / 5555                      "
n4:       .string "  0000                                    "
n5:       .string "  FFFF                                    "
n6:       .string "  un 1 qui se promene                     "
n7:       .string "  un 0 qui se promene                     "
m_err1:   .string ": ERREUR ("
m_err2:   .string " mots faux)\r"
m_dq0:    .string "  fils DQ0-31 : aucun fil colle\r"
m_dq1:    .string "  fil DQ"
m_a0:     .string " colle a 0 (lu 0 ou le motif dit 1)\r"
m_a1:     .string " colle a 1 (lu 1 ou le motif dit 0)\r"
m_dqmany: .string "  beaucoup de bits faux : plutot la capture (GFX_SDCAL) ou une ligne d'adresse qu'un fil DQ\r"
m_e1:     .string "  erreur : GWIN_BANK = "
m_e2:     .string ", mot "
m_e3:     .string " : attendu "
m_e4:     .string ", lu "
m_al0:    .string "  lignes d'adresse A16[0..21] : aucune suspecte\r"
m_al1:    .string "  ligne d'adresse A16["
m_al2:    .string "] suspecte (coupee ou collee) : "
m_alA:    .string "adresse A["
m_alA2:   .string "] du CPU"
m_alB:    .string "GWIN_BANK bit "
m_al3:    .string " ; dans la puce : "
m_p0:     .string "choix de la moitie 16 bits du mot de 32 bits"
m_pc:     .string "colonne, bit "
m_pb:     .string "banque, bit "
m_pr:     .string "ligne, bit "
m_t3:     .string "3. vitesse de la fenetre (mesure grossiere avec TIMER_MS) :\r"
m_vw:     .string "  ecriture : "
m_vr:     .string "  lecture  : "
m_mots:   .string " mots en "
m_ms:     .string " ms = "
m_kmots:  .string " k mots/s\r"
m_trop:   .string "mesure trop courte\r"
m_cr:     .string "\r"
m_ok:     .string "RESULTAT : OK, SDRAM de la carte graphique juste, capture reglee a "
m_ok2:    .string "\r"
m_ko:     .string "RESULTAT : ECHEC : "
m_ko2:    .string "voir les lignes au-dessus\r"
f0:       .string "auto-test, "
f1:       .string "motifs de la fenetre, "
f2:       .string "lignes d'adresse, "
f3:       .string "auto-test sans fin, "
f4:       .string "fil DQ, "
m_touche: .string "une touche : retour au moniteur\r"

; ---- variables ----
vars:   .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
wcnt:   .word 0, 0, 0, 0, 0, 0, 0, 0                  ; mots faux par reglage (recherche par la fenetre)
ferr:   .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0      ; 3 erreurs : banque, mot, attendu, lu

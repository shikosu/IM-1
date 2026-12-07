; =============================================================================
;  copiesd.asm : COPIE D'UN FICHIER PAR LA SDRAM, avec l'API en flux (phase M6, rapport 08)
;
;  GROS.BIN (carte FAT32) --op 6/7--> RAM --fenetre 0 0xA000--> SDRAM --op 8/9/10--> COPIE.BIN
;  Puis le programme RELIT GROS.BIN et COPIE.BIN et compare chaque mot a la SDRAM : s'il affiche « RESULTAT : OK »,
;  la SDRAM, la lecture en flux et l'ecriture en flux sont justes. (Sur le Mac, `cmp` et `fsck.fat` font l'autre verification.)
;
;  Preparer : un fichier GROS.BIN de moins de 128 Ko a la racine de la carte, par exemple 100 Ko :
;       head -c 102400 /dev/urandom > GROS.BIN        (puis le copier sur la carte, qui doit etre en FAT32 monte par le moniteur)
;  Lancer :  run copiesd.imx     (ou python3 outils/im1send.py exemples/copiesd.asm)
;  Le fichier COPIE.BIN existant est remplace. Les noms sont les chaines n_src et n_dst plus bas.
;  Limite : moins de 128 Ko (la position dans la SDRAM tient sur 16 bits de mots : 65 536 mots).
;  Affiche aussi les durees en ms (hexa) : lecture + copie dans la SDRAM, ecriture, verification.
; =============================================================================
.org 0x1100
.equ BUF,    0x3000              ; tampon de 2048 mots (4096 octets) : 0x3000-0x37FF
.equ CHUNK,  2048
.equ CHUNKB, 4096
.equ BANK0R, 0xF060
.equ WIN0,   0xA000
.equ TIMER,  0xF020
.equ V_W,    0x2F00              ; position dans la SDRAM (mots) pendant la copie dans la SDRAM
.equ V_N,    0x2F01              ; mots du morceau en cours
.equ V_ERR,  0x2F02              ; premier code d'erreur de l'API (0 = aucun)
.equ V_P,    0x2F03              ; position dans la SDRAM (mots) pendant l'ecriture / la verification
.equ V_K,    0x2F04              ; morceaux entiers restant a ecrire
.equ V_TAIL, 0x2F05              ; octets du dernier morceau (taille mod 4096)
.equ V_T0,   0x2F06              ; heure de depart d'une phase (ms)
.equ V_CMP,  0x2F07              ; mots differents trouves a la verification
.equ V_SZL,  0x2F08              ; taille du fichier, poids faible
.equ V_SZH,  0x2F09              ; taille du fichier, poids fort
.equ V_EXP,  0x2F0A              ; nombre de mots attendu = (taille + 1) / 2
.equ V_NF,   0x2F0B              ; nombre de morceaux entiers

        PUSH R7
        LI   R1, m_titre
        CALL ps
        LLI  R1, 0
        STV  R1, V_ERR, R2
        STV  R1, V_CMP, R2
        STV  R1, V_W, R2

; ---- taille du fichier ----
        CALL t_start
        LI   R2, n_src
        LLI  R1, 1
        CALL api
        CALL chk
        LLI  R1, 6
        CALL api
        CALL chk
        LLI  R1, 2
        CALL api                    ; R2 = poids faible, R3 = poids fort
        LI   R4, V_SZL
        SW   R2, 0(R4)
        SW   R3, 1(R4)
        CALL chk
        LDV  R1, V_SZH
        LLI  R2, 2
        CMP  R1, R2
        BLTU sz_ok
        LI   R1, m_gros
        CALL ps
        J    fin
sz_ok:  LDV  R1, V_SZL              ; mots attendus = (SZH << 15) + (SZL >> 1) + (SZL & 1)
        LLI  R2, 1
        SRL  R3, R1, R2
        AND  R1, R1, R2
        ADD  R3, R3, R1
        LDV  R1, V_SZH
        LLI  R2, 15
        SLL  R1, R1, R2
        ADD  R3, R3, R1
        STV  R3, V_EXP, R2
        LDV  R1, V_SZL              ; octets du dernier morceau = SZL & 0x0FFF
        LI   R2, 0x0FFF
        AND  R1, R1, R2
        STV  R1, V_TAIL, R2
        LDV  R1, V_SZL              ; morceaux entiers = (SZH << 4) | (SZL >> 12)
        LLI  R2, 12
        SRL  R1, R1, R2
        LDV  R3, V_SZH
        LLI  R2, 4
        SLL  R3, R3, R2
        OR   R1, R1, R3
        STV  R1, V_NF, R2
        LI   R1, m_taille
        CALL ps
        LDV  R1, V_SZH
        CALL ph
        LDV  R1, V_SZL
        CALL ph
        LI   R1, m_octets
        CALL ps

; ---- 1. GROS.BIN -> RAM -> SDRAM (le flux de lecture est deja ouvert) ----
la:     LLI  R1, 7
        LI   R2, BUF
        LLI  R3, 0
        LI   R4, CHUNK
        CALL api
        TST  R1
        BNE  la_err
        TST  R2
        BEQ  la_done
        LI   R4, V_N
        SW   R2, 0(R4)
        LDV  R1, V_W                ; BANK0 = V_W >> 13 ; R4 = 0xA000 + (V_W & 0x1FFF)
        LLI  R2, 13
        SRL  R3, R1, R2
        LI   R2, BANK0R
        SW   R3, 0(R2)
        LI   R2, 0x1FFF
        AND  R1, R1, R2
        LI   R2, WIN0
        ADD  R4, R1, R2
        LI   R5, BUF
        LDV  R3, V_N
lc:     LW   R1, 0(R5)
        SW   R1, 0(R4)
        ADDI R5, R5, 1
        ADDI R4, R4, 1
        ADDI R3, R3, -1
        BNE  lc
        LDV  R1, V_W
        LDV  R2, V_N
        ADD  R1, R1, R2
        STV  R1, V_W, R2
        J    la
la_err: CALL chk
la_done:
        LI   R1, m_lu
        CALL ps
        CALL t_end
        LDV  R1, V_W
        LDV  R2, V_EXP
        CMP  R1, R2
        BEQ  mots_ok
        LI   R1, m_mots
        CALL ps
        LDV  R1, V_W
        CALL ph
        LI   R1, m_cr
        CALL ps
        LLI  R1, 0x77
        CALL chk
mots_ok:

; ---- 2. SDRAM -> RAM -> COPIE.BIN ----
        CALL t_start
        LI   R2, n_dst
        LLI  R1, 1
        CALL api
        CALL chk
        LLI  R1, 8
        CALL api
        CALL chk
        LLI  R1, 0
        STV  R1, V_P, R2
        LDV  R1, V_NF
        STV  R1, V_K, R2
lb:     LDV  R1, V_K
        TST  R1
        BEQ  lb_tail
        LI   R1, CHUNK
        CALL sdr2buf
        LLI  R1, 9
        LI   R2, BUF
        LLI  R3, 0
        LI   R4, CHUNKB
        CALL api
        CALL chk
        LDV  R1, V_K
        ADDI R1, R1, -1
        STV  R1, V_K, R2
        J    lb
lb_tail:
        LDV  R1, V_TAIL
        TST  R1
        BEQ  lb_close
        ADDI R1, R1, 1              ; mots = (octets + 1) / 2
        LLI  R2, 1
        SRL  R1, R1, R2
        CALL sdr2buf
        LLI  R1, 9
        LI   R2, BUF
        LLI  R3, 0
        LDV  R4, V_TAIL
        CALL api
        CALL chk
lb_close:
        LLI  R1, 10
        CALL api
        CALL chk
        LI   R1, m_ecrit
        CALL ps
        CALL t_end

; ---- 3. verification : on relit GROS.BIN puis COPIE.BIN et on compare a la SDRAM ----
        CALL t_start
        LI   R2, n_src
        CALL verif
        LI   R2, n_dst
        CALL verif
        LI   R1, m_verif
        CALL ps
        CALL t_end

fin:    LDV  R1, V_ERR
        TST  R1
        BNE  ko
        LDV  R1, V_CMP
        TST  R1
        BNE  ko
        LI   R1, m_ok
        CALL ps
        POP  R7
        RET
ko:     LI   R1, m_err
        CALL ps
        LDV  R1, V_ERR
        CALL ph
        LI   R1, m_diff
        CALL ps
        LDV  R1, V_CMP
        CALL ph
        LI   R1, m_ko
        CALL ps
        POP  R7
        RET

; ---- verif : R2 = nom ; ouvre en lecture, compare chaque mot a la SDRAM ----
verif:  PUSH R7
        LLI  R1, 1
        CALL api
        CALL chk
        LLI  R1, 6
        CALL api
        CALL chk
        LLI  R1, 0
        STV  R1, V_P, R2
vl:     LLI  R1, 7
        LI   R2, BUF
        LLI  R3, 0
        LI   R4, CHUNK
        CALL api
        TST  R1
        BNE  v_err
        TST  R2
        BEQ  v_end
        LI   R4, V_N
        SW   R2, 0(R4)
        CALL cmpbuf
        J    vl
v_err:  CALL chk
v_end:  LDV  R1, V_P
        LDV  R2, V_EXP
        CMP  R1, R2
        BEQ  v_ret
        LDV  R1, V_CMP              ; un fichier trop court ou trop long compte comme une difference
        ADDI R1, R1, 1
        STV  R1, V_CMP, R2
v_ret:  POP  R7
        RET

; ---- cmpbuf : compare V_N mots de BUF aux mots de la SDRAM a partir de V_P ; V_P += V_N ----
cmpbuf: PUSH R7
        LDV  R1, V_P
        LLI  R2, 13
        SRL  R3, R1, R2
        LI   R2, BANK0R
        SW   R3, 0(R2)
        LI   R2, 0x1FFF
        AND  R1, R1, R2
        LI   R2, WIN0
        ADD  R4, R1, R2
        LI   R5, BUF
        LDV  R3, V_N
cb_l:   LW   R1, 0(R4)
        LW   R2, 0(R5)
        CMP  R1, R2
        BEQ  cb_s
        LDV  R1, V_CMP
        ADDI R1, R1, 1
        STV  R1, V_CMP, R2
cb_s:   ADDI R4, R4, 1
        ADDI R5, R5, 1
        ADDI R3, R3, -1
        BNE  cb_l
        LDV  R1, V_P
        LDV  R2, V_N
        ADD  R1, R1, R2
        STV  R1, V_P, R2
        POP  R7
        RET

; ---- sdr2buf : R1 = nombre de mots ; SDRAM (a partir de V_P) -> BUF ; V_P += R1 ----
sdr2buf:
        PUSH R7
        STV  R1, V_N, R3
        LDV  R1, V_P
        LLI  R2, 13
        SRL  R3, R1, R2
        LI   R2, BANK0R
        SW   R3, 0(R2)
        LI   R2, 0x1FFF
        AND  R1, R1, R2
        LI   R2, WIN0
        ADD  R4, R1, R2
        LI   R5, BUF
        LDV  R3, V_N
sb_l:   LW   R1, 0(R4)
        SW   R1, 0(R5)
        ADDI R4, R4, 1
        ADDI R5, R5, 1
        ADDI R3, R3, -1
        BNE  sb_l
        LDV  R1, V_P
        LDV  R2, V_N
        ADD  R1, R1, R2
        STV  R1, V_P, R2
        POP  R7
        RET

; ---- api : API fichiers du moniteur (R5 est detruit) ----
api:    PUSH R7
        LLI  R5, 0x15
        JALR R7, R5, 0
        POP  R7
        RET
; ---- chk : garde le PREMIER code d'erreur non nul de R1 dans V_ERR ----
chk:    TST  R1
        BEQ  chk_r
        LDV  R2, V_ERR
        TST  R2
        BNE  chk_r
        STV  R1, V_ERR, R2
chk_r:  RET

; ---- chronometre ----
t_start: LI  R2, TIMER
        LW   R1, 0(R2)
        STV  R1, V_T0, R2
        RET
t_end:  PUSH R7
        LI   R2, TIMER
        LW   R1, 0(R2)
        LDV  R2, V_T0
        SUB  R1, R1, R2
        PUSH R1
        LI   R1, m_duree
        CALL ps
        POP  R1
        CALL ph
        LI   R1, m_ms
        CALL ps
        POP  R7
        RET

; ---- appels du moniteur (table de saut : putc 0x10, puts 0x12, print_hex16 0x13) ----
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

; ---- textes ----
n_src:   .string "GROS.BIN"
n_dst:   .string "COPIE.BIN"
m_titre: .string "Copie GROS.BIN par la SDRAM vers COPIE.BIN (API en flux, ops 6 a 10)\r"
m_gros:  .string "ERREUR : GROS.BIN doit faire moins de 128 Ko\r"
m_taille: .string "taille : 0x"
m_octets: .string " octets (poids fort, poids faible)\r"
m_lu:    .string "GROS.BIN lu et copie dans la SDRAM\r"
m_ecrit: .string "COPIE.BIN ecrit\r"
m_verif: .string "verification terminee\r"
m_mots:  .string "ERREUR nombre de mots lus : 0x"
m_cr:    .string "\r"
m_duree: .string "  duree : "
m_ms:    .string " ms (hexa)\r"
m_err:   .string "ERREUR code API : 0x"
m_diff:  .string "  mots differents : 0x"
m_ok:    .string "RESULTAT : OK, COPIE.BIN = GROS.BIN = SDRAM\r"
m_ko:    .string "\rRESULTAT : ECHEC\r"

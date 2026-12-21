; =============================================================================
;  Pilote de la cle : lecture d'un secteur par les registres DSK_* de la carte E/S (etape 6) et lecture d'un fichier de la cle
;  (partage par exemples/usb.asm et par le programme du banc tb_usb7). Fichier utilise par outils/mk_usb.py.
; =============================================================================
.equ TIMER,   0xF020
.equ DSK_STAT, 0xF081             ; [0] prete et libre, [1] occupe, [2] erreur, [3] cle presente
.equ DSK_CMD,  0xF082
.equ DSK_LBA,  0xF083             ; +1 = poids fort
.equ DSK_DATA, 0xF085
.equ DSK_PTR,  0xF086
.equ DSK_ERR,  0xF089

.equ CHB,     0x3000              ; 8 secteurs de la cle = 2048 mots
.equ CHB2,    0x4000              ; relecture de la SD pour la verification

; variables du programme (les variables FAT, relogees, sont a 0x2E00-0x2E5B)
.equ U_CL,    0x2E80              ; (2) cluster courant du fichier de la cle
.equ U_SEC,   0x2E82              ; secteur courant dans ce cluster
.equ U_REM,   0x2E83              ; (2) octets restant a lire
.equ U_N,     0x2E85              ; octets utiles du dernier secteur lu (0 = fin du fichier)
.equ U_TOT,   0x2E86              ; (2) octets copies
.equ U_CH,    0x2E88              ; octets du morceau en cours (<= 4096)
.equ U_ARG,   0x2E89              ; adresse du nom de destination (dans la ligne saisie)
.equ U_GOT,   0x2E8A              ; mots deja relus de la SD dans ce morceau
.equ U_CMP,   0x2E8B              ; mots differents a la verification
.equ U_NEED,  0x2E8C              ; mots attendus dans ce morceau
.equ U_E,     0x2E8D              ; 1er code d'erreur d'une copie
.equ U_SZ,    0x2E8E              ; (2) taille du fichier SD a copier sur la cle (etape 8)
; variables du flux d'ecriture sur la cle (outils/usb_wr.asm) : 0x2E90-0x2EA0
.equ U_LW,    0x2E9E              ; 1 = le dernier secteur demande a la cle (lba_rd / lba_wr) etait une ECRITURE, 0 = une lecture (kw_wnew : qui a echoue ?)

; ---- sd_ens : la cle est-elle prete ? (appelee par fs_mount a la place de la carte SD) -> R1 = 0 / 0x4001 pas de cle / 0x4008 pas prete
sd_ens: PUSH R7
        PUSH R4
        LI   R2, TIMER
        LW   R4, 0(R2)
se_lp:  LI   R2, DSK_STAT
        LW   R1, 0(R2)
        LLI  R3, 1
        AND  R3, R1, R3
        BNE  se_ok
        LI   R2, TIMER
        LW   R2, 0(R2)
        SUB  R2, R2, R4
        LI   R3, 3000
        CMP  R2, R3
        BLTU se_lp
        LLI  R3, 8
        AND  R3, R1, R3
        BNE  se_np
        LI   R1, 0x4001
        J    se_r
se_np:  LI   R1, 0x4008
        J    se_r
se_ok:  MOV  R1, R0
se_r:   POP  R4
        POP  R7
        RET

; ---- dsk_cmd : lance la commande R2 (1 = lire, 2 = ecrire) sur le secteur LBA de la cle, attend la fin -> R1 = 0 / 0x4000 | DSK_ERR
;      (R4, R5 preserves ; R2, R3 detruits) ----
dsk_cmd: PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R2
        LI   R1, LBA
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        LI   R1, DSK_LBA
        SW   R2, 0(R1)
        SW   R3, 1(R1)
        LI   R1, DSK_CMD
        SW   R4, 0(R1)            ; la commande met « occupe » tout de suite : on peut sonder
        LI   R2, TIMER
        LW   R5, 0(R2)
lr_w:   LI   R1, DSK_STAT
        LW   R2, 0(R1)
        LLI  R3, 2
        AND  R3, R2, R3
        BEQ  lr_d
        LI   R2, TIMER
        LW   R2, 0(R2)
        SUB  R2, R2, R5
        LI   R3, 9000             ; la carte E/S abandonne apres 5 s : au-dela, elle est bloquee
        CMP  R2, R3
        BLTU lr_w
        LI   R1, 0x4009
        J    lr_r
lr_d:   LLI  R3, 4
        AND  R3, R2, R3
        BNE  lr_e
        MOV  R1, R0
        J    lr_r
lr_e:   LI   R1, DSK_ERR
        LW   R1, 0(R1)
        LI   R2, 0x4000
        OR   R1, R1, R2
        LLI  R2, 0xFF
        AND  R3, R1, R2
        BNE  lr_r                 ; code connu
        LLI  R2, 0x3F             ; erreur sans code : 0x403F
        OR   R1, R1, R2
lr_r:   POP  R5
        POP  R4
        POP  R7
        RET

; ---- lba_rd : lit le secteur LBA de la cle dans le tampon R2 (256 mots) -> R1 = 0 / 0x4000 | DSK_ERR
lba_rd: PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R2
        STV  R0, U_LW, R2         ; derniere operation : une lecture
        LLI  R2, 1
        CALL dsk_cmd
        TST  R1
        BNE  lrd_r
        LI   R1, DSK_PTR
        SW   R0, 0(R1)
        LI   R5, DSK_DATA
        LI   R1, 256
lr_c:   LW   R2, 0(R5)
        SW   R2, 0(R4)
        ADDI R4, R4, 1
        ADDI R1, R1, -1
        BNE  lr_c
        MOV  R1, R0
lrd_r:  POP  R5
        POP  R4
        POP  R7
        RET

; ---- lba_wr : ecrit le tampon R2 (256 mots) dans le secteur LBA de la cle (etape 8) -> R1 = 0 / 0x4000 | DSK_ERR
;      (les 256 mots vont dans le tampon d'emission de la carte E/S par DSK_DATA en ecriture, puis DSK_CMD = 2) ----
lba_wr: PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R2
        LLI  R1, 1
        STV  R1, U_LW, R2         ; derniere operation : une ecriture
        LI   R1, DSK_PTR
        SW   R0, 0(R1)
        LI   R5, DSK_DATA
        LI   R1, 256
lw_c:   LW   R2, 0(R4)
        SW   R2, 0(R5)
        ADDI R4, R4, 1
        ADDI R1, R1, -1
        BNE  lw_c
        LLI  R2, 2
        CALL dsk_cmd
        POP  R5
        POP  R4
        POP  R7
        RET

; ---- ur_open : prepare la lecture du fichier trouve par fs_find (FS_CL, FS_SIZE) ----
ur_open:
        PUSH R7
        CP32 U_CL, FS_CL
        STV  R0, U_SEC, R2
        CP32 U_REM, FS_SIZE
        POP  R7
        RET

; ---- ur_sec : lit le secteur suivant du fichier dans le tampon R2 -> R1 = 0 / code ; U_N = octets utiles (0 = fin) ----
ur_sec: PUSH R7
        PUSH R4
        MOV  R4, R2
        LI   R1, U_REM
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BNE  us_go
        STV  R0, U_N, R2
        MOV  R1, R0
        J    us_r
us_go:  CP32 CLU, U_CL
        CALL clu2lba
        LDV  R2, U_SEC
        LI   R1, LBA
        CALL m32addk              ; LBA += secteur dans le cluster
        MOV  R2, R4
        CALL lba_rd
        TST  R1
        BNE  us_r
        LI   R1, U_REM
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        TST  R3
        BNE  us_fu
        LI   R3, 512
        CMP  R2, R3
        BGEU us_fu
        MOV  R1, R2               ; moins de 512 octets restent
        J    us_n
us_fu:  LI   R1, 512
us_n:   STV  R1, U_N, R2
        MOV  R2, R1
        LI   R1, U_REM
        CALL m32subk              ; restant -= octets utiles
        LDV  R1, U_SEC
        ADDI R1, R1, 1
        LDV  R2, FS_SPC
        CMP  R1, R2
        BLTU us_nc
        LI   R1, U_REM            ; fin du cluster : on suit la chaine seulement s'il reste des octets
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  us_z
        CP32 CLU, U_CL
        CALL fat_get
        TST  R1
        BNE  us_r
        CALL nxt_end
        TST  R1
        BEQ  us_nx
        LI   R1, E_CORR           ; la chaine s'arrete alors qu'il manque des octets
        J    us_r
us_nx:  CP32 U_CL, NXT
us_z:   STV  R0, U_SEC, R2
        J    us_ok
us_nc:  STV  R1, U_SEC, R2
us_ok:  MOV  R1, R0
us_r:   POP  R4
        POP  R7
        RET

; ---- ur_chunk : R2 = tampon (2048 mots) : jusqu'a 8 secteurs du fichier ; U_CH = octets obtenus (0 = fin) -> R1 = 0 / code ----
ur_chunk:
        PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R2
        STV  R0, U_CH, R2
        LLI  R5, 8
uc_l:   MOV  R2, R4
        CALL ur_sec
        TST  R1
        BNE  uc_r
        LDV  R1, U_N
        TST  R1
        BEQ  uc_ok
        LDV  R2, U_CH
        ADD  R2, R2, R1
        STV  R2, U_CH, R3
        LI   R2, 512
        CMP  R1, R2
        BNE  uc_ok                ; secteur partiel : c'etait le dernier
        LI   R2, 256
        ADD  R4, R4, R2
        ADDI R5, R5, -1
        BNE  uc_l
uc_ok:  MOV  R1, R0
uc_r:   POP  R5
        POP  R4
        POP  R7
        RET


; =============================================================================
;  usb_fat_sim.asm : programme du banc tb_usb7 (rapport 15, etape 7) : le CODE FAT32 REEL de exemples/usb.asm (lecture de secteurs par
;  les registres DSK_*, montage, repertoire, FAT, lecture d'un fichier), sans le moniteur. FICHIER GENERE par outils/mk_usb.py.
;  Place en 0x0000 A LA PLACE du moniteur. Resultats en RAM (0x0F80...), puis HALT :
;    0x0F80 code du montage (0 = bon)      0x0F81 secteurs par cluster      0x0F82 cluster de la racine (poids faible)
;    0x0F83/84 1er secteur de donnees      0x0F85 1er secteur de la partition (poids faible)      0x0F86 1er secteur de la FAT (poids faible)
;    0x0F88 nombre d'entrees (fichiers et dossiers) de la racine, 0x0F89 empreinte de leurs 6 premiers mots (voir rot_xor)
;    0x0F90... fichier 1, 0x0F98... fichier 2 : [code, taille lo, taille hi, octets lus lo, hi, empreinte du contenu]    0x0FA0 = 0xD0E6 : fini
;  empreinte : S = 0 ; pour chaque mot w (2 octets, octet haut d'abord ; fichier de taille impaire : octet bas = 0) : S = rot_gauche_1(S) XOR w
; =============================================================================
.org 0x0000

; ---- variables et tampons FAT32 de la cle (relogees : le moniteur garde les siens en 0x7C00-0x7EFB) ----
.equ SECBUF,  0x7A00          ; secteur de la cle (donnees, repertoire, secteur de demarrage)
.equ FATBUF,  0x7B00          ; secteur de FAT de la cle
.equ FS_OK,    0x2E00
.equ FS_SH,    0x2E01
.equ FS_SPC,   0x2E02
.equ FS_FAT,   0x2E03
.equ FS_FSZ,   0x2E05
.equ FS_DAT,   0x2E07
.equ FS_ROOT,  0x2E09
.equ FS_NFAT,  0x2E0B
.equ FS_MAXCL, 0x2E0C
.equ FS_FSI,   0x2E0E
.equ FS_DIRTY, 0x2E10
.equ FS_HINT,  0x2E11
.equ FC_LBA,   0x2E13
.equ LBA,      0x2E15
.equ CLU,      0x2E17
.equ NXT,      0x2E19
.equ T1,       0x2E1B
.equ T2,       0x2E1D
.equ DCLU,     0x2E1F
.equ DSEC,     0x2E21
.equ DIDX,     0x2E22
.equ DOFF,     0x2E23
.equ DLBA,     0x2E24
.equ FS_SIZE,  0x2E26
.equ FS_CL,    0x2E28
.equ FS_ATTR,  0x2E2A
.equ FS_N,     0x2E2B
.equ W_DLBA,   0x2E31
.equ W_DOFF,   0x2E33
.equ W_OCL,    0x2E34
.equ W_FC,     0x2E36
.equ FS_LEN,   0x2E38
.equ FS_LIMIT, 0x2E3A
.equ FS_SRC,   0x2E3B
.equ FS_MODE,  0x2E3C
.equ REM,      0x2E3D
.equ PREV,     0x2E3F
.equ SECI,     0x2E41
.equ FS_HDR,   0x2E42
.equ FS_ENTRY, 0x2E43
.equ NB,       0x2E44
.equ ODD,      0x2E56
.equ HOLD,     0x2E57
.equ FS_CNT,   0x2E58
.equ LASTCH,   0x2E59
.equ AWRAP,    0x2E5A
.equ W_NEW,    0x2E5B
.equ PART,     0x2E50
.equ TOT,      0x2E52
.equ DATREL,   0x2E54
.equ E_NOFAT,  0x1001
.equ E_NOTF,   0x1002
.equ E_NAME,   0x1003
.equ E_FULLD,  0x1004
.equ E_FULLC,  0x1005
.equ E_BIG,    0x1006
.equ E_CORR,   0x1007
.equ E_ISDIR,  0x1008
.equ E_END,    0xFFFF

.equ S_SLOT, 0x2EB0
.equ S_CNT,  0x2EB1
.equ RES,    0x0F80

sim_main:
        LI   R6, 0x7F00
        CALL fs_ens
        LI   R2, RES
        SW   R1, 0(R2)
        LDV  R1, FS_SPC
        STV  R1, 0x0F81, R2
        LDV  R1, FS_ROOT
        STV  R1, 0x0F82, R2
        LDV  R1, FS_DAT
        STV  R1, 0x0F83, R2
        LI   R1, FS_DAT
        LW   R1, 1(R1)
        STV  R1, 0x0F84, R2
        LDV  R1, PART
        STV  R1, 0x0F85, R2
        LDV  R1, FS_FAT
        STV  R1, 0x0F86, R2
        ; ---- la racine : nombre d'entrees et empreinte
        STV  R0, S_CNT, R2
        CALL dir_open
        MOV  R4, R0
sl_l:   CALL dir_next
        TST  R1
        BNE  sl_d                 ; fin du repertoire (ou erreur)
        CALL de_kind
        TST  R1
        BEQ  sl_d
        ADDI R2, R1, -3
        BEQ  sl_k
        ADDI R2, R1, -4
        BNE  sl_l
sl_k:   LDV  R1, S_CNT
        ADDI R1, R1, 1
        STV  R1, S_CNT, R2
        MOV  R5, R0
sl_w:   MOV  R1, R5
        CALL de_word
        LLI  R2, 15               ; S = rot_gauche_1(S) XOR mot
        SRL  R2, R4, R2
        ADD  R4, R4, R4
        OR   R4, R4, R2
        XOR  R4, R4, R1
        ADDI R5, R5, 1
        ADDI R2, R5, -6
        BNE  sl_w
        J    sl_l
sl_d:   LDV  R1, S_CNT
        STV  R1, 0x0F88, R2
        STV  R4, 0x0F89, R2
        ; ---- deux fichiers
        LI   R1, n_f1
        LI   R2, 0x0F90
        CALL fsum
        LI   R1, n_f2
        LI   R2, 0x0F98
        CALL fsum
        LI   R1, 0xD0E6
        STV  R1, 0x0FA0, R2
        HALT

; fsum : R1 = nom (1 caractere par mot), R2 = zone de resultats (6 mots)
fsum:   PUSH R7
        PUSH R4
        PUSH R5
        LI   R3, 0xEEEE           ; « pas fini » tant que le code n'est pas ecrit
        SW   R3, 0(R2)
        STV  R2, S_SLOT, R3
        CALL fs_pname
        TST  R1
        BNE  fz_x
        CALL fs_find
        TST  R1
        BNE  fz_x
        LDV  R2, S_SLOT
        LDV  R1, FS_SIZE
        SW   R1, 1(R2)
        LI   R1, FS_SIZE
        LW   R1, 1(R1)
        SW   R1, 2(R2)
        CALL ur_open
        CLR32 U_TOT
        MOV  R4, R0
fz_l:   LI   R2, CHB
        CALL ur_chunk
        TST  R1
        BNE  fz_x
        LDV  R1, U_CH
        TST  R1
        BEQ  fz_d
        LDV  R2, U_CH
        LI   R1, U_TOT
        CALL m32addk
        LDV  R1, U_CH
        ADDI R1, R1, 1
        LLI  R2, 1
        SRL  R5, R1, R2           ; mots du morceau
        LI   R3, CHB
fz_s:   LW   R1, 0(R3)
        LLI  R2, 15               ; S = rot_gauche_1(S) XOR mot
        SRL  R2, R4, R2
        ADD  R4, R4, R4
        OR   R4, R4, R2
        XOR  R4, R4, R1
        ADDI R3, R3, 1
        ADDI R5, R5, -1
        BNE  fz_s
        J    fz_l
fz_d:   LDV  R2, S_SLOT
        LI   R1, U_TOT
        LW   R3, 0(R1)
        SW   R3, 3(R2)
        LW   R3, 1(R1)
        SW   R3, 4(R2)
        SW   R4, 5(R2)
        SW   R0, 0(R2)
        J    fz_r
fz_x:   LDV  R2, S_SLOT
        SW   R1, 0(R2)
fz_r:   POP  R5
        POP  R4
        POP  R7
        RET

putc:   RET                       ; (pd32 du code FAT32 : jamais appelee ici)
n_f1:   .string "A.BIN"
n_f2:   .string "FRAG.BIN"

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

; ---- lba_rd : lit le secteur LBA de la cle dans le tampon R2 (256 mots) -> R1 = 0 / 0x4000 | DSK_ERR
lba_rd: PUSH R7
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
        LLI  R2, 1
        SW   R2, 0(R1)            ; la commande met « occupe » tout de suite : on peut sonder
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

lba_wr: LI   R1, 0x4020           ; ecriture non geree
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


; =============================================================================
;  Code FAT32 du moniteur (outils/fs_fragment.asm), parties de lecture
; =============================================================================
m32cp:  LW   R3, 0(R2)          ; R1 = destination, R2 = source
        SW   R3, 0(R1)
        LW   R3, 1(R2)
        SW   R3, 1(R1)
        RET

m32add: PUSH R4                 ; [R1] += [R2]
        LW   R3, 0(R1)
        LW   R4, 0(R2)
        ADD  R3, R3, R4
        SW   R3, 0(R1)
        CMP  R3, R4             ; somme < opérande : il y a eu une retenue (C = 1)
        LW   R3, 1(R1)
        LW   R4, 1(R2)
        BGEU m32a1
        ADDI R3, R3, 1
m32a1:  ADD  R3, R3, R4
        SW   R3, 1(R1)
        POP  R4
        RET

m32addk:                        ; [R1] += R2 (16 bits non signé)
        LW   R3, 0(R1)
        ADD  R3, R3, R2
        SW   R3, 0(R1)
        CMP  R3, R2
        BGEU m32k1
        LW   R3, 1(R1)
        ADDI R3, R3, 1
        SW   R3, 1(R1)
m32k1:  RET

m32sub: PUSH R4                 ; [R1] -= [R2]
        LW   R3, 0(R1)
        LW   R4, 0(R2)
        SUB  R3, R3, R4         ; C = emprunt
        SW   R3, 0(R1)
        LW   R3, 1(R1)
        LW   R4, 1(R2)
        BGEU m32s1
        ADDI R3, R3, -1
m32s1:  SUB  R3, R3, R4
        SW   R3, 1(R1)
        POP  R4
        RET

m32subk:                        ; [R1] -= R2
        LW   R3, 0(R1)
        SUB  R3, R3, R2
        SW   R3, 0(R1)
        BGEU m32t1
        LW   R3, 1(R1)
        ADDI R3, R3, -1
        SW   R3, 1(R1)
m32t1:  RET

m32shl: PUSH R4                 ; [R1] <<= R2 (R2 petit)
        PUSH R5
        LW   R3, 0(R1)
        LW   R4, 1(R1)
shl_lp:  TST  R2
        BEQ  shl_dn
        LLI  R5, 1
        SLL  R4, R4, R5
        LLI  R5, 15
        SRL  R5, R3, R5
        OR   R4, R4, R5
        LLI  R5, 1
        SLL  R3, R3, R5
        ADDI R2, R2, -1
        J    shl_lp
shl_dn:  SW   R3, 0(R1)
        SW   R4, 1(R1)
        POP  R5
        POP  R4
        RET

m32shr: PUSH R4                 ; [R1] >>= R2
        PUSH R5
        LW   R3, 0(R1)
        LW   R4, 1(R1)
shr_lp:  TST  R2
        BEQ  shr_dn
        LLI  R5, 1
        SRL  R3, R3, R5
        LLI  R5, 15
        SLL  R5, R4, R5
        OR   R3, R3, R5
        LLI  R5, 1
        SRL  R4, R4, R5
        ADDI R2, R2, -1
        J    shr_lp
shr_dn:  SW   R3, 0(R1)
        SW   R4, 1(R1)
        POP  R5
        POP  R4
        RET

m32cmp: PUSH R4                 ; R1 = adresse de a, R2 = adresse de b → R1 = 0 (=), 1 (>), 0xFFFF (<)
        LW   R3, 1(R1)
        LW   R4, 1(R2)
        CMP  R3, R4
        BNE  mc_1
        LW   R3, 0(R1)
        LW   R4, 0(R2)
        CMP  R3, R4
mc_1:   BEQ  mc_eq
        BLTU mc_lt
        LLI  R1, 1
        J    mc_dn
mc_lt:  ADDI   R1, R0, -1
        J    mc_dn
mc_eq:  MOV  R1, R0
mc_dn:  POP  R4
        RET

swap16: LLI  R2, 8              ; R1 = octets échangés (valeur d'un champ « petit-boutiste »)
        SLL  R3, R1, R2
        SRL  R1, R1, R2
        OR   R1, R1, R3
        RET

sb_get: LLI  R2, 1              ; R1 = n° d'octet (0..511) dans SECBUF → R1 = l'octet
        SRL  R3, R1, R2
        LI   R2, SECBUF
        ADD  R3, R3, R2
        LW   R3, 0(R3)
        ADDI R2, R0, 1
        AND  R1, R1, R2
        BNE  sg_lo
        LLI  R2, 8
        SRL  R3, R3, R2         ; numéro pair : octet haut du mot
sg_lo:  LLI  R2, 0xFF
        AND  R1, R3, R2
        RET

sb_le16:                        ; R1 = n° d'octet → R1 = valeur sur 16 bits (petit-boutiste)
        PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R1
        CALL sb_get
        MOV  R5, R1
        ADDI R1, R4, 1
        CALL sb_get
        LLI  R2, 8
        SLL  R1, R1, R2
        OR   R1, R1, R5
        POP  R5
        POP  R4
        POP  R7
        RET

sb_le32:                        ; R1 = n° d'octet, R2 = adresse du résultat (2 mots)
        PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R1
        MOV  R5, R2
        CALL sb_le16
        SW   R1, 0(R5)
        ADDI R1, R4, 2
        CALL sb_le16
        SW   R1, 1(R5)
        POP  R5
        POP  R4
        POP  R7
        RET

fs_mount:
        PUSH R7
        PUSH R4
        PUSH R5
        CALL sd_ens
        TST  R1
        BNE  fm_ret
        CLR32 LBA               ; secteur 0
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  fm_ret
        CLR32 PART
        LI   R1, 510
        CALL sb_le16
        LI   R2, 0xAA55
        CMP  R1, R2
        BNE  fm_nofat
        MOV  R1, R0
        CALL sb_get             ; 1er octet : EB / E9 = saut d'un secteur de démarrage (disque sans partitions)
        LLI  R2, 0xEB
        CMP  R1, R2
        BEQ  fm_bpb
        LLI  R2, 0xE9
        CMP  R1, R2
        BEQ  fm_bpb
        MOV  R4, R0             ; sinon : MBR → cherche une partition de type 0B / 0C
fm_pl:  LLI  R2, 4
        SLL  R1, R4, R2
        LI   R2, 450
        ADD  R1, R1, R2         ; octet 446 + 16*i + 4 = type
        CALL sb_get
        LLI  R2, 0x0B
        CMP  R1, R2
        BEQ  fm_pf
        LLI  R2, 0x0C
        CMP  R1, R2
        BEQ  fm_pf
        ADDI R4, R4, 1
        ADDI R2, R0, 4
        CMP  R4, R2
        BNE  fm_pl
        J    fm_nofat
fm_pf:  LLI  R2, 4
        SLL  R1, R4, R2
        LI   R2, 454
        ADD  R1, R1, R2         ; octet 446 + 16*i + 8 = 1er secteur de la partition
        LI   R2, PART
        CALL sb_le32
        CP32 LBA, PART
        LI   R2, SECBUF
        CALL lba_rd             ; secteur de démarrage de la partition
        TST  R1
        BNE  fm_ret
        LI   R1, 510
        CALL sb_le16
        LI   R2, 0xAA55
        CMP  R1, R2
        BNE  fm_nofat
fm_bpb: LI   R1, 11
        CALL sb_le16            ; octets par secteur : 512 exigés
        LI   R2, 0x200
        CMP  R1, R2
        BNE  fm_nofat
        LI   R1, 17
        CALL sb_le16            ; entrées de racine FAT12/16 : 0 en FAT32
        TST  R1
        BNE  fm_nofat
        LI   R1, 22
        CALL sb_le16            ; secteurs par FAT FAT12/16 : 0 en FAT32
        TST  R1
        BNE  fm_nofat
        LI   R1, 13
        CALL sb_get             ; secteurs par cluster
        TST  R1
        BEQ  fm_nofat
        STV  R1, FS_SPC, R2
        MOV  R3, R0
fm_lg:  ADDI R2, R0, 1          ; log2
        CMP  R1, R2
        BEQ  fm_lgd
        LLI  R2, 1
        SRL  R1, R1, R2
        ADDI R3, R3, 1
        J    fm_lg
fm_lgd: STV  R3, FS_SH, R2
        LI   R1, 16
        CALL sb_get             ; nombre de FAT
        STV  R1, FS_NFAT, R2
        CP32 FS_FAT, PART
        LI   R1, 14
        CALL sb_le16            ; secteurs réservés
        LI   R2, DATREL
        SW   R1, 0(R2)
        SW   R0, 1(R2)
        MOV  R2, R1
        LI   R1, FS_FAT
        CALL m32addk            ; FAT 1 = partition + réservés
        LI   R1, 32
        LI   R2, TOT
        CALL sb_le32
        LI   R1, TOT
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BNE  fm_t
        LLI  R1, 19             ; petit volume : le nombre de secteurs est dans le champ 16 bits
        CALL sb_le16
        LI   R2, TOT
        SW   R1, 0(R2)
fm_t:
        LI   R1, 36
        LI   R2, FS_FSZ
        CALL sb_le32
        LI   R1, 44
        LI   R2, FS_ROOT
        CALL sb_le32
        LDV  R4, FS_NFAT
fm_nf:  TST  R4
        BEQ  fm_nd
        ADD32 DATREL, FS_FSZ    ; + une taille de FAT par copie
        ADDI R4, R4, -1
        J    fm_nf
fm_nd:  CP32 FS_DAT, PART
        ADD32 FS_DAT, DATREL
        CP32 T1, TOT
        SUB32 T1, DATREL        ; secteurs de données
        LI   R1, T1
        LDV  R2, FS_SH
        CALL m32shr             ; nombre de clusters
        ADDK T1, 2
        CP32 FS_MAXCL, T1
        CLR32 FS_FSI
        LI   R1, 48
        CALL sb_le16            ; secteur FSInfo
        TST  R1
        BEQ  fm_nfi
        ADDI   R2, R0, -1
        CMP  R1, R2
        BEQ  fm_nfi
        MOV  R4, R1
        CP32 FS_FSI, PART
        MOV  R2, R4
        LI   R1, FS_FSI
        CALL m32addk
fm_nfi: LI   R1, FC_LBA
        ADDI   R2, R0, -1
        SW   R2, 0(R1)
        SW   R2, 1(R1)
        CLR32 FS_HINT
        ADDK FS_HINT, 2
        STV  R0, FS_DIRTY, R2
        ADDI R1, R0, 1
        STV  R1, FS_OK, R2
        MOV  R1, R0
        J    fm_ret
fm_nofat:
        LI   R1, E_NOFAT
fm_ret: POP  R5
        POP  R4
        POP  R7
        RET

; fs_ens : monte si ce n'est pas déjà fait → R1 = 0 / code
fs_ens: LDV  R1, FS_OK
        TST  R1
        BNE  fe_done
        LI   R2, fs_mount       ; saut lointain sans toucher à R7
        JALR R0, R2, 0
fe_done:
        MOV  R1, R0
        RET

clu2lba:                        ; LBA ← secteur de données du cluster CLU
        PUSH R7
        CP32 LBA, CLU
        SUBK LBA, 2
        LI   R1, LBA
        LDV  R2, FS_SH
        CALL m32shl
        ADD32 LBA, FS_DAT
        POP  R7
        RET

fat_pos:                        ; charge si besoin le secteur de FAT du cluster CLU
        PUSH R7                 ; → R1 = 0 / code, R2 = adresse de l'entrée dans FATBUF
        CP32 LBA, CLU
        SHR32 LBA, 7            ; 128 entrées de 4 octets par secteur
        ADD32 LBA, FS_FAT
        CMP32 LBA, FC_LBA
        TST  R1
        BEQ  fp_have            ; déjà dans FATBUF
        LI   R2, FATBUF
        CALL lba_rd
        TST  R1
        BNE  fp_ret
        CP32 FC_LBA, LBA
fp_have:
        LDV  R1, CLU
        LLI  R2, 127
        AND  R1, R1, R2
        ADD  R1, R1, R1         ; 2 mots par entrée
        LI   R2, FATBUF
        ADD  R2, R2, R1
        MOV  R1, R0
fp_ret: POP  R7
        RET

fat_get:                        ; NXT ← entrée de FAT du cluster CLU
        PUSH R7
        PUSH R4
        CALL fat_pos
        TST  R1
        BNE  fg_ret
        MOV  R4, R2
        LW   R1, 0(R4)
        CALL swap16
        STV  R1, NXT, R2
        LW   R1, 1(R4)
        CALL swap16
        LI   R2, 0x0FFF         ; 28 bits seulement
        AND  R1, R1, R2
        LI   R2, NXT
        SW   R1, 1(R2)
        MOV  R1, R0
fg_ret: POP  R4
        POP  R7
        RET

fat_set:                        ; entrée de FAT du cluster CLU ← NXT (dans les deux copies de la FAT)
        PUSH R7
        PUSH R4
        CALL fat_pos
        TST  R1
        BNE  fe_ret
        MOV  R4, R2
        LDV  R1, NXT
        CALL swap16
        SW   R1, 0(R4)
        LI   R2, NXT
        LW   R1, 1(R2)
        CALL swap16
        SW   R1, 1(R4)
        CP32 LBA, FC_LBA
        LI   R2, FATBUF
        CALL lba_wr
        TST  R1
        BNE  fe_ret
        LDV  R1, FS_NFAT
        ADDI R2, R0, 1
        CMP  R1, R2
        BEQ  fe_ok              ; une seule FAT
        ADD32 LBA, FS_FSZ       ; 2e copie
        LI   R2, FATBUF
        CALL lba_wr
        TST  R1
        BNE  fe_ret
fe_ok:  MOV  R1, R0
fe_ret: POP  R4
        POP  R7
        RET

nxt_end:                        ; R1 = 1 si NXT marque la fin de chaîne (ou est invalide), sinon 0
        LI   R1, NXT
        LW   R2, 1(R1)
        LW   R1, 0(R1)
        TST  R2
        BNE  ne_hi
        LLI  R3, 2
        CMP  R1, R3
        BLTU ne_yes             ; 0 ou 1 : libre / réservé
        J    ne_no
ne_hi:  LI   R3, 0x0FFF
        CMP  R2, R3
        BNE  ne_no
        LI   R3, 0xFFF8
        CMP  R1, R3
        BGEU ne_yes             ; 0FFFFFF8..F : fin de chaîne
ne_no:  MOV  R1, R0
        RET
ne_yes: ADDI R1, R0, 1
        RET

dir_open:
        PUSH R7
        CP32 DCLU, FS_ROOT
        LI   R1, DSEC
        ADDI   R2, R0, -1
        SW   R2, 0(R1)
        LI   R1, DIDX
        LLI  R2, 15
        SW   R2, 0(R1)
        POP  R7
        RET

; dir_next : entrée suivante → R1 = 0 (DOFF et DLBA décrivent l'entrée, son secteur est dans SECBUF),
;            E_END = plus d'entrées, ou un code d'erreur
dir_next:
        PUSH R7
        LDV  R1, DIDX
        ADDI R1, R1, 1
        STV  R1, DIDX, R2
        LLI  R2, 16
        CMP  R1, R2
        BLTU dn_have            ; encore une entrée dans le secteur chargé
        LDV  R1, DSEC
        ADDI R1, R1, 1          ; secteur suivant (FFFF + 1 = 0 : début du répertoire)
        LDV  R2, FS_SPC
        CMP  R1, R2
        BLTU dn_sec             ; toujours dans le même cluster
        CP32 CLU, DCLU
        CALL fat_get
        TST  R1
        BNE  dn_ret
        CALL nxt_end
        TST  R1
        BNE  dn_end
        CP32 DCLU, NXT
        MOV  R1, R0
dn_sec: STV  R1, DSEC, R2
        CP32 CLU, DCLU
        CALL clu2lba
        LDV  R2, DSEC
        LI   R1, LBA
        CALL m32addk
        CP32 DLBA, LBA
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  dn_ret
        STV  R0, DIDX, R2
dn_have:
        LDV  R1, DIDX
        LLI  R2, 4
        SLL  R1, R1, R2
        STV  R1, DOFF, R2
        MOV  R1, R0
dn_ret: POP  R7
        RET
dn_end: LI   R1, E_END
        J    dn_ret

de_word:                        ; R1 = n° de mot (0..15) → R1 = mot de l'entrée courante
        LDV  R2, DOFF
        ADD  R2, R2, R1
        LI   R3, SECBUF
        ADD  R2, R2, R3
        LW   R1, 0(R2)
        RET

de_byte:                        ; R1 = n° d'octet (0..31) → R1 = octet de l'entrée courante
        PUSH R7
        PUSH R4
        MOV  R4, R1
        LLI  R2, 1
        SRL  R1, R1, R2
        CALL de_word
        ADDI R2, R0, 1
        AND  R2, R4, R2
        BNE  db_lo
        LLI  R2, 8
        SRL  R1, R1, R2
db_lo:  LLI  R2, 0xFF
        AND  R1, R1, R2
        POP  R4
        POP  R7
        RET

; de_kind : 0 = fin du répertoire, 1 = entrée libre, 2 = à ignorer (nom long, volume, caché), 3 = fichier, 4 = dossier
de_kind:
        PUSH R7
        MOV  R1, R0
        CALL de_byte
        TST  R1
        BNE  dk_1
        MOV  R1, R0
        J    dk_ret
dk_1:   LLI  R2, 0xE5
        CMP  R1, R2
        BNE  dk_2
        ADDI R1, R0, 1
        J    dk_ret
dk_2:   LLI  R1, 11
        CALL de_byte            ; attributs
        LLI  R2, 0x0F
        AND  R3, R1, R2
        CMP  R3, R2
        BEQ  dk_skip            ; 0F : morceau de nom long
        LLI  R2, 0x0E
        AND  R3, R1, R2
        BNE  dk_skip            ; caché (2), système (4) ou volume (8)
        LLI  R2, 0x10
        AND  R3, R1, R2
        BNE  dk_dir
        ADDI R1, R0, 3
        J    dk_ret
dk_dir: ADDI R1, R0, 4
        J    dk_ret
dk_skip:
        ADDI R1, R0, 2
dk_ret: POP  R7
        RET

de_match:                       ; R1 = 1 si le nom de l'entrée courante est FS_N
        PUSH R7
        PUSH R4
        MOV  R4, R0
dm_lp:  MOV  R1, R4
        CALL de_word
        LI   R2, FS_N
        ADD  R2, R2, R4
        LW   R2, 0(R2)
        XOR  R1, R1, R2
        ADDI R3, R4, -5
        BEQ  dm_last
        TST  R1
        BNE  dm_no
        ADDI R4, R4, 1
        J    dm_lp
dm_last:
        LI   R2, 0xFF00         ; mot 5 : seul l'octet haut fait partie du nom (le bas = attributs)
        AND  R1, R1, R2
        BNE  dm_no
        ADDI R1, R0, 1
        J    dm_ret
dm_no:  MOV  R1, R0
dm_ret: POP  R4
        POP  R7
        RET

; fs_pname : R1 = adresse d'un nom tapé (1 caractère par mot, fini par 0 ou espace)
;            → FS_N (8.3 en majuscules, complété par des espaces) ; R1 = 0 / E_NAME ;
;            R2 = adresse après le nom et les espaces qui suivent
fs_pname:
        PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R1
pn_s:   LW   R1, 0(R4)          ; saute les espaces de tête
        LLI  R2, 0x20
        CMP  R1, R2
        BNE  pn_s2
        ADDI R4, R4, 1
        J    pn_s
pn_s2:  LI   R2, NB
        LLI  R3, 0x20
        LLI  R5, 12
pn_f:   SW   R3, 0(R2)
        ADDI R2, R2, 1
        ADDI R5, R5, -1
        BNE  pn_f
        MOV  R5, R0             ; nombre de caractères de la base
pn_b:   LW   R1, 0(R4)
        TST  R1
        BEQ  pn_eb
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  pn_eb
        LLI  R2, 0x2E
        CMP  R1, R2
        BEQ  pn_dot
        ADDI R2, R0, 8
        CMP  R5, R2
        BGEU pn_bad             ; plus de 8 caractères
        CALL pn_up
        LI   R2, NB
        ADD  R2, R2, R5
        SW   R1, 0(R2)
        ADDI R5, R5, 1
        ADDI R4, R4, 1
        J    pn_b
pn_dot: TST  R5
        BEQ  pn_bad             ; « .ASM » : pas de nom
        ADDI R4, R4, 1
        MOV  R5, R0             ; nombre de caractères de l'extension
pn_e:   LW   R1, 0(R4)
        TST  R1
        BEQ  pn_pk
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  pn_pk
        LLI  R2, 0x2E
        CMP  R1, R2
        BEQ  pn_bad             ; deux points
        ADDI R2, R0, 3
        CMP  R5, R2
        BGEU pn_bad             ; plus de 3 caractères
        CALL pn_up
        LI   R2, NB+8
        ADD  R2, R2, R5
        SW   R1, 0(R2)
        ADDI R5, R5, 1
        ADDI R4, R4, 1
        J    pn_e
pn_eb:  TST  R5
        BEQ  pn_bad             ; nom vide
pn_pk:  MOV  R5, R0             ; compacte les 12 octets en 6 mots
pn_k:   ADD  R1, R5, R5
        LI   R2, NB
        ADD  R2, R2, R1
        LW   R1, 0(R2)
        LW   R3, 1(R2)
        LLI  R2, 8
        SLL  R1, R1, R2
        OR   R1, R1, R3
        LI   R2, FS_N
        ADD  R2, R2, R5
        SW   R1, 0(R2)
        ADDI R5, R5, 1
        ADDI R2, R0, 6
        CMP  R5, R2
        BNE  pn_k
pn_sp:  LW   R1, 0(R4)
        LLI  R2, 0x20
        CMP  R1, R2
        BNE  pn_ok
        ADDI R4, R4, 1
        J    pn_sp
pn_ok:  MOV  R2, R4
        MOV  R1, R0
        J    pn_ret
pn_bad: MOV  R2, R4
        LI   R1, E_NAME
pn_ret: POP  R5
        POP  R4
        POP  R7
        RET
pn_up:  LLI  R2, 0x61           ; minuscule → majuscule
        CMP  R1, R2
        BLTU pu_r
        LLI  R2, 0x7B
        CMP  R1, R2
        BGEU pu_r
        ADDI R1, R1, -32
pu_r:   RET

; fs_find : cherche FS_N dans la racine → R1 = 0 (FS_SIZE, FS_CL, FS_ATTR, DLBA, DOFF) / E_NOTF / code
fs_find:
        PUSH R7
        CALL dir_open
ff_lp:  CALL dir_next
        TST  R1
        BEQ  ff_ent
        LI   R2, E_END
        CMP  R1, R2
        BNE  ff_ret             ; vraie erreur
ff_nf:  LI   R1, E_NOTF
        J    ff_ret
ff_ent: CALL de_kind
        TST  R1
        BEQ  ff_nf              ; marqueur de fin
        ADDI R2, R1, -3
        BEQ  ff_cmp             ; fichier
        ADDI R2, R1, -4
        BNE  ff_lp              ; ni fichier ni dossier
ff_cmp: CALL de_match
        TST  R1
        BEQ  ff_lp
        LLI  R1, 10
        CALL de_word
        CALL swap16
        LI   R2, FS_CL
        SW   R1, 1(R2)          ; cluster, poids fort
        LLI  R1, 13
        CALL de_word
        CALL swap16
        LI   R2, FS_CL
        SW   R1, 0(R2)          ; cluster, poids faible
        LLI  R1, 14
        CALL de_word
        CALL swap16
        LI   R2, FS_SIZE
        SW   R1, 0(R2)
        LLI  R1, 15
        CALL de_word
        CALL swap16
        LI   R2, FS_SIZE
        SW   R1, 1(R2)
        LLI  R1, 5
        CALL de_word
        LLI  R2, 0xFF
        AND  R1, R1, R2
        STV  R1, FS_ATTR, R2
        MOV  R1, R0
ff_ret: POP  R7
        RET

; fs_slot : cherche une entrée libre (0x00 ou 0xE5) → R1 = 0 (DLBA, DOFF) / E_FULLD / code
div10:  PUSH R4                 ; T1 ← T1 / 10 ; R1 = reste
        PUSH R5
        LI   R1, T1
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        MOV  R4, R0
        LLI  R5, 32
dv_lp:  LLI  R1, 15
        SRL  R1, R3, R1         ; bit de poids fort
        ADD  R4, R4, R4
        OR   R4, R4, R1         ; reste = reste*2 + bit
        ADD  R3, R3, R3
        LLI  R1, 15
        SRL  R1, R2, R1
        OR   R3, R3, R1
        ADD  R2, R2, R2         ; décale le dividende
        LLI  R1, 10
        CMP  R4, R1
        BLTU dv_n
        SUB  R4, R4, R1
        ADDI R2, R2, 1          ; bit de quotient = 1
dv_n:   ADDI R5, R5, -1
        BNE  dv_lp
        LI   R1, T1
        SW   R2, 0(R1)
        SW   R3, 1(R1)
        MOV  R1, R4
        POP  R5
        POP  R4
        RET

pd32:   PUSH R7                 ; R1 = adresse d'un nombre de 32 bits → affiché en décimal
        PUSH R4
        MOV  R4, R0
        MOV  R2, R1
        LI   R1, T1
        CALL m32cp
pd_lp:  CALL div10
        PUSH R1
        ADDI R4, R4, 1
        LI   R1, T1
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BNE  pd_lp
pd_pr:  POP  R1
        LLI  R2, 0x30
        ADD  R1, R1, R2
        CALL putc
        ADDI R4, R4, -1
        BNE  pd_pr
        POP  R4
        POP  R7
        RET


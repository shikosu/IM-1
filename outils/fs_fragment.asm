; =============================================================================
; Système de fichiers FAT32 (racine seulement, noms 8.3) au-dessus de la carte microSD.
; Fichier lu par outils/mk_monitor_uart.py : les macros LDV, STV, CP32, ADD32… sont développées
; par outils/asmpp.py (voir ce fichier pour leur description).
;
; Disposition de la carte attendue : table de partitions MBR (type 0B/0C) ou « superfloppy », FAT32,
; 512 octets par secteur. Un fichier est lu octet par octet (octet haut du mot d'abord quand on
; compacte 2 octets par mot, comme pour les secteurs bruts).
;
; Conventions : arguments R1-R3, résultat R1 (0 = OK, sinon un code d'erreur), R4-R5 préservés,
; R6 = pile, R7 = retour. Les fonctions « m32… » et « sb_… » détruisent R1-R3.
; Tampons (RAM utilisateur haute) : SECBUF = 0x7C00 (secteur de données / répertoire),
; FATBUF = 0x7D00 (secteur de FAT). Les programmes utilisateur ne doivent pas y toucher.
; =============================================================================
.equ SECBUF,  0x7C00
.equ FATBUF,  0x7D00

; ---- variables du système de fichiers : RAM haute 0x7EA0-0x7EFB (la page 0x0F60-0x0FFF du moniteur sert de code) ----
.equ FS_OK,    0x7EA0         ; 1 = monté
.equ FS_SH,    0x7EA1         ; log2 (secteurs par cluster)
.equ FS_SPC,   0x7EA2         ; secteurs par cluster
.equ FS_FAT,   0x7EA3         ; (2) 1er secteur de la FAT 1
.equ FS_FSZ,   0x7EA5         ; (2) secteurs par FAT
.equ FS_DAT,   0x7EA7         ; (2) 1er secteur de la zone de données (cluster 2)
.equ FS_ROOT,  0x7EA9         ; (2) 1er cluster du répertoire racine
.equ FS_NFAT,  0x7EAB         ; nombre de FAT
.equ FS_MAXCL, 0x7EAC         ; (2) 1er numéro de cluster qui n'existe pas
.equ FS_FSI,   0x7EAE         ; (2) secteur FSInfo (0 = aucun)
.equ FS_DIRTY, 0x7EB0         ; 1 = FSInfo déjà invalidé depuis le montage
.equ FS_HINT,  0x7EB1         ; (2) où chercher un cluster libre
.equ FC_LBA,   0x7EB3         ; (2) secteur de FAT présent dans FATBUF (FFFFFFFF = aucun)
.equ LBA,      0x7EB5         ; (2) numéro de secteur de travail
.equ CLU,      0x7EB7         ; (2) cluster de travail
.equ NXT,      0x7EB9         ; (2) résultat de fat_get / argument de fat_set
.equ T1,       0x7EBB         ; (2) temporaires
.equ T2,       0x7EBD         ; (2)
.equ DCLU,     0x7EBF         ; (2) cluster du répertoire en cours de lecture
.equ DSEC,     0x7EC1         ; numéro de secteur dans le cluster (FFFF = pas commencé)
.equ DIDX,     0x7EC2         ; entrée courante 0..15
.equ DOFF,     0x7EC3         ; décalage (en mots) de l'entrée dans SECBUF
.equ DLBA,     0x7EC4         ; (2) secteur contenant l'entrée courante
.equ FS_SIZE,  0x7EC6         ; (2) taille du fichier trouvé
.equ FS_CL,    0x7EC8         ; (2) 1er cluster du fichier trouvé
.equ FS_ATTR,  0x7ECA         ; attributs du fichier trouvé
.equ FS_N,     0x7ECB         ; (6) nom 8.3 compacté, 2 octets par mot
.equ W_DLBA,   0x7ED1         ; (2) entrée choisie pour l'écriture
.equ W_DOFF,   0x7ED3
.equ W_OCL,    0x7ED4         ; (2) ancien 1er cluster
.equ W_FC,     0x7ED6         ; (2) nouveau 1er cluster
.equ FS_LEN,   0x7ED8         ; (2) entrée de fs_wr : nombre d'octets à écrire
.equ FS_LIMIT, 0x7EDA         ; entrée de fs_rd : adresse haute exclusive de la destination (0 = pas de limite)
.equ FS_SRC,   0x7EDB         ; adresse RAM source / destination
.equ FS_MODE,  0x7EDC         ; 0 = 2 octets par mot, 1 = 1 octet par mot, 2 = console
.equ REM,      0x7EDD         ; (2) octets restants
.equ PREV,     0x7EDF         ; (2) cluster précédent de la chaîne
.equ SECI,     0x7EE1         ; secteur dans le cluster
.equ FS_HDR,   0x7EE2         ; 1 = le 1er mot du fichier est l'adresse de chargement (.IMX)
.equ FS_ENTRY, 0x7EE3         ; adresse de chargement lue dans l'en-tête
.equ NB,       0x7EE4         ; (12) nom 8.3 avant compactage, 1 caractère par mot
.equ ODD,      0x7EF6         ; lecture : 1 = un octet haut est en attente dans HOLD
.equ HOLD,     0x7EF7
.equ FS_CNT,   0x7EF8         ; mots écrits dans la destination
.equ LASTCH,   0x7EF9         ; dernier caractère affiché par CAT
.equ AWRAP,    0x7EFA         ; alloc_one : 1 = déjà reparti du début de la FAT
.equ W_NEW,    0x7EFB         ; 1 = nouvelle entrée de répertoire
.equ PART,     0x7EF0         ; (2) 1er secteur de la partition
.equ TOT,      0x7EF2         ; (2) nombre total de secteurs de la partition
.equ DATREL,   0x7EF4         ; (2) secteurs avant la zone de données (relatif à la partition)

; ---- codes d'erreur du système de fichiers (les erreurs de carte restent < 0x1000) ----
.equ E_NOFAT,  0x1001
.equ E_NOTF,   0x1002
.equ E_NAME,   0x1003
.equ E_FULLD,  0x1004
.equ E_FULLC,  0x1005
.equ E_BIG,    0x1006
.equ E_CORR,   0x1007
.equ E_ISDIR,  0x1008
.equ E_END,    0xFFFF         ; fin du répertoire (interne)

; ---- extension du moniteur en BSRAM, 0x9000-0x9FFF (rapport 08, phase M6 ; code dans outils/monitor_ext.asm) ----
.equ EXT_API,  0x9000         ; table d'entrée : API fichiers, opérations 6 et plus (appel par JALR R7)
.equ EXT_BK,   0x9001         ; commande BK  (saut sans lien, R4 = reste de la ligne, retour par main)
.equ EXT_MT,   0x9002         ; commande MT
.equ EXT_GIF,  0x9003         ; commande GIF (lecteur de GIF animé, rapport 14)

; =============================================================================
;  1. Nombres de 32 bits (2 mots : poids faible, poids fort)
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

; =============================================================================
;  2. Secteurs : lecture/écriture à l'adresse LBA, octets d'un secteur déjà lu dans SECBUF
; =============================================================================
lba_rd: PUSH R7                 ; lit le secteur LBA dans le tampon R2 → R1 = 0 / code
        MOV  R3, R2
        LI   R1, LBA
        LW   R2, 1(R1)
        LW   R1, 0(R1)
        STV  R2, SD_HI, R7
        MOV  R2, R3
        CALL sd_rdx
        POP  R7
        RET

lba_wr: PUSH R7                 ; écrit le tampon R2 dans le secteur LBA → R1 = 0 / code
        MOV  R3, R2
        LI   R1, LBA
        LW   R2, 1(R1)
        LW   R1, 0(R1)
        STV  R2, SD_HI, R7
        MOV  R2, R3
        CALL sd_wrx
        POP  R7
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

; =============================================================================
;  3. Montage : trouve la partition FAT32, lit son secteur de démarrage (BPB)
; =============================================================================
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

; =============================================================================
;  4. FAT : cluster → secteur, lecture / écriture d'une entrée de FAT
; =============================================================================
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

; =============================================================================
;  5. Répertoire racine : lecture des entrées de 32 octets (16 mots)
; =============================================================================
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
fs_slot:
        PUSH R7
        CALL dir_open
fl_lp:  CALL dir_next
        TST  R1
        BEQ  fl_ent
        LI   R2, E_END
        CMP  R1, R2
        BNE  fl_ret
        LI   R1, E_FULLD
        J    fl_ret
fl_ent: CALL de_kind
        TST  R1
        BEQ  fl_ok              ; 0 : fin du répertoire = place libre
        ADDI R2, R1, -1
        BNE  fl_lp              ; ni 0 ni 1
fl_ok:  MOV  R1, R0
fl_ret: POP  R7
        RET

; =============================================================================
;  6. Lecture d'un fichier (FS_CL / FS_SIZE viennent de fs_find)
;     FS_SRC = adresse de destination, FS_LIMIT = capacité en mots (0 = illimitée),
;     FS_MODE : 0 = 2 octets par mot (octet haut d'abord), 1 = 1 octet par mot (CR ignoré),
;               2 = affichage sur la console (LF → retour chariot, CR ignoré)
;     → R1 = 0 / code ; FS_CNT = nombre de mots écrits
; =============================================================================
; put_out : écrit le mot R1 en [FS_SRC] et avance → R1 = 0 / E_BIG
;   FS_LIMIT = adresse haute exclusive (0 = pas de limite) ; FS_HDR = 1 : le 1er mot est l'adresse de chargement
put_out:
        LDV  R2, FS_HDR
        TST  R2
        BEQ  po_n
        LI   R2, 0x1000
        CMP  R1, R2
        BLTU po_big             ; en dessous de 0x1000 : zone du moniteur
        STV  R1, FS_SRC, R3     ; 1er mot d'un .IMX : adresse de chargement (et d'exécution)
        STV  R1, FS_ENTRY, R3
        STV  R0, FS_HDR, R3
        MOV  R1, R0
        RET
po_n:   LDV  R2, FS_SRC
        LDV  R3, FS_LIMIT
        TST  R3
        BEQ  po_w
        CMP  R2, R3
        BGEU po_big
po_w:   SW   R1, 0(R2)
        ADDI R2, R2, 1
        STV  R2, FS_SRC, R3
        LDV  R2, FS_CNT
        ADDI R2, R2, 1
        STV  R2, FS_CNT, R3
        MOV  R1, R0
        RET
po_big: LI   R1, E_BIG
        RET

; emit : traite l'octet R1 selon FS_MODE → R1 = 0 / E_BIG (garde R4, R5)
emit:   PUSH R7
        LDV  R2, FS_MODE
        ADDI R3, R2, -2
        BEQ  em_con
        TST  R2
        BNE  em_chr
        LDV  R2, ODD
        TST  R2
        BNE  em_od
        LLI  R2, 8
        SLL  R1, R1, R2
        STV  R1, HOLD, R2
        ADDI R1, R0, 1
        STV  R1, ODD, R2
        MOV  R1, R0
        J    em_ret
em_od:  LDV  R2, HOLD
        OR   R1, R1, R2
        STV  R0, ODD, R2
        CALL put_out
        J    em_ret
em_chr: LLI  R2, 13
        CMP  R1, R2
        BEQ  em_skip
        CALL put_out
        J    em_ret
em_con: LLI  R2, 13
        CMP  R1, R2
        BEQ  em_skip
        LLI  R2, 10
        CMP  R1, R2
        BNE  em_pc
        ADDI R1, R0, 13
em_pc:  STV  R1, LASTCH, R2
        CALL putc
em_skip:
        MOV  R1, R0
em_ret: POP  R7
        RET

fs_rd:  PUSH R7
        PUSH R4
        PUSH R5
        STV  R0, ODD, R1
        STV  R0, FS_CNT, R1
        STV  R0, LASTCH, R1
        CP32 REM, FS_SIZE
        CP32 CLU, FS_CL
        LI   R1, REM
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  rd_done            ; fichier vide
        LDV  R1, FS_CL
        LLI  R2, 2
        CMP  R1, R2
        BGEU rd_cl
        LI   R2, FS_CL
        LW   R2, 1(R2)
        TST  R2
        BEQ  rd_corr            ; cluster 0 ou 1 avec des données : FAT incohérente
rd_cl:  STV  R0, SECI, R1
rd_sec: LDV  R1, SECI
        LDV  R2, FS_SPC
        CMP  R1, R2
        BGEU rd_nx
        CALL clu2lba
        LDV  R2, SECI
        LI   R1, LBA
        CALL m32addk
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  rd_ret
        LI   R1, REM            ; n = min(512, REM) octets dans ce secteur
        LW   R2, 1(R1)
        LW   R5, 0(R1)
        LI   R3, 512
        TST  R2
        BNE  rd_full
        CMP  R5, R3
        BLTU rd_n
rd_full:
        MOV  R5, R3
rd_n:   LI   R1, REM
        MOV  R2, R5
        CALL m32subk
        MOV  R4, R0
rd_by:  CMP  R4, R5
        BGEU rd_sd
        LLI  R2, 1
        SRL  R1, R4, R2
        LI   R3, SECBUF
        ADD  R1, R1, R3
        LW   R1, 0(R1)
        ADDI R2, R0, 1
        AND  R2, R4, R2
        BNE  rd_lo
        LLI  R2, 8
        SRL  R1, R1, R2
rd_lo:  LLI  R2, 0xFF
        AND  R1, R1, R2
        CALL emit
        TST  R1
        BNE  rd_ret
        ADDI R4, R4, 1
        J    rd_by
rd_sd:  LDV  R1, SECI
        ADDI R1, R1, 1
        STV  R1, SECI, R2
        LI   R1, REM
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BNE  rd_sec
        J    rd_done
rd_nx:  CALL fat_get            ; cluster suivant de la chaîne
        TST  R1
        BNE  rd_ret
        CALL nxt_end
        TST  R1
        BNE  rd_corr
        CP32 CLU, NXT
        J    rd_cl
rd_corr:
        LI   R1, E_CORR
        J    rd_ret
rd_done:
        MOV  R1, R0
        LDV  R2, FS_MODE
        TST  R2
        BNE  rd_ret
        LDV  R2, ODD            ; mode « 2 octets par mot » : dernier octet seul → complété par 0
        TST  R2
        BEQ  rd_ret
        LDV  R1, HOLD
        STV  R0, ODD, R2
        CALL put_out
rd_ret: POP  R5
        POP  R4
        POP  R7
        RET

; =============================================================================
;  6b. Écriture : allocation de clusters, création / remplacement / suppression de fichiers
; =============================================================================
; alloc_one : trouve un cluster libre, le marque « fin de chaîne » → CLU = ce cluster ; R1 = 0 / E_FULLC / code
alloc_one:
        PUSH R7
        STV  R0, AWRAP, R1
        CP32 CLU, FS_HINT
ao_lp:  LI   R1, CLU
        LI   R2, FS_MAXCL
        CALL m32cmp
        ADDI R1, R1, 1          ; 0xFFFF (CLU < MAXCL) → 0
        BEQ  ao_ok
        LDV  R1, AWRAP
        TST  R1
        BNE  ao_full            ; déjà fait un tour complet
        ADDI R1, R0, 1
        STV  R1, AWRAP, R2
        CLR32 CLU
        ADDK CLU, 2             ; repart du cluster 2
        J    ao_lp
ao_ok:  CALL fat_get
        TST  R1
        BNE  ao_ret
        LI   R1, NXT
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  ao_got             ; entrée = 0 : libre
        ADDK CLU, 1
        J    ao_lp
ao_got: LI   R1, NXT
        ADDI   R2, R0, -1
        SW   R2, 0(R1)
        LI   R2, 0x0FFF
        SW   R2, 1(R1)
        CALL fat_set            ; fin de chaîne
        TST  R1
        BNE  ao_ret
        CP32 FS_HINT, CLU
        ADDK FS_HINT, 1
        MOV  R1, R0
        J    ao_ret
ao_full:
        LI   R1, E_FULLC
ao_ret: POP  R7
        RET

; chain_free : libère toute la chaîne qui commence à CLU
chain_free:
        PUSH R7
cf_lp:  LI   R1, CLU
        LW   R2, 1(R1)
        LW   R1, 0(R1)
        TST  R2
        BNE  cf_go
        LLI  R3, 2
        CMP  R1, R3
        BLTU cf_ok
cf_go:  CALL fat_get
        TST  R1
        BNE  cf_ret
        CP32 T2, NXT
        CLR32 NXT
        CALL fat_set            ; libère le cluster
        TST  R1
        BNE  cf_ret
        CP32 NXT, T2
        CALL nxt_end
        TST  R1
        BNE  cf_ok
        CP32 CLU, T2
        J    cf_lp
cf_ok:  MOV  R1, R0
cf_ret: POP  R7
        RET

; fill_sec : remplit SECBUF avec les (au plus 512) octets suivants de la source (FS_SRC, FS_MODE), complète par des 0
fill_sec:
        PUSH R7
        PUSH R4
        PUSH R5
        LI   R1, REM
        LW   R2, 1(R1)
        LW   R5, 0(R1)
        LI   R3, 512
        TST  R2
        BNE  fl_f
        CMP  R5, R3
        BLTU fl_n
fl_f:   MOV  R5, R3
fl_n:   LI   R1, REM
        MOV  R2, R5
        CALL m32subk
        MOV  R4, R0
fl_w:   ADD  R1, R4, R4
        CMP  R1, R5
        BGEU fl_z               ; plus de données : zéros
fl_c:   LDV  R2, FS_SRC         ; un mot = un caractère
        LW   R3, 0(R2)
        ADDI R2, R2, 1
        LLI  R1, 8
        SLL  R3, R3, R1
        ADD  R1, R4, R4
        ADDI R1, R1, 1
        CMP  R1, R5
        BGEU fl_c1
        LW   R1, 0(R2)
        ADDI R2, R2, 1
        OR   R3, R3, R1
fl_c1:  STV  R2, FS_SRC, R1
fl_st:  LI   R1, SECBUF
        ADD  R1, R1, R4
        SW   R3, 0(R1)
        J    fl_nx
fl_z:   LI   R1, SECBUF
        ADD  R1, R1, R4
        SW   R0, 0(R1)
fl_nx:  ADDI R4, R4, 1
        LI   R1, 256
        CMP  R4, R1
        BNE  fl_w
        POP  R5
        POP  R4
        POP  R7
        MOV  R1, R0
        RET

; fsi_inv : la 1re modification après le montage rend « inconnus » le nombre de clusters libres et le
; prochain cluster libre du secteur FSInfo (0xFFFFFFFF), pour que le Mac / Linux ne se fient pas à des valeurs périmées.
fsi_inv:
        PUSH R7
        LDV  R1, FS_DIRTY
        TST  R1
        BNE  fi_ok
        LI   R1, FS_FSI
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  fi_ok              ; pas de secteur FSInfo
        CP32 LBA, FS_FSI
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  fi_ret
        LI   R2, SECBUF
        LW   R1, 0(R2)
        LI   R3, 0x5252         ; « RR »
        CMP  R1, R3
        BNE  fi_mk
        LW   R1, 1(R2)
        LI   R3, 0x6141         ; « aA »
        CMP  R1, R3
        BNE  fi_mk
        LI   R2, SECBUF+244     ; octets 488..495 : nombre de clusters libres, prochain cluster libre
        ADDI   R3, R0, -1
        SW   R3, 0(R2)
        SW   R3, 1(R2)
        SW   R3, 2(R2)
        SW   R3, 3(R2)
        LI   R2, SECBUF
        CALL lba_wr
        TST  R1
        BNE  fi_ret
fi_mk:  ADDI R1, R0, 1
        STV  R1, FS_DIRTY, R2
fi_ok:  MOV  R1, R0
fi_ret: POP  R7
        RET

; fs_wr : crée ou remplace le fichier FS_N avec FS_LEN octets pris à FS_SRC (FS_MODE 0 ou 1) → R1 = 0 / code
fs_wr:  PUSH R7
        PUSH R4
        PUSH R5
        CALL fs_ens
        TST  R1
        BNE  fw_ret
        CALL fsi_inv
        TST  R1
        BNE  fw_ret
        CALL fs_find
        TST  R1
        BEQ  fw_ex
        LI   R2, E_NOTF
        CMP  R1, R2
        BNE  fw_ret
        CALL fs_slot
        TST  R1
        BNE  fw_ret
        CLR32 W_OCL
        ADDI R1, R0, 1
        STV  R1, W_NEW, R2
        J    fw_go
fw_ex:  LDV  R1, FS_ATTR
        LLI  R2, 0x10
        AND  R1, R1, R2
        BEQ  fw_e2
        LI   R1, E_ISDIR
        J    fw_ret
fw_e2:  CP32 W_OCL, FS_CL
        STV  R0, W_NEW, R2
fw_go:  CP32 W_DLBA, DLBA
        LDV  R1, DOFF
        STV  R1, W_DOFF, R2
        CLR32 W_FC
        CLR32 PREV
        CP32 REM, FS_LEN
fw_cl:  LI   R1, REM
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  fw_ent             ; tout est écrit
        CALL alloc_one
        TST  R1
        BNE  fw_fail
        LI   R1, PREV
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BNE  fw_lk
        CP32 W_FC, CLU          ; premier cluster
        J    fw_fl
fw_lk:  CP32 T1, CLU
        CP32 CLU, PREV
        CP32 NXT, T1
        CALL fat_set            ; ancien dernier cluster → nouveau
        TST  R1
        BNE  fw_fail
        CP32 CLU, T1
fw_fl:  CP32 PREV, CLU
        STV  R0, SECI, R1
fw_sc:  LDV  R1, SECI
        LDV  R2, FS_SPC
        CMP  R1, R2
        BGEU fw_cl
        LI   R1, REM
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  fw_cl              ; plus de données : on n'écrit pas le reste du cluster
        CALL fill_sec
        CALL clu2lba
        LDV  R2, SECI
        LI   R1, LBA
        CALL m32addk
        LI   R2, SECBUF
        CALL lba_wr
        TST  R1
        BNE  fw_fail
        LDV  R1, SECI
        ADDI R1, R1, 1
        STV  R1, SECI, R2
        J    fw_sc
; (fw_ent est aussi l'entrée de la FERMETURE d'un flux d'écriture, op 10 de l'extension : elle y saute après avoir
;  empilé R7, R4, R5 comme fs_wr. Ne pas renommer ni changer ce qu'elle attend : W_DLBA, W_DOFF, W_NEW, W_FC, W_OCL, FS_LEN, FS_N.)
fw_ent: CP32 LBA, W_DLBA        ; met à jour l'entrée de répertoire
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  fw_ret
        LDV  R4, W_DOFF
        LI   R1, SECBUF
        ADD  R4, R4, R1         ; R4 = adresse de l'entrée
        LDV  R1, W_NEW
        TST  R1
        BEQ  we_up
        MOV  R5, R0             ; nouvelle entrée : nom, attribut « archive », le reste à 0
we_nm:  LI   R1, FS_N
        ADD  R1, R1, R5
        LW   R1, 0(R1)
        ADD  R2, R4, R5
        SW   R1, 0(R2)
        ADDI R5, R5, 1
        ADDI R2, R0, 5
        CMP  R5, R2
        BNE  we_nm
        LI   R1, FS_N
        LW   R1, 5(R1)
        LI   R2, 0xFF00
        AND  R1, R1, R2
        LLI  R2, 0x20
        OR   R1, R1, R2         ; octet bas : attribut 0x20 (archive)
        SW   R1, 5(R4)
we_z:   ADDI R5, R0, 6
we_zl:  ADD  R2, R4, R5
        SW   R0, 0(R2)
        ADDI R5, R5, 1
        ADDI R2, R0, 16
        CMP  R5, R2
        BNE  we_zl
we_up:  LI   R1, 0x835D         ; date 2026-12-03 (constante)
        SW   R1, 8(R4)
        SW   R1, 9(R4)
        SW   R1, 12(R4)
        LI   R5, W_FC
        LW   R1, 1(R5)
        CALL swap16
        SW   R1, 10(R4)
        LW   R1, 0(R5)
        CALL swap16
        SW   R1, 13(R4)
        LI   R5, FS_LEN
        LW   R1, 0(R5)
        CALL swap16
        SW   R1, 14(R4)
        LW   R1, 1(R5)
        CALL swap16
        SW   R1, 15(R4)
        CP32 LBA, W_DLBA
        LI   R2, SECBUF
        CALL lba_wr
        TST  R1
        BNE  fw_ret
        CP32 CLU, W_OCL         ; l'ancien contenu n'est libéré qu'une fois le nouveau en place
        CALL chain_free
        J    fw_ret
fw_fail:
        PUSH R1                 ; échec : libère ce qui vient d'être alloué, l'ancien fichier est intact
        CP32 CLU, W_FC
        CALL chain_free
        POP  R1
fw_ret: POP  R5
        POP  R4
        POP  R7
        RET

; fs_del : supprime le fichier FS_N → R1 = 0 / code
fs_del: PUSH R7
        CALL fs_ens
        TST  R1
        BNE  fd_ret
        CALL fsi_inv
        TST  R1
        BNE  fd_ret
        CALL fs_find
        TST  R1
        BNE  fd_ret
        LDV  R1, FS_ATTR
        LLI  R2, 0x10
        AND  R1, R1, R2
        BEQ  fd_ok
        LI   R1, E_ISDIR
        J    fd_ret
fd_ok:  CP32 LBA, DLBA
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  fd_ret
        LDV  R2, DOFF
        LI   R3, SECBUF
        ADD  R2, R2, R3
        LW   R1, 0(R2)
        LLI  R3, 0xFF
        AND  R1, R1, R3
        LI   R3, 0xE500
        OR   R1, R1, R3         ; 1er octet du nom = E5 : entrée supprimée
        SW   R1, 0(R2)
        CP32 LBA, DLBA
        LI   R2, SECBUF
        CALL lba_wr
        TST  R1
        BNE  fd_ret
        CP32 CLU, FS_CL
        CALL chain_free
fd_ret: POP  R7
        RET

; =============================================================================
;  7. Affichage décimal (32 bits)
; =============================================================================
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

; =============================================================================
;  8. Commandes du moniteur : FS, LS, CAT
; =============================================================================
; fs_rep : R1 = 0 → « OK » ; < 0x1000 → erreur de carte ; sinon message du système de fichiers.
fs_rep: TST  R1
        BNE  fr_e
        LI   R1, msg_ok
        CALL puts
        JAL  main
fr_e:   MOV  R4, R1
        LI   R2, 0x1000
        CMP  R1, R2
        BGEU fr_fs
        JAL  sd_rep
fr_fs:  SUB  R1, R1, R2         ; 1..8
        BEQ  fr_unk
        ADDI R2, R0, 9
        CMP  R1, R2
        BGEU fr_unk
        LI   R2, fs_msgs
        ADD  R2, R2, R1
        LW   R1, -1(R2)
        CALL fp_putsp
        JAL  main
fr_unk: MOV  R1, R4             ; code inconnu : affiché comme les erreurs de carte
        JAL  sd_rep

cmd_fs: STV  R0, FS_OK, R2      ; force un nouveau montage : « OK » ou la raison de l'échec
        CALL fs_mount
        J    fs_rep

cmd_ls: CALL fs_ens
        TST  R1
        BNE  fs_rep
        CALL dir_open
ls_lp:  CALL dir_next
        TST  R1
        BEQ  ls_ent
        LI   R2, E_END
        CMP  R1, R2
        BNE  fs_rep
        JAL  main               ; fin du répertoire
ls_ent: CALL de_kind
        TST  R1
        BNE  ls_k
        JAL  main               ; 0 : plus rien après
ls_k:   ADDI R2, R1, -3
        BEQ  ls_ok
        ADDI R2, R1, -4
        BNE  ls_lp
ls_ok:  MOV  R4, R0             ; colonne
        MOV  R5, R0             ; n° d'octet du nom
ls_nm:  MOV  R1, R5
        CALL de_byte
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  ls_nx
        CALL putc
        ADDI R4, R4, 1
ls_nx:  ADDI R5, R5, 1
        ADDI R2, R0, 8
        CMP  R5, R2
        BNE  ls_nm
        LLI  R1, 8
        CALL de_byte
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  ls_pad             ; pas d'extension
        LLI  R1, 0x2E
        CALL putc
        ADDI R4, R4, 1
        LLI  R5, 8
ls_e:   MOV  R1, R5
        CALL de_byte
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  ls_pad
        CALL putc
        ADDI R4, R4, 1
        ADDI R5, R5, 1
        ADDI R2, R0, 11
        CMP  R5, R2
        BNE  ls_e
ls_pad: LLI  R1, 0x20
        CALL putc
        ADDI R4, R4, 1
        LLI  R2, 14
        CMP  R4, R2
        BLTU ls_pad
        CALL de_kind
        ADDI R2, R1, -4
        BEQ  ls_dir
        LLI  R1, 14
        CALL de_word
        CALL swap16
        LI   R2, T2
        SW   R1, 0(R2)
        LLI  R1, 15
        CALL de_word
        CALL swap16
        LI   R2, T2
        SW   R1, 1(R2)
        LI   R1, T2
        CALL pd32
        J    ls_cr
ls_dir: LI   R1, msg_dir
        CALL puts
ls_cr:  LLI  R1, 13
        CALL putc
        J    ls_lp

; nm_find : R4 = ligne après la commande → analyse le nom, monte, cherche le fichier → R1 = 0 / code
nm_find:
        PUSH R7
        MOV  R1, R4
        CALL fs_pname
        TST  R1
        BNE  nf_ret
        MOV  R4, R2             ; reste de la ligne (arguments éventuels)
        CALL fs_ens
        TST  R1
        BNE  nf_ret
        CALL fs_find
nf_ret: POP  R7
        RET

cmd_cat:
        CALL nm_find
        TST  R1
        BNE  fs_rep
        LDV  R1, FS_ATTR
        LLI  R2, 0x10
        AND  R1, R1, R2
        BEQ  ct_f
        LI   R1, E_ISDIR
        J    fs_rep
ct_f:   LLI  R1, 2
        STV  R1, FS_MODE, R2
        STV  R0, FS_LIMIT, R2
        CALL fs_rd
        TST  R1
        BNE  fs_rep
        LDV  R1, LASTCH
        TST  R1
        BEQ  ct_e               ; fichier vide
        LLI  R2, 13
        CMP  R1, R2
        BEQ  ct_e               ; déjà à la ligne
        LLI  R1, 13
        CALL putc
ct_e:   JAL  main

fs_rl:  JAL  fs_rep
ld_err: LI   R1, msg_err
        CALL fp_puts
        JAL  fp_main

cmd_rm: MOV  R1, R4
        CALL fs_pname
        TST  R1
        BNE  fs_rl
        CALL fs_del
        JAL  fs_rep

; RUN nom : charge un programme .IMX (1er mot = adresse de chargement, puis les mots) et l'exécute (retour par RET)
cmd_run:
        CALL nm_find
        TST  R1
        BNE  fs_rl
        LI   R1, FS_N
        LW   R2, 4(R1)          ; l'extension doit être « IMX »
        LI   R3, 0x494D
        CMP  R2, R3
        BNE  ld_err
        LLI  R1, 1
        STV  R1, FS_HDR, R2
        LI   R1, 0x7C00
        STV  R1, FS_LIMIT, R2
        STV  R0, FS_MODE, R2
        CALL fs_rd
        TST  R1
        BNE  fs_rl
        LDV  R3, FS_ENTRY
        JALR R7, R3, 0
        JAL  fp_main

; ---- API pour les programmes (jump table 0x15) : R1 = opération, R5 détruit ----
;   6 à 10 : lecture et écriture EN FLUX, dans l'extension 0x9000 (outils/monitor_ext.asm, rapport 08 M6).
;   0 monter ; 1 nom (R2 = chaîne, 1 caractère par mot) ; 2 taille → R2 = octets (poids faible), R3 = poids fort ;
;   3 lire  (R2 = destination, R3 = mode 0/1, R4 = adresse haute exclusive) → R2 = mots écrits ;
;   4 écrire (R2 = source, R3 = mode 0/1, R4 = nombre d'octets) ; 5 supprimer. Résultat R1 = 0 ou code d'erreur.
fs_api: PUSH R7
        TST  R1
        BNE  ap_1
        CALL fs_ens
        J    ap_ret
ap_1:   ADDI R5, R1, -1
        BNE  ap_2
        MOV  R1, R2
        CALL fs_pname
        J    ap_ret
ap_2:   ADDI R5, R1, -2
        BNE  ap_3
        CALL fs_ens
        TST  R1
        BNE  ap_ret
        CALL fs_find
        TST  R1
        BNE  ap_ret
        LI   R3, FS_SIZE
        LW   R2, 0(R3)
        LW   R3, 1(R3)
        J    ap_ret
ap_3:   ADDI R5, R1, -3
        BNE  ap_4
        STV  R2, FS_SRC, R5
        STV  R3, FS_MODE, R5
        STV  R4, FS_LIMIT, R5
        STV  R0, FS_HDR, R5
        CALL fs_ens
        TST  R1
        BNE  ap_ret
        CALL fs_find
        TST  R1
        BNE  ap_ret
        CALL fs_rd
        LDV  R2, FS_CNT
        J    ap_ret
ap_4:   ADDI R5, R1, -4
        BNE  ap_5
        STV  R2, FS_SRC, R5
        STV  R3, FS_MODE, R5
        LI   R5, FS_LEN
        SW   R4, 0(R5)
        SW   R0, 1(R5)
        CALL fs_wr
        J    ap_ret
ap_5:   ADDI R5, R1, -5
        BNE  ap_bad
        CALL fs_del
        J    ap_ret
ap_bad: LI   R5, EXT_API        ; opérations 6 à 10 (flux) : extension 0x9000 ; R1 et R2-R4 sont intacts ; code inconnu → E_NAME
        JALR R7, R5, 0
ap_ret: POP  R7
        RET

; ---- messages ----
msg_dir:   .string "<DIR>"
fs_m1: .string "pas de FAT32\r"
fs_m2: .string "introuvable\r"
fs_m3: .string "nom 8.3 invalide\r"
fs_m4: .string "répertoire plein\r"
fs_m5: .string "carte pleine\r"
fs_m6: .string "trop grand\r"
fs_m7: .string "FAT corrompue\r"
fs_m8: .string "dossier\r"
fs_msgs: .word fs_m1, fs_m2, fs_m3, fs_m4, fs_m5, fs_m6, fs_m7, fs_m8

; ---- commandes à plusieurs lettres : nom (0 final) puis adresse du gestionnaire ----
; wc_try : R1 = 1re lettre, R4 = début de la ligne. Si la ligne commence par un de ces mots (suivi d'un
; espace ou de la fin), saute au gestionnaire avec R4 = reste de la ligne. Sinon revient (R1, R4 intacts).
wc_try: PUSH R7
        PUSH R1
        LI   R5, wc_tab
wt_ent: LW   R1, 0(R5)
        TST  R1
        BEQ  wt_none            ; fin de la table
        MOV  R2, R4
wt_cmp: LW   R3, 0(R2)
        LLI  R1, 0x61
        CMP  R3, R1
        BLTU wt_u
        LLI  R1, 0x7B
        CMP  R3, R1
        BGEU wt_u
        ADDI R3, R3, -32
wt_u:   LW   R1, 0(R5)
        TST  R1
        BEQ  wt_term
        CMP  R1, R3
        BNE  wt_skip
        ADDI R5, R5, 1
        ADDI R2, R2, 1
        J    wt_cmp
wt_term:
        TST  R3
        BEQ  wt_hit
        LLI  R1, 0x20
        CMP  R3, R1
        BEQ  wt_hit
wt_skip:
        LW   R1, 0(R5)          ; avance jusqu'au 0 final du nom
        ADDI R5, R5, 1
        TST  R1
        BNE  wt_skip
        ADDI R5, R5, 1          ; saute l'adresse du gestionnaire
        J    wt_ent
wt_hit: LW   R3, 1(R5)
        MOV  R4, R2
        JALR R0, R3, 0
wt_none:
        POP  R1
        POP  R7
        RET

wc_tab: .string "FS"
        .word cmd_fs
        .string "LS"
        .word cmd_ls
        .string "CAT"
        .word cmd_cat
        .string "RM"
        .word cmd_rm
        .string "RUN"
        .word cmd_run
        .string "BK"
        .word EXT_BK
        .string "MT"
        .word EXT_MT
        .string "GIF"
        .word EXT_GIF
        .word 0

; ---- sauts vers le début du moniteur (trop loin pour un CALL/JAL direct) ----
fp_putc: LLI R2, 0x10           ; table de saut : putc
        JALR R0, R2, 0
fp_puts: LLI R2, 0x12
        JALR R0, R2, 0
fp_getc: LLI R2, 0x11           ; table de saut : getc
        JALR R0, R2, 0
fp_putsp: LI  R2, putsp
        JALR R0, R2, 0
fp_main: LI   R2, main
        JALR R0, R2, 0
fp_parse: LI  R2, parse_hex
        JALR R0, R2, 0

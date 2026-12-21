; =============================================================================
;  Ecriture d'un fichier sur la CLE USB, en flux (etape 8, rapport 15 §20).
;  Adapte de l'extension du moniteur (outils/monitor_ext.asm, ops 8 a 10 de l'API fichiers, validees sur la carte SD par fsck.fat) :
;  memes routines, appliquees au code FAT32 de la cle (alloc_one, fat_set, fw_ent... d'outils/fs_fragment.asm, variables relogees)
;  et au pilote lba_wr (WRITE(10) par la carte E/S). Differences : un fichier qui existe deja n'est jamais remplace (E_EXIST) ;
;  kw_wabort libere ce qui a ete alloue si la copie echoue (le dossier n'est ecrit qu'a la fermeture : jamais d'entree a moitie finie).
;    kw_wopen   nom deja dans FS_N                                 -> R1
;    kw_wapp    R2 = source, R3 = mode (0 : 2 octets par mot, octet haut d'abord), R4 = nombre d'OCTETS -> R1
;    kw_wclose  ecrit la taille et le 1er cluster dans le dossier -> R1
;    kw_wabort  abandon : libere ce qui a ete alloue -> R1 = 0 / code si la liberation a echoue
;    kw_wcheck  apres l'echec de kw_wclose : relit le dossier sur la cle pour savoir si l'entree y est (rapport 15 §20)
;  REGLE DE SECURITE : on ne libere JAMAIS un cluster tant qu'on n'a pas PROUVE que l'entree de dossier qui le designerait n'existe pas
;  (une erreur rendue par la cle n'est pas une preuve : elle a pu ecrire le secteur quand meme). Apres une erreur, les tampons FAT sont
;  invalides (kw_inv) : on relit le support, pas le cache, qui contient peut-etre une ecriture qui n'a pas eu lieu.
; =============================================================================
.equ E_STATE,  0x1009         ; flux d'ecriture non ouvert
.equ E_EXIST,  0x100A         ; le fichier existe deja sur la cle
.equ KW_WON,   0x2E90         ; 1 = flux d'ecriture ouvert
.equ KW_WN,    0x2E91         ; (6) copie du nom du fichier en cours d'ecriture
.equ KW_SRC,   0x2E97
.equ KW_SMODE, 0x2E98
.equ KW_SODD,  0x2E99
.equ KW_N,     0x2E9A         ; octets restant a ajouter
.equ KW_C,     0x2E9B         ; octets de ce tour (au plus un secteur)
.equ KW_BO,    0x2E9C         ; position dans le secteur (taille actuelle modulo 512)
.equ KW_POS,   0x2E9D         ; numero du secteur dans le cluster courant
.equ KW_NEW,   0x2E9F         ; (2) cluster qui vient d'etre alloue par kw_wnew (a liberer si son lien dans la chaine echoue) ; U_LW = 0x2E9E (usb_drv.asm)
.equ KW_LK,    0x2EA1         ; 1 = kw_wnew n'a pas pu remettre libre un cluster qu'il avait pris (cluster peut-etre perdu : kw_wabort le signale)

; ---- kw_wopen : cree le fichier FS_N sur la CLE, en ecriture (flux). Un fichier existant n'est JAMAIS remplace : E_EXIST ----
kw_wopen:
        PUSH R7
        PUSH R4
        PUSH R5
        STV  R0, KW_WON, R2
        CALL fs_ens
        TST  R1
        BNE  kw_wo_r
        CALL fs_find              ; d'abord on regarde si le nom existe : un refus n'ecrit RIEN sur la cle (pas meme le FSInfo)
        TST  R1
        BNE  kw_wo_nf
        LI   R1, E_EXIST          ; le nom existe deja (fichier ou dossier) : on ne touche a rien
        J    kw_wo_r
kw_wo_nf:
        LI   R2, E_NOTF
        CMP  R1, R2
        BNE  kw_wo_r
        CALL fs_slot              ; nouveau fichier : une entree libre (E_FULLD si la racine est pleine)
        TST  R1
        BNE  kw_wo_r
        CALL fsi_inv              ; FSInfo -> « inconnu » (0xFFFFFFFF), une seule fois par montage ; premiere ecriture sur la cle
        TST  R1
        BNE  kw_wo_r
        CLR32 W_OCL
        LLI  R1, 1
        STV  R1, W_NEW, R2
        CP32 W_DLBA, DLBA
        LDV  R1, DOFF
        STV  R1, W_DOFF, R2
        CLR32 W_FC
        CLR32 PREV
        CLR32 FS_LEN
        STV  R0, KW_LK, R2
        MOV  R4, R0               ; copie du nom FS_N -> KW_WN (6 mots)
kw_wo_n: LI   R1, FS_N
        ADD  R1, R1, R4
        LW   R2, 0(R1)
        LI   R1, KW_WN
        ADD  R1, R1, R4
        SW   R2, 0(R1)
        ADDI R4, R4, 1
        LLI  R2, 6
        CMP  R4, R2
        BNE  kw_wo_n
        LLI  R1, 1
        STV  R1, KW_WON, R2
        MOV  R1, R0
kw_wo_r: POP  R5
        POP  R4
        POP  R7
        RET

; ---- op 9 : ajouter à la fin (R2 = source, R3 = mode, R4 = nombre d'octets) → R1 ----
kw_wapp: PUSH R7
        PUSH R4
        PUSH R5
        LDV  R5, KW_WON
        TST  R5
        BEQ  kw_wa_st
        STV  R2, KW_SRC, R5
        STV  R3, KW_SMODE, R5
        STV  R0, KW_SODD, R5
        STV  R4, KW_N, R5
kw_wa_lp:
        LDV  R1, KW_N
        TST  R1
        BEQ  kw_wa_ok
        CALL kw_wpos             ; KW_BO = taille mod 512, KW_POS = secteur dans le cluster
        LDV  R1, KW_BO
        TST  R1
        BNE  kw_wa_rm
        LDV  R1, KW_POS          ; début de secteur ; début de cluster aussi ?
        TST  R1
        BNE  kw_wa_nn
        CALL kw_wnew             ; oui : cluster neuf, relié à la chaîne
        TST  R1
        BNE  kw_wa_r
kw_wa_nn:
        CALL kw_wchunk
        LDV  R1, KW_C
        LI   R2, 512
        CMP  R1, R2
        BEQ  kw_wa_fl            ; secteur entier : rien à effacer d'avance
        CALL kw_zero
        J    kw_wa_fl
kw_wa_rm:                        ; fin d'un secteur déjà commencé : on le relit pour le compléter
        CALL kw_wchunk
        CALL kw_wlba
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  kw_wa_r
kw_wa_fl:
        CALL kw_wfill
        CALL kw_wlba
        LI   R2, SECBUF
        CALL lba_wr
        TST  R1
        BNE  kw_wa_r
        LI   R1, FS_LEN         ; taille += KW_C
        LDV  R2, KW_C
        CALL m32addk
        LDV  R1, KW_N
        LDV  R2, KW_C
        SUB  R1, R1, R2
        STV  R1, KW_N, R2
        J    kw_wa_lp
kw_wa_ok:
        MOV  R1, R0
        J    kw_wa_r
kw_wa_st:
        LI   R1, E_STATE
kw_wa_r: POP  R5
        POP  R4
        POP  R7
        RET

; kw_wpos : KW_BO = FS_LEN mod 512 ; KW_POS = (FS_LEN / 512) mod (secteurs par cluster)   (feuille ; détruit R1-R3)
kw_wpos: LDV  R2, FS_LEN
        LI   R3, 511
        AND  R3, R2, R3
        STV  R3, KW_BO, R1
        LLI  R1, 9
        SRL  R2, R2, R1
        LDV  R1, FS_SPC
        ADDI R1, R1, -1
        AND  R2, R2, R1         ; (nombre de secteurs par cluster : puissance de 2, 128 au plus : tient dans le mot bas)
        STV  R2, KW_POS, R1
        RET

; kw_wchunk : KW_C = min(512 - KW_BO, KW_N)   (feuille ; détruit R1, R2)
kw_wchunk:
        LI   R2, 512
        LDV  R1, KW_BO
        SUB  R2, R2, R1
        LDV  R1, KW_N
        CMP  R1, R2
        BGEU kw_wc1
        MOV  R2, R1
kw_wc1:  STV  R2, KW_C, R1
        RET

; kw_wlba : LBA = secteur (PREV, KW_POS)
kw_wlba: PUSH R7
        CP32 CLU, PREV
        CALL clu2lba
        LDV  R2, KW_POS
        LI   R1, LBA
        CALL m32addk
        POP  R7
        RET

; kw_zero : met SECBUF à 0 (feuille ; détruit R1, R2)
kw_zero: LI   R1, SECBUF
        LI   R2, SECBUF+256
kw_zr_l: SW   R0, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  kw_zr_l
        RET

; kw_wnew : alloue un cluster et le relie à la fin de la chaîne → PREV = ce cluster ; 1er cluster : W_FC
;   En cas d'echec, kw_wnew libere LUI-MEME le cluster qu'il vient de prendre s'il n'est pas (ou pas sur d'etre) dans la chaine W_FC :
;   kw_wabort ne libere que la chaine. alloc_one a pu ecrire UNE seule des deux copies de la FAT (cluster marque « fin de chaine » dans l'une) ;
;   le lien ancien dernier cluster -> neuf a pu manquer. Liberer un cluster que l'on a pris est toujours sur : il etait libre avant.
kw_wnew: PUSH R7
        CALL alloc_one          ; CLU = cluster neuf, déjà marqué « fin de chaîne »
        TST  R1
        BNE  kw_wn_af
        CP32 KW_NEW, CLU
        LI   R1, PREV
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BNE  kw_wn_lk
        CP32 W_FC, CLU          ; premier cluster du fichier
        J    kw_wn_set
kw_wn_lk:
        CP32 T1, CLU            ; l'ancien dernier cluster pointe vers le neuf
        CP32 CLU, PREV
        CP32 NXT, T1
        CALL fat_set
        TST  R1
        BNE  kw_wn_lf
        CP32 CLU, T1
kw_wn_set:
        CP32 PREV, CLU
        MOV  R1, R0
        J    kw_wn_r
kw_wn_lf:                       ; le lien a echoue : le cluster neuf n'est dans aucune chaine connue de W_FC : on le libere ici
        PUSH R1
        CP32 CLU, KW_NEW
        CALL kw_wfree1
        POP  R1
        J    kw_wn_r
kw_wn_af:                       ; alloc_one a echoue
        LI   R2, E_FULLC
        CMP  R1, R2
        BEQ  kw_wn_r            ; plus de cluster libre : rien n'a ete marque
        LDV  R2, U_LW
        TST  R2
        BEQ  kw_wn_r            ; c'est une LECTURE qui a echoue : rien n'a ete ecrit, on ne sait rien de CLU : on n'y touche pas
        PUSH R1                 ; c'est l'ECRITURE de la marque « fin de chaine » : CLU, lu libre juste avant, est a nous : on le remet libre
        CALL kw_wfree1
        POP  R1
kw_wn_r: POP  R7
        RET

; kw_inv : invalide le tampon FAT (FC_LBA = FFFFFFFF) : la FAT sera relue sur la cle (feuille ; détruit R1, R2)
kw_inv: LI   R1, FC_LBA
        ADDI R2, R0, -1
        SW   R2, 0(R1)
        SW   R2, 1(R1)
        RET

; kw_wfree1 : remet LIBRE (0 dans les deux FAT) le cluster CLU, FAT relue sur la cle ; si cela echoue : KW_LK = 1 (un cluster est peut-etre perdu)
kw_wfree1:
        PUSH R7
        CALL kw_inv
        CLR32 NXT
        CALL fat_set
        TST  R1
        BEQ  kw_wf1_r
        LLI  R1, 1              ; la liberation a echoue aussi : on s'en souvient pour que kw_wabort ne dise pas « tout est propre »
        STV  R1, KW_LK, R2
kw_wf1_r: POP  R7
        RET

; kw_wfill : met KW_C octets de la source dans SECBUF à partir de l'octet KW_BO
kw_wfill:
        PUSH R7
        PUSH R4
        PUSH R5
        LDV  R4, KW_BO
        LDV  R5, KW_C
        ADD  R5, R4, R5         ; R5 = indice de fin
        LLI  R1, 1
        AND  R1, R4, R1
        BEQ  kw_wf_lp
        LLI  R3, 1              ; on commence sur un octet bas : on vide cet octet bas (l'octet haut est déjà là)
        SRL  R3, R4, R3
        LI   R2, SECBUF
        ADD  R3, R3, R2
        LW   R1, 0(R3)
        LLI  R2, 8
        SRL  R1, R1, R2
        SLL  R1, R1, R2
        SW   R1, 0(R3)
kw_wf_lp:
        CMP  R4, R5
        BGEU kw_wf_r
        CALL kw_sbyte            ; R1 = octet suivant de la source
        LLI  R2, 1
        SRL  R3, R4, R2
        LI   R2, SECBUF
        ADD  R3, R3, R2         ; R3 = adresse du mot
        LLI  R2, 1
        AND  R2, R4, R2
        BNE  kw_wf_od
        LLI  R2, 8
        SLL  R1, R1, R2         ; indice pair : le mot devient (octet << 8)
        SW   R1, 0(R3)
        J    kw_wf_nx
kw_wf_od:
        LW   R2, 0(R3)          ; indice impair : l'octet bas, déjà à 0, reçoit l'octet
        OR   R1, R1, R2
        SW   R1, 0(R3)
kw_wf_nx:
        ADDI R4, R4, 1
        J    kw_wf_lp
kw_wf_r: POP  R5
        POP  R4
        POP  R7
        RET

; kw_sbyte : R1 = octet suivant de la source (KW_SRC, KW_SMODE, KW_SODD) (feuille ; détruit R2, R3)
kw_sbyte:
        LDV  R2, KW_SRC
        LW   R1, 0(R2)
        LDV  R3, KW_SMODE
        TST  R3
        BNE  kw_sb_c
        LDV  R3, KW_SODD
        TST  R3
        BNE  kw_sb_lo
        LLI  R3, 1              ; mode 0, 1er octet du mot : l'octet haut
        STV  R3, KW_SODD, R2
        LLI  R2, 8
        SRL  R1, R1, R2
        RET
kw_sb_lo:
        STV  R0, KW_SODD, R3     ; mode 0, 2e octet : l'octet bas, puis mot suivant
kw_sb_c: ADDI R2, R2, 1
        STV  R2, KW_SRC, R3
        LLI  R2, 0xFF
        AND  R1, R1, R2
        RET

; ---- op 10 : fermer ----
kw_wclose:
        PUSH R7
        PUSH R4
        PUSH R5                 ; même état de pile que fs_wr quand il arrive à fw_ent
        LDV  R1, KW_WON
        TST  R1
        BEQ  kw_wcl_st
        STV  R0, KW_WON, R1
        MOV  R4, R0             ; le nom du fichier en cours d'écriture revient dans FS_N (un op 1 a pu le changer)
kw_wcl_n:
        LI   R1, KW_WN
        ADD  R1, R1, R4
        LW   R2, 0(R1)
        LI   R1, FS_N
        ADD  R1, R1, R4
        SW   R2, 0(R1)
        ADDI R4, R4, 1
        LLI  R2, 6
        CMP  R4, R2
        BNE  kw_wcl_n
        LI   R3, fw_ent         ; la fin de fs_wr : met a jour le dossier (nom, taille, 1er cluster) et rend R1 (fw_ret depile R5, R4, R7)
        JALR R0, R3, 0
kw_wcl_st:
        LI   R1, E_STATE
        POP  R5
        POP  R4
        POP  R7
        RET
; ---- kw_wabort : abandonne le flux d'ecriture : libere les clusters deja alloues -> R1 = 0 / code si la liberation a echoue (clusters peut-etre perdus) ;
;      l'entree de dossier n'est PAS ecrite (elle ne l'est qu'a la fermeture) : on peut donc liberer sans risque (R1, R2, R3 detruits) ----
kw_wabort:
        PUSH R7
        LDV  R1, KW_WON
        TST  R1
        BEQ  kw_wab_r           ; flux deja ferme : R1 = 0
        STV  R0, KW_WON, R1
        CALL kw_inv             ; la chaine est relue sur la cle : le tampon FAT peut contenir une ecriture qui a echoue
        CP32 CLU, W_FC
        CALL chain_free
        TST  R1
        BNE  kw_wab_r
        LDV  R1, KW_LK          ; chaine liberee : reste-t-il un cluster pris par kw_wnew et non rendu ?
kw_wab_r: POP  R7
        RET

; ---- kw_wcheck : kw_wclose a rendu une erreur. La cle a pu ECRIRE le secteur du dossier quand meme (delai depasse, CSW perdu...) : on le RELIT.
;      -> R1 = 0 : l'entree n'existe pas (PROUVE : l'emplacement est encore libre) et les clusters ont ete liberes
;         1 : l'entree est la et complete (nom, 1er cluster, taille) : RIEN n'est libere, le fichier est en place
;         2 : on ne sait pas (relecture impossible, ou l'emplacement contient autre chose) : RIEN n'est libere
;         3 : l'entree n'existe pas (prouve) mais la liberation des clusters a echoue : des clusters sont peut-etre perdus
;      (R1-R3 detruits, R4, R5 preserves) ----
kw_wcheck:
        PUSH R7
        PUSH R4
        PUSH R5
        CALL kw_inv             ; on relit le support, pas le cache
        CP32 LBA, W_DLBA
        LI   R2, SECBUF
        LI   R3, lba_rd         ; appel lointain (CALL ne porte que de +-2048 mots)
        JALR R7, R3, 0
        TST  R1
        BNE  kw_wk_u
        LDV  R4, W_DOFF
        LI   R1, SECBUF
        ADD  R4, R4, R1         ; R4 = adresse de l'entree
        LW   R1, 0(R4)
        LLI  R2, 8
        SRL  R1, R1, R2         ; 1er octet du nom
        TST  R1
        BEQ  kw_wk_f            ; 0x00 : emplacement libre (fin de repertoire)
        LLI  R2, 0xE5
        CMP  R1, R2
        BEQ  kw_wk_f            ; 0xE5 : entree effacee
        MOV  R5, R0             ; ce n'est pas libre : est-ce NOTRE entree ? (memes champs que fw_ent)
kw_wk_n: LI   R1, FS_N
        ADD  R1, R1, R5
        LW   R1, 0(R1)
        ADD  R2, R4, R5
        LW   R2, 0(R2)
        CMP  R1, R2
        BNE  kw_wk_u
        ADDI R5, R5, 1
        LLI  R2, 5
        CMP  R5, R2
        BNE  kw_wk_n
        LI   R1, FS_N           ; mot 5 : dernier caractere de l'extension + attribut 0x20
        LW   R1, 5(R1)
        LI   R2, 0xFF00
        AND  R1, R1, R2
        LLI  R2, 0x20
        OR   R1, R1, R2
        LW   R2, 5(R4)
        CMP  R1, R2
        BNE  kw_wk_u
        LI   R5, W_FC           ; 1er cluster (mots 10 et 13) et taille (mots 14 et 15), en petit-boutiste
        LW   R1, 1(R5)
        CALL swap16
        LW   R2, 10(R4)
        CMP  R1, R2
        BNE  kw_wk_u
        LW   R1, 0(R5)
        CALL swap16
        LW   R2, 13(R4)
        CMP  R1, R2
        BNE  kw_wk_u
        LI   R5, FS_LEN
        LW   R1, 0(R5)
        CALL swap16
        LW   R2, 14(R4)
        CMP  R1, R2
        BNE  kw_wk_u
        LW   R1, 1(R5)
        CALL swap16
        LW   R2, 15(R4)
        CMP  R1, R2
        BNE  kw_wk_u
        LLI  R1, 1              ; notre entree est complete
        J    kw_wk_r
kw_wk_u: LLI  R1, 2
        J    kw_wk_r
kw_wk_f: CP32 CLU, W_FC         ; entree absente, prouvee : on libere
        CALL chain_free
        TST  R1
        BEQ  kw_wk_r
        LLI  R1, 3
kw_wk_r: POP  R5
        POP  R4
        POP  R7
        RET

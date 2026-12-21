; =============================================================================
;  USB : LIRE UNE CLE USB (FAT32, racine, noms 8.3) ET COPIER SES FICHIERS SUR LA CARTE SD            (etape 7, rapport 15 §19)
;
;  FICHIER GENERE par outils/mk_usb.py a partir de outils/usb_main.asm (ce fichier-ci) et du code FAT32 du moniteur
;  (outils/fs_fragment.asm) : ne pas le modifier a la main.
;
;  Au prompt du moniteur (ROM du §21) :  ls /usb   |   cp /usb/A.EXT [/sd/B.EXT]   |   cp /sd/A.EXT [/usb/B.EXT]
;     la ROM charge USB.IMX depuis la carte SD ; il relit la ligne tapee (BUF, 0x0F10), fait la commande et rend la main.
;  Lancer a la main :  run usb.imx          (ou python3 outils/im1send.py exemples/usb.asm)
;  Le programme a alors sa propre ligne de commande :
;       ls                              liste la racine de la cle (fichiers et dossiers, avec les tailles)
;       cp /usb/NOM.EXT /sd/NOM.EXT     copie un fichier de la cle vers la racine de la carte SD, puis le RELIT et le COMPARE
;       cp /usb/NOM.EXT                 idem, avec le meme nom sur la SD
;       cp /sd/NOM.EXT /usb/NOM.EXT     copie un fichier de la carte SD vers la racine de la cle (etape 8, WRITE(10)), puis le RELIT et le COMPARE
;       cp /sd/NOM.EXT                  idem, avec le meme nom sur la cle. Un fichier qui existe deja sur la cle (cache ou systeme compris) n'est JAMAIS remplace.
;       q                               retour au moniteur
;  Ecriture sur la cle : le dossier n'est ecrit qu'en dernier ; apres une erreur, rien n'est libere sans preuve que l'entree n'existe pas (usb_wr.asm).
;  Noms 8.3 en majuscules seulement : un nom long s'affiche et se tape sous sa forme courte (PHOTO~1.JPG).
;
;  Fonctionnement : le code FAT32 est celui du moniteur (SD) avec trois changements : ses tampons et ses variables sont
;  ailleurs (pour ne pas se marcher dessus : la copie lit la cle ET ecrit la SD par l'API du moniteur), la lecture d'un
;  secteur (lba_rd) et l'ecriture d'un secteur (lba_wr, etape 8) passent par les registres DSK_* de la carte E/S (0xF081-0xF08A).
;  Memoire : code 0x1100 et suite ; variables FAT 0x2E00 ; tampons : 0x3000 (4 Kio, lecture de la cle), 0x4000 (verification),
;  secteur de la cle 0x7A00, secteur de FAT 0x7B00 (les tampons du moniteur 0x7C00-0x7DFF ne sont pas touches).
; =============================================================================
.org 0x1100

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

usb_main:
        PUSH R7
        LI   R4, 0x0F10           ; ligne tapee au moniteur : « ls /usb » ou « cp ... » (commandes de la ROM, rapport 15 §21) : une seule commande,
        CALL skipsp               ;   puis retour au moniteur. Autre chose (« run usb.imx », « g 1100 ») : l'invite « usb> ».
        LI   R1, k_ls
        CALL kw
        TST  R1
        BNE  um_1l
        LI   R1, k_cp
        CALL kw
        TST  R1
        BNE  um_1c
        LI   R1, m_titre
        CALL ps
um_lp:  LI   R1, m_prompt
        CALL ps
        LLI  R5, 0x18             ; readline : R1 = longueur, la ligne est dans BUF (0x0F10), 1 caractere par mot
        JALR R7, R5, 0
        LI   R4, 0x0F10
        CALL skipsp
        LW   R1, 0(R4)
        TST  R1
        BEQ  um_lp                ; ligne vide
        LI   R1, k_ls
        CALL kw
        TST  R1
        BNE  um_ls
        LI   R1, k_cp
        CALL kw
        TST  R1
        BNE  um_cp
        LI   R1, k_q
        CALL kw
        TST  R1
        BNE  um_q
        LI   R1, k_quit
        CALL kw
        TST  R1
        BNE  um_q
        LI   R1, k_exit
        CALL kw
        TST  R1
        BNE  um_q
        LI   R1, k_help
        CALL kw
        TST  R1
        BNE  um_h
        LI   R1, k_qm
        CALL kw
        TST  R1
        BNE  um_h
        LI   R1, m_inc
        CALL ps
um_h:   LI   R1, m_aide
        CALL ps
        J    um_lp
um_ls:  CALL do_ls
        J    um_lp
um_cp:  CALL do_cp
        J    um_lp
um_1l:  CALL do_ls
        J    um_q
um_1c:  CALL do_cp
um_q:   POP  R7
        RET

; ---- petits outils ----
putc:   PUSH R7                   ; thunks vers la table de saut du moniteur (R4 et R5 sont preserves par le moniteur)
        LLI  R2, 0x10
        JALR R7, R2, 0
        POP  R7
        RET
ps:     PUSH R7
        LLI  R2, 0x12
        JALR R7, R2, 0
        POP  R7
        RET
ph:     PUSH R7
        LLI  R2, 0x13
        JALR R7, R2, 0
        POP  R7
        RET
api:    PUSH R7                   ; API fichiers du moniteur (SD) : R1 = operation ; R5 detruit, a ne pas garder entre deux appels
        LLI  R5, 0x15
        JALR R7, R5, 0
        POP  R7
        RET

skipsp: LW   R1, 0(R4)            ; R4 = ligne : saute les espaces
        LLI  R2, 0x20
        CMP  R1, R2
        BNE  ss_r
        ADDI R4, R4, 1
        J    skipsp
ss_r:   RET

; kw : R1 = mot-cle (minuscules), R4 = ligne -> R1 = 1 si la ligne commence par ce mot suivi d'un espace ou de la fin ;
;      alors R4 avance apres le mot et les espaces. Majuscules et minuscules sont equivalentes (OU 0x20).
kw:     PUSH R7
        PUSH R4
        PUSH R5
        MOV  R5, R4
        MOV  R3, R1
kw_l:   LW   R1, 0(R3)
        TST  R1
        BEQ  kw_e
        LW   R2, 0(R5)
        LLI  R4, 0x20
        OR   R2, R2, R4
        CMP  R2, R1
        BNE  kw_no
        ADDI R3, R3, 1
        ADDI R5, R5, 1
        J    kw_l
kw_e:   LW   R2, 0(R5)
        LLI  R4, 0x20
        OR   R2, R2, R4
        CMP  R2, R4               ; fin de ligne (0|0x20) ou espace
        BNE  kw_no
kw_sp:  LW   R2, 0(R5)
        CMP  R2, R4
        BNE  kw_ok
        ADDI R5, R5, 1
        J    kw_sp
kw_ok:  MOV  R3, R5
        POP  R5
        POP  R4
        MOV  R4, R3
        ADDI R1, R0, 1
        POP  R7
        RET
kw_no:  POP  R5
        POP  R4
        MOV  R1, R0
        POP  R7
        RET

; pfx : R1 = prefixe (minuscules), R4 = texte -> R1 = 1 si le texte commence par ce prefixe ; alors R4 avance apres le prefixe
pfx:    PUSH R7
        PUSH R4
        PUSH R5
        MOV  R5, R4
        MOV  R3, R1
px_l:   LW   R1, 0(R3)
        TST  R1
        BEQ  px_ok
        LW   R2, 0(R5)
        LLI  R4, 0x20
        OR   R2, R2, R4
        CMP  R2, R1
        BNE  kw_no
        ADDI R3, R3, 1
        ADDI R5, R5, 1
        J    px_l
px_ok:  J    kw_ok

; ---- perr : R1 = code d'erreur -> message ----
perr:   PUSH R7
        PUSH R4
        MOV  R4, R1
        LI   R1, m_err
        CALL ps
        LI   R2, 0x4000
        CMP  R4, R2
        BGEU pe_key
        LI   R2, 0x1000
        CMP  R4, R2
        BGEU pe_fs
        LI   R1, m_sd
        CALL ps
        J    pe_hx
pe_fs:  SUB  R1, R4, R2           ; 1..9 : message du systeme de fichiers
        BEQ  pe_hx
        ADDI R3, R0, 11
        CMP  R1, R3
        BGEU pe_hx
        LI   R3, fs_tab
        ADD  R3, R3, R1
        LW   R1, -1(R3)
        CALL ps
        J    pe_cr
pe_key: LI   R1, m_cle
        CALL ps
        LLI  R3, 0xFF
        AND  R1, R4, R3           ; code de la cle
        LLI  R2, 5
        CMP  R1, R2
        BNE  pe_n5
        LLI  R3, 8                ; code 5 (SCSI) : sense key (poids faible de l'octet haut) = 7 : cle protegee en ecriture
        SRL  R2, R4, R3
        LLI  R3, 0x0F
        AND  R2, R2, R3
        LLI  R3, 7
        CMP  R2, R3
        BNE  pe_n5
        LI   R1, m_wp
        CALL ps
        J    pe_hx
pe_n5:  LLI  R3, 0xFF
        AND  R1, R4, R3
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  pe_20
        ADDI R2, R2, 1
        CMP  R1, R2
        BEQ  pe_21
        LLI  R2, 10
        CMP  R1, R2
        BGEU pe_hx
        TST  R1
        BEQ  pe_hx
        LI   R3, key_tab
        ADD  R3, R3, R1
        LW   R1, -1(R3)
        CALL ps
        J    pe_hx
pe_20:  LI   R1, m_k20
        CALL ps
        J    pe_hx
pe_21:  LI   R1, m_k21
        CALL ps
pe_hx:  LI   R1, m_hex
        CALL ps
        MOV  R1, R4
        CALL ph
        LLI  R1, 0x29
        CALL putc
pe_cr:  LLI  R1, 13
        CALL putc
        POP  R4
        POP  R7
        RET

; ---- ls ----
;      R4 = argument : rien, « /usb » ou « /usb/ » ; un sous-dossier est refuse (racine seulement)
do_ls:  PUSH R7
        PUSH R4
        PUSH R5
        LW   R1, 0(R4)
        TST  R1
        BEQ  dl_go
        LI   R1, p_usb0
        CALL pfx
        TST  R1
        BEQ  dl_syn
        LW   R1, 0(R4)
        LLI  R2, 0x2F
        CMP  R1, R2
        BNE  dl_sp
        ADDI R4, R4, 1
dl_sp:  CALL skipsp
        LW   R1, 0(R4)
        TST  R1
        BEQ  dl_go
dl_syn: LI   R1, m_lsx
        CALL ps
        JAL  dl_end
dl_go:
        STV  R0, FS_OK, R2        ; on remonte la cle a chaque commande (elle a pu etre changee)
        CALL fs_ens
        TST  R1
        BNE  dl_err
        CALL dir_open
dl_lp:  CALL dir_next
        TST  R1
        BEQ  dl_ent
        LI   R2, E_END
        CMP  R1, R2
        BEQ  dl_end
        J    dl_err
dl_ent: CALL de_kind
        TST  R1
        BEQ  dl_end               ; 0 : plus rien apres
        ADDI R2, R1, -3
        BEQ  dl_ok
        ADDI R2, R1, -4
        BNE  dl_lp
dl_ok:  MOV  R4, R0               ; colonne
        MOV  R5, R0               ; n° d'octet du nom
dl_nm:  MOV  R1, R5
        CALL de_byte
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  dl_nx
        CALL putc
        ADDI R4, R4, 1
dl_nx:  ADDI R5, R5, 1
        ADDI R2, R0, 8
        CMP  R5, R2
        BNE  dl_nm
        LLI  R1, 8
        CALL de_byte
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  dl_pad               ; pas d'extension
        LLI  R1, 0x2E
        CALL putc
        ADDI R4, R4, 1
        LLI  R5, 8
dl_e:   MOV  R1, R5
        CALL de_byte
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  dl_pad
        CALL putc
        ADDI R4, R4, 1
        ADDI R5, R5, 1
        ADDI R2, R0, 11
        CMP  R5, R2
        BNE  dl_e
dl_pad: LLI  R1, 0x20
        CALL putc
        ADDI R4, R4, 1
        LLI  R2, 14
        CMP  R4, R2
        BLTU dl_pad
        CALL de_kind
        ADDI R2, R1, -4
        BEQ  dl_dir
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
        J    dl_cr
dl_dir: LI   R1, m_dir
        CALL ps
dl_cr:  LLI  R1, 13
        CALL putc
        J    dl_lp
dl_err: CALL perr
dl_end: POP  R5
        POP  R4
        POP  R7
        RET

; ---- cp ----
; namechk : R1 = chaine (1 caractere par mot) ; verifie le nom jusqu'au 1er espace / fin.
;           R1 = 0 si correct, E_NAME si un caractere est interdit dans un nom FAT (< 0x21, >= 0x7F, ou  " * + , / : ; < = > ? [ \ ] | ).
;           R2, R3 detruits ; R4, R5 preserves.
namechk: PUSH R5
        MOV  R3, R1
nc_l:   LW   R1, 0(R3)
        TST  R1
        BEQ  nc_ok
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  nc_ok                ; l'espace termine le nom
        BLTU nc_bad               ; caractere de controle
        LLI  R2, 0x7F
        CMP  R1, R2
        BGEU nc_bad
        LI   R5, nc_tab
nc_t:   LW   R2, 0(R5)
        TST  R2
        BEQ  nc_nx
        CMP  R1, R2
        BEQ  nc_bad
        ADDI R5, R5, 1
        J    nc_t
nc_nx:  ADDI R3, R3, 1
        J    nc_l
nc_ok:  MOV  R1, R0
        POP  R5
        RET
nc_bad: LI   R1, E_NAME
        POP  R5
        RET
nc_tab: .word 0x22, 0x2A, 0x2B, 0x2C, 0x2F, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x5B, 0x5C, 0x5D, 0x7C, 0

do_cp:  PUSH R7
        PUSH R4
        PUSH R5
        STV  R0, U_E, R2
        LI   R1, p_usb
        CALL pfx
        TST  R1
        BNE  cp_s1
        LI   R1, p_sd             ; cp /sd/... [/usb/...] : ecriture sur la cle (etape 8)
        CALL pfx
        TST  R1
        BNE  cw
cp_bad: LI   R1, m_syn
        CALL ps
        J    cp_ret
cp_s1:  MOV  R5, R4               ; debut du nom (= nom par defaut sur la SD)
        MOV  R1, R4
        CALL namechk              ; caracteres interdits dans un nom FAT (* ? / : ...) -> nom invalide
        TST  R1
        BNE  cp_err
        MOV  R1, R4
        CALL fs_pname             ; -> FS_N ; R2 = apres le nom et les espaces
        TST  R1
        BNE  cp_err
        MOV  R4, R2
        LW   R1, 0(R4)
        TST  R1
        BEQ  cp_df
        LI   R1, p_sd
        CALL pfx
        TST  R1
        BEQ  cp_bad
        MOV  R1, R4
        CALL namechk              ; meme controle pour le nom donne sur la SD
        TST  R1
        BNE  cp_err
        STV  R4, U_ARG, R2
        J    cp_go
cp_df:  STV  R5, U_ARG, R2
cp_go:  STV  R0, FS_OK, R2
        CALL fs_ens
        TST  R1
        BNE  cp_err
        CALL fs_find
        TST  R1
        BNE  cp_err
        LDV  R1, FS_ATTR
        LLI  R2, 0x10
        AND  R1, R1, R2
        BEQ  cp_f
        LI   R1, E_ISDIR
        J    cp_err
cp_f:   LLI  R1, 0                ; monte la SD
        CALL api
        TST  R1
        BNE  cp_err
        LDV  R2, U_ARG
        LLI  R1, 1                ; nom du fichier SD
        CALL api
        TST  R1
        BNE  cp_err
        LLI  R1, 8                ; cree (remplace s'il existe)
        CALL api
        TST  R1
        BNE  cp_err
        CALL ur_open
        CLR32 U_TOT
        LI   R1, m_copie
        CALL ps
cp_lp:  LI   R2, CHB
        CALL ur_chunk
        TST  R1
        BNE  cp_fl
        LDV  R4, U_CH
        TST  R4
        BEQ  cp_cl
        LLI  R1, 9                ; ajoute U_CH octets (octet haut d'abord)
        LI   R2, CHB
        LLI  R3, 0
        CALL api
        TST  R1
        BNE  cp_fl
        LDV  R2, U_CH
        LI   R1, U_TOT
        CALL m32addk
        LLI  R1, 0x2E
        CALL putc
        LDV  R4, U_CH
        LI   R2, 4096
        CMP  R4, R2
        BEQ  cp_lp
cp_cl:  LLI  R1, 10               ; ferme : ecrit taille et 1er cluster dans le dossier
        CALL api
        TST  R1
        BNE  cp_err
        LLI  R1, 13
        CALL putc
        CALL verif
        TST  R1
        BEQ  cp_vo
        LI   R2, 0x4083
        CMP  R1, R2
        BEQ  cp_ret               ; difference : message deja affiche
        J    cp_err
cp_vo:
        LI   R1, m_ok1
        CALL ps
        LI   R1, U_TOT
        CALL pd32
        LI   R1, m_ok2
        CALL ps
        J    cp_ret
cp_fl:  STV  R1, U_E, R2          ; erreur en cours de copie : on ferme quand meme le flux
        LLI  R1, 10
        CALL api
        LLI  R1, 13
        CALL putc
        LDV  R1, U_E
        CALL perr
        LI   R1, m_part
        CALL ps
        J    cp_ret
cp_err: CALL perr
cp_ret: POP  R5
        POP  R4
        POP  R7
        RET

; ---- cp /sd/NOM [/usb/AUTRE] : copie d'un fichier de la SD sur la CLE (etape 8). R4 = apres « /sd/ » (R7, R4, R5 deja empiles par do_cp) ----
;      Un fichier qui existe deja sur la cle n'est jamais remplace. Rien n'est ecrit dans le dossier tant que la copie n'est pas finie.
cw:     MOV  R5, R4               ; nom de la source sur la SD
        MOV  R1, R4
        CALL namechk
        TST  R1
        BNE  cp_err
        MOV  R1, R4
        CALL fs_pname             ; valide la forme 8.3 ; R2 = apres le nom et les espaces
        TST  R1
        BNE  cp_err
        MOV  R4, R2
        LW   R1, 0(R4)
        TST  R1
        BEQ  cw_df                ; pas de destination : meme nom sur la cle
        LI   R1, p_usb
        CALL pfx
        TST  R1
        BEQ  cp_bad
        MOV  R1, R4
        CALL namechk
        TST  R1
        BNE  cp_err
        J    cw_go
cw_df:  MOV  R4, R5
cw_go:  STV  R5, U_ARG, R2        ; nom SD (API et verification)
        MOV  R1, R4
        CALL fs_pname             ; FS_N = nom sur la cle
        TST  R1
        BNE  cp_err
        STV  R0, FS_OK, R2        ; on remonte la cle a chaque commande
        CLR32 U_TOT
        LLI  R1, 0                ; monte la SD
        CALL api
        TST  R1
        BNE  cp_err
        LDV  R2, U_ARG
        LLI  R1, 1                ; nom du fichier SD
        CALL api
        TST  R1
        BNE  cp_err
        LLI  R1, 2                ; sa taille : R2 = poids faible, R3 = poids fort
        CALL api
        TST  R1
        BNE  cp_err
        LI   R1, U_SZ
        SW   R2, 0(R1)
        SW   R3, 1(R1)
        LLI  R1, 6                ; ouvre la SD en lecture
        CALL api
        TST  R1
        BNE  cp_err
        CALL t_wopen             ; cree le fichier sur la cle (E_EXIST s'il y est deja)
        TST  R1
        BNE  cp_err
        LI   R1, m_copie
        CALL ps
cw_lp:  LI   R2, CHB              ; lit jusqu'a 2048 mots (4096 octets) de la SD
        LLI  R3, 0
        LI   R4, 2048
        LLI  R1, 7
        CALL api
        TST  R1
        BNE  cw_fl
        TST  R2
        BEQ  cw_cl                ; fin du fichier SD
        ADD  R1, R2, R2
        STV  R1, U_CH, R2         ; octets du morceau
        CP32 T1, U_TOT            ; fichier de taille impaire : on ne depasse pas la taille annoncee
        LI   R1, T1
        LDV  R2, U_CH
        CALL m32addk
        LI   R1, T1
        LI   R2, U_SZ
        CALL m32cmp
        ADDI R1, R1, -1
        BNE  cw_ok                ; pas > : le morceau entier est a ecrire
        CP32 T2, U_SZ
        LI   R1, T2
        LI   R2, U_TOT
        CALL m32sub
        LDV  R1, T2
        STV  R1, U_CH, R2         ; reste (< 4096) = taille - deja ecrit
cw_ok:  LI   R2, CHB
        LLI  R3, 0
        LDV  R4, U_CH
        CALL t_wapp              ; ecrit sur la cle (secteurs, FAT)
        TST  R1
        BNE  cw_fl
        LI   R1, U_TOT
        LDV  R2, U_CH
        CALL m32addk
        LLI  R1, 0x2E
        CALL putc
        LI   R1, U_TOT
        LI   R2, U_SZ
        CALL m32cmp
        TST  R1
        BNE  cw_lp                ; pas encore toute la taille
cw_cl:  CALL t_wclose            ; ecrit l'entree de dossier (nom, 1er cluster, taille) : en dernier
        TST  R1
        BNE  cw_cf
cw_cd:  LLI  R1, 13
        CALL putc
        CALL fs_find              ; relit l'entree que l'on vient d'ecrire (FS_N est revenu au nom de la cle)
        TST  R1
        BNE  cp_err
        CALL ur_open
        CALL verif                ; relit le fichier de la CLE et la SD : identiques ?
        TST  R1
        BEQ  cp_vo
        LI   R2, 0x4083
        CMP  R1, R2
        BEQ  cp_ret
        J    cp_err
cw_cf:  STV  R1, U_E, R2          ; la fermeture a rendu une erreur : mais la cle a pu ECRIRE le dossier quand meme, on ne libere rien sans preuve
        CALL t_wcheck             ; relit le dossier de la cle -> 0 : entree absente (prouve), clusters liberes ; 1 : entree complete ; 2 : incertain ; 3 : absente, liberation ratee
        TST  R1
        BEQ  cw_ab
        ADDI R1, R1, -1
        BEQ  cw_pr
        ADDI R1, R1, -1
        BEQ  cw_unc
        J    cw_lk
cw_pr:  LLI  R1, 13               ; l'entree est bien ecrite et complete malgre l'erreur : on verifie le contenu
        CALL putc
        LI   R1, m_ferm
        CALL ps
        J    cw_cd
cw_fl:  STV  R1, U_E, R2          ; erreur en cours de copie : abandon (le dossier n'a PAS ete ecrit : seule la fermeture l'ecrit)
        CALL t_wabort
        TST  R1
        BNE  cw_lk
cw_ab:  LI   R5, m_abort
        J    cw_ms
cw_lk:  LI   R5, m_fuite
        J    cw_ms
cw_unc: LI   R5, m_incert
cw_ms:  LLI  R1, 13
        CALL putc
        LDV  R1, U_E
        CALL perr
        MOV  R1, R5
        CALL ps
        J    cp_ret

; ---- verif : relit le fichier SD et le fichier de la cle, compare tout -> R1 = 0 (identiques) / code ; 0x4083 = difference (message deja affiche) ----
verif:  PUSH R7
        PUSH R4
        PUSH R5
        LDV  R2, U_ARG
        LLI  R1, 1
        CALL api
        TST  R1
        BNE  vf_r
        LLI  R1, 2                ; taille du fichier SD = taille copiee ?
        CALL api
        TST  R1
        BNE  vf_r
        LI   R1, U_TOT
        LW   R4, 0(R1)
        LW   R5, 1(R1)
        CMP  R2, R4
        BNE  vf_sz
        CMP  R3, R5
        BNE  vf_sz
        LI   R1, FS_SIZE          ; taille inscrite dans le dossier de la cle = taille copiee ?
        LW   R4, 0(R1)
        LW   R5, 1(R1)
        LI   R1, U_TOT
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        CMP  R2, R4
        BNE  vf_szk
        CMP  R3, R5
        BNE  vf_szk
        LLI  R1, 6                ; ouvre la SD en lecture
        CALL api
        TST  R1
        BNE  vf_r
        CALL ur_open
        STV  R0, U_CMP, R2
vf_lp:  LI   R2, CHB
        CALL ur_chunk
        TST  R1
        BNE  vf_r
        LDV  R1, U_CH
        TST  R1
        BEQ  vf_end
        ADDI R1, R1, 1
        LLI  R2, 1
        SRL  R1, R1, R2
        STV  R1, U_NEED, R2       ; mots du morceau
        STV  R0, U_GOT, R2
vf_rd:  LDV  R1, U_GOT
        LDV  R4, U_NEED
        SUB  R4, R4, R1           ; mots qui restent a relire
        BEQ  vf_cm
        LI   R2, CHB2
        ADD  R2, R2, R1
        LLI  R3, 0
        LLI  R1, 7                ; lit la suite du fichier SD
        CALL api
        TST  R1
        BNE  vf_r
        TST  R2
        BEQ  vf_sh                ; la SD s'arrete trop tot
        LDV  R1, U_GOT
        ADD  R1, R1, R2
        STV  R1, U_GOT, R3
        J    vf_rd
vf_cm:  LDV  R1, U_CH             ; fichier de taille impaire : l'octet bas du dernier mot ne compte pas
        LLI  R2, 1
        AND  R1, R1, R2
        BEQ  vf_nm
        LI   R1, CHB
        CALL maskl
        LI   R1, CHB2
        CALL maskl
vf_nm:  LI   R4, CHB
        LI   R5, CHB2
        LDV  R3, U_NEED
vf_c:   LW   R1, 0(R4)
        LW   R2, 0(R5)
        CMP  R1, R2
        BEQ  vf_s
        LDV  R1, U_CMP
        ADDI R1, R1, 1
        BEQ  vf_s                 ; deborde : le compteur reste SATURE a 0xFFFF (sinon 65536 mots faux = « 0 difference »)
        STV  R1, U_CMP, R2
vf_s:   ADDI R4, R4, 1
        ADDI R5, R5, 1
        ADDI R3, R3, -1
        BNE  vf_c
        LDV  R1, U_CH
        LI   R2, 4096
        CMP  R1, R2
        BEQ  vf_lp
vf_end: LDV  R1, U_CMP
        TST  R1
        BEQ  vf_r                 ; R1 = 0 : identiques
        LI   R1, m_dif
        CALL ps
        LDV  R1, U_CMP
        CALL ph
        LDV  R1, U_CMP
        ADDI R1, R1, 1
        BNE  vf_nm2
        LI   R1, m_plus           ; 0xFFFF = compteur sature : « au moins »
        CALL ps
vf_nm2:
        LLI  R1, 13
        CALL putc
        J    vf_bad
vf_sh:  LI   R1, m_court
        CALL ps
        J    vf_bad
vf_sz:  LI   R1, m_taille
        CALL ps
        J    vf_bad
vf_szk: LI   R1, m_tailleK
        CALL ps
vf_bad: LI   R1, 0x4083
vf_r:   POP  R5
        POP  R4
        POP  R7
        RET

; maskl : R1 = tampon -> met a 0 l'octet bas du dernier mot (U_NEED mots)
maskl:  LDV  R2, U_NEED
        ADD  R1, R1, R2
        LW   R2, -1(R1)
        LI   R3, 0xFF00
        AND  R2, R2, R3
        SW   R2, -1(R1)
        RET



; ---- tremplins : les routines d'ecriture (usb_wr.asm) sont trop loin pour un CALL (+/-2048) ; R1 n'est pas un argument de ces routines, R7 reste celui de l'appelant ----
t_wopen:  LI   R1, kw_wopen
          JALR R0, R1, 0
t_wapp:   LI   R1, kw_wapp
          JALR R0, R1, 0
t_wclose: LI   R1, kw_wclose
          JALR R0, R1, 0
t_wabort: LI   R1, kw_wabort
          JALR R0, R1, 0
t_wcheck: LI   R1, kw_wcheck
          JALR R0, R1, 0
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
        LI   R3, 0x0FFF         ; (cle) 28 bits seulement ...
        AND  R1, R1, R3
        CALL swap16
        LW   R2, 1(R4)          ; ... et le quartet reserve de l'ancienne entree est conserve (bits 7..4 du mot brut)
        LLI  R3, 0xF0
        AND  R2, R2, R3
        OR   R1, R1, R2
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
        LLI  R2, 0x08            ; (cle) volume seulement : un fichier cache ou systeme existant est un nom pris
        AND  R3, R1, R2
        BNE  dk_skip            ; (cle) volume (8) seulement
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
        CALL putc_f
        ADDI R4, R4, -1
        BNE  pd_pr
        POP  R4
        POP  R7
        RET


putc_f:  LI   R2, putc
         JALR R0, R2, 0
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

; ---- textes (ASCII, 1 caractere par mot) ----
k_ls:    .string "ls"
k_cp:    .string "cp"
k_q:     .string "q"
k_quit:  .string "quit"
k_exit:  .string "exit"
k_help:  .string "help"
k_qm:    .string "?"
p_usb:   .string "/usb/"
p_sd:    .string "/sd/"
p_usb0:  .string "/usb"
m_titre: .string "USB : cle FAT32 (racine, noms 8.3) : ls, cp /usb/.. /sd/.., cp /sd/.. /usb/.. ? = aide\r"
m_prompt: .string "usb> "
m_inc:   .string "commande inconnue\r"
m_aide:  .string "ls | cp /usb/NOM /sd/NOM | cp /sd/NOM /usb/NOM | q\r"
m_dir:   .string "<DIR>"
m_lsx:   .string "ERREUR : syntaxe : ls /usb (la racine de la cle seulement, pas de dossier)\r"
m_abort: .string "copie annulee : aucune entree n'a ete creee sur la cle\r"
m_fuite: .string "copie annulee : aucune entree n'a ete creee, mais des clusters de la cle ont pu rester occupes : verifier la cle sur le Mac (fsck)\r"
m_incert: .string "copie interrompue : l'etat de la cle est INCERTAIN (le dossier a peut-etre ete ecrit) : verifier la cle sur le Mac (fsck) avant de s'en servir\r"
m_ferm:  .string "la cle a signale une erreur a la fermeture, mais l'entree du dossier est bien ecrite : verification\r"
m_wp:    .string "protegee en ecriture"
m_syn:   .string "ERREUR : syntaxe : cp /usb/NOM.EXT /sd/NOM.EXT  ou  cp /sd/NOM.EXT /usb/NOM.EXT\r"
m_copie: .string "copie "
m_ok1:   .string "OK : "
m_ok2:   .string " octets copies et verifies\r"
m_part:  .string "le fichier SD est incomplet\r"
m_err:   .string "ERREUR : "
m_sd:    .string "carte SD "
m_cle:   .string "cle : "
m_hex:   .string " (0x"
m_plus:  .string " ou plus"
m_dif:   .string "ERREUR : la SD differe de la cle, mots differents : 0x"
m_court: .string "ERREUR : la relecture de la SD est trop courte\r"
m_taille: .string "ERREUR : la taille du fichier SD est fausse\r"
m_tailleK: .string "ERREUR : la taille du fichier de la cle est fausse\r"
m_k1:    .string "absente ou pas prete"
m_k2:    .string "retiree pendant l'operation"
m_k3:    .string "commande refusee (STALL)"
m_k4:    .string "reponse invalide (CSW)"
m_k5:    .string "erreur SCSI"
m_k6:    .string "erreur de transmission USB"
m_k7:    .string "blocs de la cle differents de 512 octets"
m_k8:    .string "pas prete"
m_k9:    .string "delai depasse"
m_k20:   .string "ecriture non geree"
m_k21:   .string "secteur hors de la cle"
key_tab: .word m_k1, m_k2, m_k3, m_k4, m_k5, m_k6, m_k7, m_k8, m_k9
m_f1:    .string "pas de FAT32 (partition type 0B/0C attendue)"
m_f2:    .string "fichier introuvable"
m_f3:    .string "nom invalide (8.3)"
m_f4:    .string "repertoire plein"
m_f5:    .string "plus de cluster libre"
m_f6:    .string "fichier trop grand"
m_f7:    .string "FAT corrompue"
m_f8:    .string "c'est un dossier"
m_f9:    .string "flux d'ecriture non ouvert"
m_f10:   .string "existe deja sur la cle (un fichier existant n'est jamais remplace)"
fs_tab:  .word m_f1, m_f2, m_f3, m_f4, m_f5, m_f6, m_f7, m_f8, m_f9, m_f10

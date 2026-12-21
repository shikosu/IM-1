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

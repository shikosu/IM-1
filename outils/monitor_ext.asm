; =============================================================================
;  monitor_ext.asm : EXTENSION DU MONITEUR, 0x9000-0x9FFF (rapport 08, phase M6)
;
;  Ce fichier est assemblé par outils/mk_monitor_ext.py, qui ajoute DEVANT lui :
;    - les .equ du moniteur (SECBUF, FS_N, E_NOTF, ...) et, pour chaque étiquette du moniteur, un .equ M_<nom>
;      (l'extension est trop loin du moniteur pour des CALL directs) ;
;    - APRÈS lui : des relais « rl_<nom> » (LI R3, adresse ; JALR R0, R3, 0) pour les routines du moniteur qu'il appelle.
;  Dans ce fichier on écrit donc simplement « CALL fat_get » : le script le remplace par « CALL rl_fat_get ».
;
;  Ce qu'il contient :
;    0x9000  entrée API : opérations 6 à 10 de l'API fichiers 0x15 (lecture et écriture EN FLUX)
;    0x9001  commande BK [a] [b]  : affiche ou change BANK0 / BANK1
;    0x9002  commande MT [n] [s]  : test de la SDRAM (n banques, pause de s secondes)
;    0x9003  commande GIF nom.ima : lecteur de GIF animé (rapport 14), texte généré par outils/gif_ext.py
;    0x9004  caractère d'un nom 8.3 : majuscule et refus des caractères interdits en FAT (appelé par fs_pname du moniteur)
;    0x9005  table des mots-commandes du moniteur (FS, LS, CAT, …, CP), lue par wc_try
;    ls /usb et cp /usb/… /sd/… (ou /sd/… /usb/…) : lancent USB.IMX, qui lit la ligne tapée (rapport 15 §21)
;
;  Conventions (comme le moniteur) : arguments R1-R4, résultat R1, R6 = pile, R7 = retour.
;  Les routines du moniteur détruisent R1-R3 et gardent R4-R5. Les macros LDV, STV, CP32, ADDK... sont celles d'asmpp.py.
;
;  ---- API en flux : ce que le programme voit ----
;    op 6  ouvrir en lecture   nom déjà choisi (op 1)                       → R1
;    op 7  lire la suite       R2 = destination, R3 = mode, R4 = nb max de mots → R1, R2 = mots lus (0 = fin du fichier)
;                              mode 0 : 2 octets par mot (octet haut d'abord) ; mode 1 : 1 octet par mot, CR supprimés
;    op 8  créer en écriture   nom déjà choisi (op 1) ; remplace le fichier s'il existe (l'ancien n'est libéré qu'à la fermeture)
;    op 9  ajouter à la fin    R2 = source, R3 = mode (0 ou 1, comme op 7, mais CR conservés), R4 = nombre d'OCTETS → R1
;                              n'importe quelle taille (R4 = 0 accepté) ; le dernier secteur partiel est relu et complété
;    op 10 fermer              écrit la taille et le 1er cluster dans le dossier ; libère l'ancien contenu → R1
;  Un seul flux de lecture et un seul flux d'écriture à la fois, ouverts ensemble si on veut (copie). Entre op 8 et op 10 :
;  ne PAS utiliser les opérations 4 et 5 (elles se serviraient des mêmes variables). Le nom (op 1) peut changer : l'extension
;  garde sa propre copie du nom du fichier en cours d'écriture.
; =============================================================================

.equ E_STATE,  0x1009         ; flux non ouvert (op 7, 9, 10 sans op 6 / 8 réussie)

.equ XBANK0,   0xF060
.equ XBANK1,   0xF061
.equ XWIN0,    0xA000
.equ XWIN1,    0xC000

; ---- variables : RAM haute 0x7E80-0x7E9F (le moniteur n'y met rien : l'historique de ligne est en 0x7E00-0x7E7F) ----
.equ X_RON,    0x7E80         ; 1 = flux de lecture ouvert
.equ X_RCL,    0x7E81         ; (2) cluster courant de la lecture
.equ X_RSEC,   0x7E83         ; secteur courant dans ce cluster
.equ X_ROFF,   0x7E84         ; octet courant dans ce secteur (0..511)
.equ X_RREM,   0x7E85         ; (2) octets restants du fichier
.equ X_WON,    0x7E87         ; 1 = flux d'écriture ouvert
.equ X_WN,     0x7E88         ; (6) copie du nom (FS_N) du fichier en cours d'écriture   → 0x7E88-0x7E8D
; temporaires (une seule opération ou commande à la fois les utilise)
.equ X_DST,    0x7E8E         ; op 7 : destination ; MT : nombre de banques
.equ X_MODE,   0x7E8F         ; op 7 : mode ; MT : pause en secondes
.equ X_MAX,    0x7E90         ; op 7 : nombre maximal de mots ; MT : erreurs
.equ X_CNT,    0x7E91         ; op 7 : mots écrits ; MT : banque en cours
.equ X_HAVE,   0x7E92         ; op 7 : 1 = le secteur courant est dans SECBUF ; MT : BANK0 d'origine
.equ X_ODD,    0x7E93         ; op 7 : un octet haut attend dans X_HOLD ; MT : BANK1 d'origine
.equ X_HOLD,   0x7E94
.equ X_SRC,    0x7E95         ; op 9 : adresse de la source
.equ X_SMODE,  0x7E96         ; op 9 : mode de la source
.equ X_SODD,   0x7E97         ; op 9 : mode 0, l'octet haut du mot courant est déjà pris
.equ X_N,      0x7E98         ; op 9 : octets restants à ajouter
.equ X_C,      0x7E99         ; op 9 : octets de ce tour (au plus un secteur)
.equ X_BO,     0x7E9A         ; op 9 : position dans le secteur (taille actuelle modulo 512)
.equ X_POS,    0x7E9B         ; op 9 : numéro du secteur dans le cluster courant
.equ X_NB,     0x7E8E
.equ X_SECS,   0x7E8F
.equ X_ERR,    0x7E90
.equ X_BK,     0x7E91
.equ X_SV0,    0x7E92
.equ X_SV1,    0x7E93

; ---- 0x97FD EXT_BOOT : démarrage automatique (x_boot, plus bas), appelé par init du moniteur. Adresse fixe : la table de
;      0x9000 est pleine (0x9005 = EXT_TAB). Pas en 0x9FFD : avec 3 mots tout en haut, Gowin ne range plus la ROM dans ses
;      4 BSRAM (7 BSRAM + 1 056 LUT, et CPU_VIDEO = 1 ne tient plus) ; le code doit donc finir avant 0x97FD ----
.org 0x97FD
        LI   R5, x_boot
        JALR R0, R5, 0

.org 0x9000
; ---- table d'entrée (adresses fixes, utilisées par le moniteur : EXT_API, EXT_BK, EXT_MT) ----
        J    x_api              ; 0x9000
        J    x_bk               ; 0x9001
        J    x_mt               ; 0x9002
        JAL  x_gif              ; 0x9003 (JAL : x_gif est à la fin de la ROM, trop loin pour un J ; R7 écrasé sans importance)
        J    x_pnup             ; 0x9004 EXT_PNUP (R7 = retour dans fs_pname : surtout pas de JAL)

; ---- 0x9005 EXT_TAB : mots-commandes du moniteur : nom (0 final) puis adresse du gestionnaire ; 0 = fin (voir wc_try) ----
; Un gestionnaire reçoit R4 = reste de la ligne (sur l'espace ou le 0 qui suit le mot) et finit par un saut à main.
x_tab:  .string "FS"
        .word M_cmd_fs
        .string "LS"
        .word x_ls
        .string "CAT"
        .word M_cmd_cat
        .string "RM"
        .word M_cmd_rm
        .string "RUN"
        .word M_cmd_run
        .string "CP"
        .word x_usb
        .string "BK"
        .word x_bk
        .string "MT"
        .word x_mt
        .string "GIF"
        .word x_gif
        .word 0

; ---- x_pnup : R1 = caractère d'un nom tapé → R1 = majuscule. Interdit en FAT (< 0x20 ou " * + , / : ; < = > ? [ \ ] |) : saute
;      à pn_bad dans fs_pname (nom invalide). Garde R4 et R5 ; détruit R2, R3. ----
x_pnup: LLI  R2, 0x61
        CMP  R1, R2
        BLTU x_pn_u
        LLI  R2, 0x7B
        CMP  R1, R2
        BGEU x_pn_u
        ADDI R1, R1, -32
x_pn_u: LLI  R2, 0x20
        CMP  R1, R2
        BLTU x_pn_b
        LI   R2, x_pn_t
x_pn_l: LW   R3, 0(R2)
        TST  R3
        BEQ  x_pn_r
        CMP  R1, R3
        BEQ  x_pn_b
        ADDI R2, R2, 1
        J    x_pn_l
x_pn_r: RET
x_pn_b: LI   R3, M_pn_bad
        JALR R0, R3, 0
x_pn_t: .word 0x22, 0x2A, 0x2B, 0x2C, 0x2F, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x5B, 0x5C, 0x5D, 0x7C, 0

; =============================================================================
;  GIF nom.ima : équivaut à « run gif.imx nom.ima » (le texte de x_gif est ajouté par outils/mk_monitor_ext.py).
; =============================================================================

; =============================================================================
;  API : R1 = opération (6 à 10). Appelée par JALR R7 depuis fs_api ; R2-R4 = arguments du programme.
; =============================================================================
x_api:  PUSH R7
        ADDI R5, R1, -6
        BNE  x_a7
        CALL x_ropen
        J    x_aret
x_a7:   ADDI R5, R1, -7
        BNE  x_a8
        CALL x_rread
        J    x_aret
x_a8:   ADDI R5, R1, -8
        BNE  x_a9
        CALL x_wopen
        J    x_aret
x_a9:   ADDI R5, R1, -9
        BNE  x_a10
        CALL x_wapp
        J    x_aret
x_a10:  ADDI R5, R1, -10
        BNE  x_abad
        CALL x_wclose
        J    x_aret
x_abad: LI   R1, E_NAME         ; opération inconnue
x_aret: POP  R7
        RET

; ---- accès à la console par la table de saut (saut sans lien : la routine rend la main à l'appelant de x_...) ----
x_putc: LLI  R2, 0x10
        JALR R0, R2, 0
x_puts: LLI  R2, 0x12
        JALR R0, R2, 0
x_hex:  LLI  R2, 0x13
        JALR R0, R2, 0
x_main: LI   R3, M_main         ; retour au prompt (la pile est remise à neuf par main)
        JALR R0, R3, 0

; =============================================================================
;  BK [a] [b] : sans argument, affiche BANK0 et BANK1 ; avec a : BANK0 = a ; avec a et b : BANK0 = a, BANK1 = b (0..1FF)
; =============================================================================
x_bk:   MOV  R1, R4
        CALL parse_hex          ; R1 = valeur, R2 = pointeur après le nombre, R3 = 0 si un nombre a été lu
        TST  R3
        BEQ  x_bk_a
        LW   R1, 0(R2)          ; pas de nombre : soit la ligne est finie (on affiche), soit c'est du texte (« ? »)
        TST  R1
        BNE  x_bk_e
        J    x_bk_p
x_bk_a: MOV  R4, R2
        LI   R2, 0x200
        CMP  R1, R2
        BGEU x_bk_e             ; une banque va de 0 à 0x1FF
        LI   R2, XBANK0
        SW   R1, 0(R2)
        MOV  R1, R4
        CALL parse_hex
        TST  R3
        BEQ  x_bk_b
        LW   R1, 0(R2)
        TST  R1
        BNE  x_bk_e
        J    x_bk_p
x_bk_b: LI   R2, 0x200
        CMP  R1, R2
        BGEU x_bk_e
        LI   R2, XBANK1
        SW   R1, 0(R2)
x_bk_p: LI   R1, x_sb0
        CALL x_puts
        LI   R2, XBANK0
        LW   R1, 0(R2)
        CALL x_hex
        LI   R1, x_sb1
        CALL x_puts
        LI   R2, XBANK1
        LW   R1, 0(R2)
        CALL x_hex
        LLI  R1, 13
        CALL x_putc
        J    x_main
x_bk_e: LI   R1, M_msg_err      ; « ? »
        CALL x_puts
        J    x_main

; =============================================================================
;  MT [n] [s] : test de la SDRAM, DESTRUCTIF (écrase les banques 0 à n-1 ; n = 0x200 par défaut = les 8 Mo, 1..0x200).
;  1. écrit chaque banque par la fenêtre 0 avec le motif  mot = (n° de mot dans la banque) XOR (n° de banque × 0x9E37)
;  2. relit tout par la fenêtre 1 (banque dans BANK1) ; 3. pause de s secondes (10 par défaut : le rafraîchissement doit
;  tenir les données) ; 4. relit une 2e fois. BANK0 et BANK1 sont remis comme avant. Affiche OK ou les erreurs.
; =============================================================================
x_mt:   LI   R1, 0x200
        STV  R1, X_NB, R2
        LLI  R1, 10
        STV  R1, X_SECS, R2
        MOV  R1, R4
        CALL parse_hex
        TST  R3
        BEQ  x_mt_a
        LW   R1, 0(R2)          ; pas de nombre : ligne finie (valeurs par défaut) ou du texte (« ? »)
        TST  R1
        BNE  x_mt_e
        J    x_mt_go
x_mt_a: MOV  R4, R2
        TST  R1
        BEQ  x_mt_e             ; 0 banque : refusé
        LI   R2, 0x201
        CMP  R1, R2
        BGEU x_mt_e
        STV  R1, X_NB, R2
        MOV  R1, R4
        CALL parse_hex
        TST  R3
        BEQ  x_mt_b
        LW   R1, 0(R2)
        TST  R1
        BNE  x_mt_e
        J    x_mt_go
x_mt_b: STV  R1, X_SECS, R2
x_mt_go:
        LI   R2, XBANK0
        LW   R1, 0(R2)
        STV  R1, X_SV0, R3
        LI   R2, XBANK1
        LW   R1, 0(R2)
        STV  R1, X_SV1, R3
        STV  R0, X_ERR, R1
        LI   R1, x_s1
        CALL x_puts
        CALL x_mtw
        LI   R1, x_s2
        CALL x_puts
        CALL x_mtv
        LI   R1, x_s3
        CALL x_puts
        CALL x_mtp
        LI   R1, x_s4
        CALL x_puts
        CALL x_mtv
        LDV  R1, X_SV0
        LI   R2, XBANK0
        SW   R1, 0(R2)
        LDV  R1, X_SV1
        LI   R2, XBANK1
        SW   R1, 0(R2)
        LDV  R1, X_ERR
        TST  R1
        BNE  x_mt_ko
        LI   R1, x_sok
        CALL x_puts
        J    x_main
x_mt_ko: LI  R1, x_sko
        CALL x_puts
        LDV  R1, X_ERR
        CALL x_hex
        LLI  R1, 13
        CALL x_putc
        J    x_main
x_mt_e: LI   R1, M_msg_err
        CALL x_puts
        J    x_main

; x_mtw : écriture des banques 0 à NB-1 par la fenêtre 0
x_mtw:  PUSH R7
        STV  R0, X_BK, R1
x_mw_b: LDV  R1, X_BK
        LDV  R2, X_NB
        CMP  R1, R2
        BGEU x_mw_r
        LI   R2, XBANK0
        SW   R1, 0(R2)
        LI   R2, 0x9E37
        MUL  R3, R1, R2         ; K = banque × 0x9E37 (16 bits)
        LI   R2, XWIN0
        XOR  R3, R3, R2         ; adresse XOR K' = (n° de mot) XOR K, pour une adresse 0xA000 + n° de mot
        LI   R1, XWIN0
        LI   R5, XWIN1          ; fin de la fenêtre 0
x_mw_w: XOR  R2, R1, R3
        SW   R2, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R5
        BNE  x_mw_w
        LDV  R1, X_BK
        ADDI R1, R1, 1
        STV  R1, X_BK, R2
        J    x_mw_b
x_mw_r: POP  R7
        RET

; x_mtv : relecture par la fenêtre 1 (banque dans BANK1) ; compte les erreurs
x_mtv:  PUSH R7
        STV  R0, X_BK, R1
x_mv_b: LDV  R1, X_BK
        LDV  R2, X_NB
        CMP  R1, R2
        BGEU x_mv_r
        LI   R2, XBANK1
        SW   R1, 0(R2)
        LI   R2, 0x9E37
        MUL  R3, R1, R2
        LI   R2, XWIN1
        XOR  R3, R3, R2         ; adresse (0xC000 + n° de mot) XOR K'' = (n° de mot) XOR K
        LI   R1, XWIN1
        LI   R5, 0xE000         ; fin de la fenêtre 1
x_mv_w: LW   R4, 0(R1)
        XOR  R2, R1, R3
        CMP  R4, R2
        BNE  x_mv_bad
x_mv_nx: ADDI R1, R1, 1
        CMP  R1, R5
        BNE  x_mv_w
        LDV  R1, X_BK
        ADDI R1, R1, 1
        STV  R1, X_BK, R2
        J    x_mv_b
x_mv_bad:
        CALL x_mterr            ; R1 = adresse lue, R2 = attendu, R4 = lu ; garde R1, R3, R5
        J    x_mv_nx
x_mv_r: POP  R7
        RET

; x_mterr : une erreur. Compte (sans dépasser 0xFFFF) et détaille les 4 premières. Garde R1, R3, R5.
x_mterr:
        PUSH R7
        PUSH R1
        PUSH R3
        PUSH R5
        PUSH R2
        PUSH R4                 ; pile : R4 en 0(R6), R2 en 1, R5 en 2, R3 en 3, R1 en 4
        LDV  R1, X_ERR
        ADDI R2, R1, 1
        BEQ  x_me_n             ; déjà 0xFFFF : on ne compte plus
        STV  R2, X_ERR, R3
x_me_n: LLI  R2, 4
        CMP  R1, R2
        BGEU x_me_r             ; seules les 4 premières erreurs sont détaillées
        LI   R1, x_se1
        CALL x_puts
        LDV  R1, X_BK
        CALL x_hex
        LI   R1, x_se2
        CALL x_puts
        LW   R1, 4(R6)
        LI   R2, 0x1FFF
        AND  R1, R1, R2
        CALL x_hex
        LI   R1, x_se3
        CALL x_puts
        LW   R1, 1(R6)
        CALL x_hex
        LI   R1, x_se4
        CALL x_puts
        LW   R1, 0(R6)
        CALL x_hex
        LLI  R1, 13
        CALL x_putc
x_me_r: POP  R4
        POP  R2
        POP  R5
        POP  R3
        POP  R1
        POP  R7
        RET

; x_mtp : pause de X_SECS secondes (TIMER = millisecondes, 16 bits)
x_mtp:  PUSH R7
x_mp_s: LDV  R1, X_SECS
        TST  R1
        BEQ  x_mp_r
        ADDI R1, R1, -1
        STV  R1, X_SECS, R2
        LI   R2, TIMER
        LW   R4, 0(R2)
x_mp_w: LW   R1, 0(R2)
        SUB  R1, R1, R4
        LI   R3, 1000
        CMP  R1, R3
        BLTU x_mp_w
        J    x_mp_s
x_mp_r: POP  R7
        RET

x_sb0:  .string "BANK0="
x_sb1:  .string " BANK1="
x_s1:   .string "MT : ecriture\r"
x_s2:   .string "MT : verification 1\r"
x_s3:   .string "MT : pause\r"
x_s4:   .string "MT : verification 2\r"
x_sok:  .string "MT : OK\r"
x_sko:  .string "MT : ECHEC, erreurs : "
x_se1:  .string "ERR banque "
x_se2:  .string " mot "
x_se3:  .string " attendu "
x_se4:  .string " lu "

; =============================================================================
;  Lecture en flux
;  Etat : X_RCL (cluster), X_RSEC (secteur dans le cluster), X_ROFF (octet dans le secteur), X_RREM (octets restants).
;  Chaque appel de l'op 7 relit le secteur courant (SECBUF sert à d'autres opérations entre deux appels).
; =============================================================================
; ---- op 6 : ouvrir en lecture ----
x_ropen:
        PUSH R7
        STV  R0, X_RON, R2      ; fermé tant que l'ouverture n'a pas réussi
        CALL fs_ens
        TST  R1
        BNE  x_ro_r
        CALL fs_find
        TST  R1
        BNE  x_ro_r
        LDV  R1, FS_ATTR
        LLI  R2, 0x10
        AND  R1, R1, R2
        BEQ  x_ro_f
        LI   R1, E_ISDIR
        J    x_ro_r
x_ro_f: CP32 X_RREM, FS_SIZE
        CP32 X_RCL, FS_CL
        STV  R0, X_RSEC, R2
        STV  R0, X_ROFF, R2
        LLI  R1, 1
        STV  R1, X_RON, R2
        MOV  R1, R0
x_ro_r: POP  R7
        RET

; ---- op 7 : lire la suite (R2 = destination, R3 = mode, R4 = nombre maximal de mots) → R1, R2 = mots écrits ----
x_rread:
        PUSH R7
        PUSH R4
        PUSH R5
        LDV  R5, X_RON
        TST  R5
        BEQ  x_rr_st
        STV  R2, X_DST, R5
        STV  R3, X_MODE, R5
        STV  R4, X_MAX, R5
        STV  R0, X_CNT, R5
        STV  R0, X_HAVE, R5
        STV  R0, X_ODD, R5
x_rr_lp:
        LI   R1, X_RREM         ; fichier fini ?
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  x_rr_eof
        LDV  R1, X_ODD          ; un octet haut en attente : on finit son mot même si la limite est atteinte
        TST  R1
        BNE  x_rr_go
        LDV  R1, X_CNT
        LDV  R2, X_MAX
        CMP  R1, R2
        BGEU x_rr_end           ; il n'y a plus de place pour un mot
x_rr_go:
        LDV  R1, X_HAVE         ; le secteur courant est-il chargé ?
        TST  R1
        BNE  x_rr_by
        CALL x_rload
        TST  R1
        BNE  x_rr_ret
x_rr_by:
        LDV  R1, X_ROFF         ; octet courant
        LLI  R2, 1
        SRL  R3, R1, R2
        LI   R2, SECBUF
        ADD  R3, R3, R2
        LW   R3, 0(R3)          ; le mot qui le contient
        LLI  R2, 1
        AND  R2, R1, R2
        BNE  x_rr_lo
        LLI  R2, 8
        SRL  R3, R3, R2         ; indice pair : octet haut
x_rr_lo:
        LLI  R2, 0xFF
        AND  R4, R3, R2         ; R4 = l'octet
        ADDI R1, R1, 1          ; avance : position, octets restants
        STV  R1, X_ROFF, R2
        SUBK X_RREM, 1
        LDV  R1, X_ROFF
        LI   R2, 512
        CMP  R1, R2
        BNE  x_rr_em
        STV  R0, X_ROFF, R2     ; fin du secteur : le suivant (cluster suivant quand SECS = SPC, dans x_rload)
        STV  R0, X_HAVE, R2
        LDV  R1, X_RSEC
        ADDI R1, R1, 1
        STV  R1, X_RSEC, R2
x_rr_em:
        LDV  R1, X_MODE
        TST  R1
        BNE  x_rr_m1
        LDV  R1, X_ODD          ; mode 0 : 2 octets par mot, octet haut d'abord
        TST  R1
        BNE  x_rr_od
        LLI  R2, 8
        SLL  R1, R4, R2
        STV  R1, X_HOLD, R2
        LLI  R1, 1
        STV  R1, X_ODD, R2
        J    x_rr_lp
x_rr_od:
        LDV  R1, X_HOLD
        OR   R1, R1, R4
        STV  R0, X_ODD, R2
        J    x_rr_put
x_rr_m1:
        LLI  R2, 13             ; mode 1 : un octet par mot, CR supprimés
        CMP  R4, R2
        BEQ  x_rr_lp
        MOV  R1, R4
x_rr_put:                       ; écrit le mot R1 à la destination
        LDV  R2, X_DST
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        STV  R2, X_DST, R3
        LDV  R2, X_CNT
        ADDI R2, R2, 1
        STV  R2, X_CNT, R3
        J    x_rr_lp
x_rr_eof:
        LDV  R1, X_ODD          ; mode 0 : dernier octet seul, complété par 0
        TST  R1
        BEQ  x_rr_end
        LDV  R1, X_HOLD
        STV  R0, X_ODD, R2
        LDV  R2, X_DST
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        STV  R2, X_DST, R3
        LDV  R2, X_CNT
        ADDI R2, R2, 1
        STV  R2, X_CNT, R3
x_rr_end:
        MOV  R1, R0
x_rr_ret:
        LDV  R2, X_CNT          ; R2 = mots écrits (R1 déjà posé)
        POP  R5
        POP  R4
        POP  R7
        RET
x_rr_st:
        LI   R1, E_STATE
        J    x_rr_ret

; x_rload : charge dans SECBUF le secteur (X_RCL, X_RSEC), après être passé au cluster suivant si X_RSEC = SPC → R1 = 0 / code
x_rload:
        PUSH R7
        LDV  R1, X_RSEC
        LDV  R2, FS_SPC
        CMP  R1, R2
        BLTU x_rl_ok
        CP32 CLU, X_RCL         ; fin du cluster : suivant dans la chaîne
        CALL fat_get
        TST  R1
        BNE  x_rl_r
        CALL nxt_end
        TST  R1
        BNE  x_rl_cor           ; la chaîne s'arrête alors qu'il reste des octets
        CP32 X_RCL, NXT
        STV  R0, X_RSEC, R2
x_rl_ok:
        LI   R1, X_RCL          ; cluster 0 ou 1 : FAT incohérente
        LW   R2, 1(R1)
        TST  R2
        BNE  x_rl_g
        LW   R2, 0(R1)
        LLI  R3, 2
        CMP  R2, R3
        BLTU x_rl_cor
x_rl_g: CP32 CLU, X_RCL
        CALL clu2lba
        LDV  R2, X_RSEC
        LI   R1, LBA
        CALL m32addk
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  x_rl_r
        LLI  R1, 1
        STV  R1, X_HAVE, R2
        MOV  R1, R0
        J    x_rl_r
x_rl_cor:
        LI   R1, E_CORR
x_rl_r: POP  R7
        RET

; =============================================================================
;  Écriture en flux
;  Etat (variables du moniteur, voir fs_wr) : W_DLBA, W_DOFF, W_NEW (entrée de dossier), W_OCL (ancien contenu), W_FC (1er
;  cluster), PREV (dernier cluster), FS_LEN (octets écrits). Tout est écrit sur la carte à chaque appel (secteur partiel
;  complété par des 0), sauf l'entrée de dossier, mise à jour à la fermeture : sans fermeture l'ancien fichier reste intact.
; =============================================================================
; ---- op 8 : créer en écriture ----
x_wopen:
        PUSH R7
        PUSH R4
        PUSH R5
        STV  R0, X_WON, R2
        CALL fs_ens
        TST  R1
        BNE  x_wo_r
        CALL fsi_inv
        TST  R1
        BNE  x_wo_r
        CALL fs_find
        TST  R1
        BEQ  x_wo_ex
        LI   R2, E_NOTF
        CMP  R1, R2
        BNE  x_wo_r
        CALL fs_slot            ; nouveau fichier : une entrée libre
        TST  R1
        BNE  x_wo_r
        CLR32 W_OCL
        LLI  R1, 1
        STV  R1, W_NEW, R2
        J    x_wo_go
x_wo_ex:
        LDV  R1, FS_ATTR
        LLI  R2, 0x10
        AND  R1, R1, R2
        BEQ  x_wo_e2
        LI   R1, E_ISDIR
        J    x_wo_r
x_wo_e2:
        CP32 W_OCL, FS_CL       ; remplacement : l'ancien contenu est libéré à la fermeture
        STV  R0, W_NEW, R2
x_wo_go:
        CP32 W_DLBA, DLBA
        LDV  R1, DOFF
        STV  R1, W_DOFF, R2
        CLR32 W_FC
        CLR32 PREV
        CLR32 FS_LEN
        MOV  R4, R0             ; copie du nom FS_N → X_WN (6 mots)
x_wo_n: LI   R1, FS_N
        ADD  R1, R1, R4
        LW   R2, 0(R1)
        LI   R1, X_WN
        ADD  R1, R1, R4
        SW   R2, 0(R1)
        ADDI R4, R4, 1
        LLI  R2, 6
        CMP  R4, R2
        BNE  x_wo_n
        LLI  R1, 1
        STV  R1, X_WON, R2
        MOV  R1, R0
x_wo_r: POP  R5
        POP  R4
        POP  R7
        RET

; ---- op 9 : ajouter à la fin (R2 = source, R3 = mode, R4 = nombre d'octets) → R1 ----
x_wapp: PUSH R7
        PUSH R4
        PUSH R5
        LDV  R5, X_WON
        TST  R5
        BEQ  x_wa_st
        STV  R2, X_SRC, R5
        STV  R3, X_SMODE, R5
        STV  R0, X_SODD, R5
        STV  R4, X_N, R5
x_wa_lp:
        LDV  R1, X_N
        TST  R1
        BEQ  x_wa_ok
        CALL x_wpos             ; X_BO = taille mod 512, X_POS = secteur dans le cluster
        LDV  R1, X_BO
        TST  R1
        BNE  x_wa_rm
        LDV  R1, X_POS          ; début de secteur ; début de cluster aussi ?
        TST  R1
        BNE  x_wa_nn
        CALL x_wnew             ; oui : cluster neuf, relié à la chaîne
        TST  R1
        BNE  x_wa_r
x_wa_nn:
        CALL x_wchunk
        LDV  R1, X_C
        LI   R2, 512
        CMP  R1, R2
        BEQ  x_wa_fl            ; secteur entier : rien à effacer d'avance
        CALL x_zero
        J    x_wa_fl
x_wa_rm:                        ; fin d'un secteur déjà commencé : on le relit pour le compléter
        CALL x_wchunk
        CALL x_wlba
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  x_wa_r
x_wa_fl:
        CALL x_wfill
        CALL x_wlba
        LI   R2, SECBUF
        CALL lba_wr
        TST  R1
        BNE  x_wa_r
        LI   R1, FS_LEN         ; taille += X_C
        LDV  R2, X_C
        CALL m32addk
        LDV  R1, X_N
        LDV  R2, X_C
        SUB  R1, R1, R2
        STV  R1, X_N, R2
        J    x_wa_lp
x_wa_ok:
        MOV  R1, R0
        J    x_wa_r
x_wa_st:
        LI   R1, E_STATE
x_wa_r: POP  R5
        POP  R4
        POP  R7
        RET

; x_wpos : X_BO = FS_LEN mod 512 ; X_POS = (FS_LEN / 512) mod (secteurs par cluster)   (feuille ; détruit R1-R3)
x_wpos: LDV  R2, FS_LEN
        LI   R3, 511
        AND  R3, R2, R3
        STV  R3, X_BO, R1
        LLI  R1, 9
        SRL  R2, R2, R1
        LDV  R1, FS_SPC
        ADDI R1, R1, -1
        AND  R2, R2, R1         ; (nombre de secteurs par cluster : puissance de 2, 128 au plus : tient dans le mot bas)
        STV  R2, X_POS, R1
        RET

; x_wchunk : X_C = min(512 - X_BO, X_N)   (feuille ; détruit R1, R2)
x_wchunk:
        LI   R2, 512
        LDV  R1, X_BO
        SUB  R2, R2, R1
        LDV  R1, X_N
        CMP  R1, R2
        BGEU x_wc1
        MOV  R2, R1
x_wc1:  STV  R2, X_C, R1
        RET

; x_wlba : LBA = secteur (PREV, X_POS)
x_wlba: PUSH R7
        CP32 CLU, PREV
        CALL clu2lba
        LDV  R2, X_POS
        LI   R1, LBA
        CALL m32addk
        POP  R7
        RET

; x_zero : met SECBUF à 0 (feuille ; détruit R1, R2)
x_zero: LI   R1, SECBUF
        LI   R2, SECBUF+256
x_zr_l: SW   R0, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  x_zr_l
        RET

; x_wnew : alloue un cluster et le relie à la fin de la chaîne → PREV = ce cluster ; 1er cluster : W_FC
x_wnew: PUSH R7
        CALL alloc_one          ; CLU = cluster neuf, déjà marqué « fin de chaîne »
        TST  R1
        BNE  x_wn_r
        LI   R1, PREV
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BNE  x_wn_lk
        CP32 W_FC, CLU          ; premier cluster du fichier
        J    x_wn_set
x_wn_lk:
        CP32 T1, CLU            ; l'ancien dernier cluster pointe vers le neuf
        CP32 CLU, PREV
        CP32 NXT, T1
        CALL fat_set
        TST  R1
        BNE  x_wn_r
        CP32 CLU, T1
x_wn_set:
        CP32 PREV, CLU
        MOV  R1, R0
x_wn_r: POP  R7
        RET

; x_wfill : met X_C octets de la source dans SECBUF à partir de l'octet X_BO
x_wfill:
        PUSH R7
        PUSH R4
        PUSH R5
        LDV  R4, X_BO
        LDV  R5, X_C
        ADD  R5, R4, R5         ; R5 = indice de fin
        LLI  R1, 1
        AND  R1, R4, R1
        BEQ  x_wf_lp
        LLI  R3, 1              ; on commence sur un octet bas : on vide cet octet bas (l'octet haut est déjà là)
        SRL  R3, R4, R3
        LI   R2, SECBUF
        ADD  R3, R3, R2
        LW   R1, 0(R3)
        LLI  R2, 8
        SRL  R1, R1, R2
        SLL  R1, R1, R2
        SW   R1, 0(R3)
x_wf_lp:
        CMP  R4, R5
        BGEU x_wf_r
        CALL x_sbyte            ; R1 = octet suivant de la source
        LLI  R2, 1
        SRL  R3, R4, R2
        LI   R2, SECBUF
        ADD  R3, R3, R2         ; R3 = adresse du mot
        LLI  R2, 1
        AND  R2, R4, R2
        BNE  x_wf_od
        LLI  R2, 8
        SLL  R1, R1, R2         ; indice pair : le mot devient (octet << 8)
        SW   R1, 0(R3)
        J    x_wf_nx
x_wf_od:
        LW   R2, 0(R3)          ; indice impair : l'octet bas, déjà à 0, reçoit l'octet
        OR   R1, R1, R2
        SW   R1, 0(R3)
x_wf_nx:
        ADDI R4, R4, 1
        J    x_wf_lp
x_wf_r: POP  R5
        POP  R4
        POP  R7
        RET

; x_sbyte : R1 = octet suivant de la source (X_SRC, X_SMODE, X_SODD) (feuille ; détruit R2, R3)
x_sbyte:
        LDV  R2, X_SRC
        LW   R1, 0(R2)
        LDV  R3, X_SMODE
        TST  R3
        BNE  x_sb_c
        LDV  R3, X_SODD
        TST  R3
        BNE  x_sb_lo
        LLI  R3, 1              ; mode 0, 1er octet du mot : l'octet haut
        STV  R3, X_SODD, R2
        LLI  R2, 8
        SRL  R1, R1, R2
        RET
x_sb_lo:
        STV  R0, X_SODD, R3     ; mode 0, 2e octet : l'octet bas, puis mot suivant
x_sb_c: ADDI R2, R2, 1
        STV  R2, X_SRC, R3
        LLI  R2, 0xFF
        AND  R1, R1, R2
        RET

; ---- op 10 : fermer ----
x_wclose:
        PUSH R7
        PUSH R4
        PUSH R5                 ; même état de pile que fs_wr quand il arrive à fw_ent
        LDV  R1, X_WON
        TST  R1
        BEQ  x_wcl_st
        STV  R0, X_WON, R1
        MOV  R4, R0             ; le nom du fichier en cours d'écriture revient dans FS_N (un op 1 a pu le changer)
x_wcl_n:
        LI   R1, X_WN
        ADD  R1, R1, R4
        LW   R2, 0(R1)
        LI   R1, FS_N
        ADD  R1, R1, R4
        SW   R2, 0(R1)
        ADDI R4, R4, 1
        LLI  R2, 6
        CMP  R4, R2
        BNE  x_wcl_n
        LI   R3, M_fw_ent       ; la fin de fs_wr : met à jour le dossier (nom, taille, 1er cluster), libère l'ancien contenu, rend R1
        JALR R0, R3, 0
x_wcl_st:
        LI   R1, E_STATE
        POP  R5
        POP  R4
        POP  R7
        RET

; =============================================================================
;  Clé USB au prompt (rapport 15 §21) : « ls /usb », « cp /usb/A [/sd/B] », « cp /sd/A [/usb/B] ».
;  Le code (4 900 mots) ne tient pas en ROM : on lance USB.IMX, qui relit la ligne tapée dans BUF, fait la commande et revient.
; =============================================================================
; ---- LS [/usb] : la clé si l'argument est /usb ou /usb/…, sinon la carte SD comme avant ----
x_ls:   MOV  R2, R4
x_ls_s: LW   R1, 0(R2)
        LLI  R3, 0x20
        CMP  R1, R3
        BNE  x_ls_c
        ADDI R2, R2, 1
        J    x_ls_s
x_ls_c: LI   R3, x_ls_t         ; compare à « /usb » (majuscules et minuscules : OU 0x20)
x_ls_l: LW   R5, 0(R3)
        TST  R5
        BEQ  x_ls_e
        LW   R1, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        PUSH R3
        LLI  R3, 0x20
        OR   R1, R1, R3
        POP  R3
        CMP  R1, R5
        BEQ  x_ls_l
x_ls_d: LI   R3, M_cmd_ls       ; autre chose : la carte SD
        JALR R0, R3, 0
x_ls_e: LW   R1, 0(R2)          ; après « /usb » : fin, espace ou « / »
        TST  R1
        BEQ  x_usb
        LLI  R3, 0x20
        CMP  R1, R3
        BEQ  x_usb
        LLI  R3, 0x2F
        CMP  R1, R3
        BNE  x_ls_d

; ---- CP … et LS /usb : lance USB.IMX (message clair s'il manque ; les autres erreurs sont dites par cmd_run) ----
x_usb:  LI   R1, x_usb_n
        CALL fs_pname
        CALL fs_ens
        TST  R1
        BNE  x_us_g
        CALL fs_find
        LI   R2, E_NOTF
        CMP  R1, R2
        BNE  x_us_g
        LI   R1, x_usb_m
        CALL x_puts
        J    x_us_m
x_us_g: LI   R4, x_usb_n
        LI   R3, M_cmd_run
        JALR R0, R3, 0
x_us_m: LI   R3, M_main
        JALR R0, R3, 0
x_ls_t:  .string "/usb"
x_usb_n: .string " usb.imx"
x_usb_m: .string "il faut USB.IMX sur la carte SD\r"

; =============================================================================
;  Démarrage automatique (contrat 06 d'Irchystem §7). init du moniteur saute ici (EXT_BOOT) une fois le message d'accueil écrit.
;  On écrit l'invite tout de suite (un banc ou im1send qui attend « > » peut taper), puis on attend 1 s (TIMER_MS) :
;    - un octet arrive sur l'UART : on le LAISSE dans la FIFO, readline le lira (im1send marche comme avant) ;
;    - une touche est appuyée (Échap ou une autre) : l'événement reste lui aussi dans la FIFO du clavier, readline le lira
;      (Échap seule y est ignorée ; une commande tapée au clavier juste après l'invite n'est pas perdue, cf. tb_top_sansusb) ;
;    - Échap est tenue (TOUCHES, mot 2 bit 9 ; enfoncée dès le reset par exemple) ;
;  dans ces trois cas le moniteur garde la main : readline (m_rl), l'invite est déjà là. Au bout de 1 s : IRCHYS.IMX sur la
;  carte → « RUN IRCHYS.IMX » écrit dans BUF et à l'écran, puis cmd_run comme si on l'avait tapé ; pas de carte, pas de FAT32
;  ou pas de fichier → readline, sans message.
; =============================================================================
.equ X_TMS,    0xF020         ; TIMER_MS
.equ X_TOUCH2, 0xF00A         ; TOUCHES, mot 2 : codes HID 0x20-0x2F (Échap = 0x29 → bit 9)
x_boot: LI   R1, M_msg_prompt
        CALL x_puts
        LI   R2, X_TMS
        LW   R5, 0(R2)          ; R5 = heure du début (x_puts est passé avant : il détruit R5)
x_bt_l: ADDI R3, R0, 1
        LI   R2, UART_STATUS
        LW   R1, 0(R2)
        AND  R1, R1, R3
        BNE  x_bt_m             ; un octet attend sur l'UART : le moniteur garde la main (l'octet reste pour readline)
        LI   R2, KBD_STATUS
        LW   R1, 0(R2)
        AND  R1, R1, R3
        BNE  x_bt_m             ; une touche (Échap ou autre) : le moniteur garde la main, l'événement reste pour readline
        LI   R2, X_TOUCH2
        LW   R1, 0(R2)
        LI   R3, 0x0200
        AND  R1, R1, R3
        BNE  x_bt_m             ; Échap tenue
        LI   R2, X_TMS
        LW   R1, 0(R2)
        SUB  R1, R1, R5         ; millisecondes écoulées
        LI   R3, 1000
        CMP  R1, R3
        BLTU x_bt_l
        LI   R1, x_bt_r+3       ; « IRCHYS.IMX » est-il sur la carte ? (rien n'est écrit à l'écran)
        CALL fs_pname
        CALL fs_ens
        TST  R1
        BNE  x_bt_m
        CALL fs_find
        TST  R1
        BNE  x_bt_m
        LI   R2, x_bt_r         ; « RUN IRCHYS.IMX » dans BUF, comme une ligne tapée
        LI   R3, BUF
x_bt_c: LW   R1, 0(R2)
        SW   R1, 0(R3)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        TST  R1
        BNE  x_bt_c
        LI   R1, x_bt_r
        CALL x_puts             ; et à l'écran (et sur l'UART), à la suite de l'invite
        LLI  R1, 13
        CALL x_putc
        LI   R4, BUF+3          ; reste de la ligne après « RUN », comme main le passe à cmd_run
        LI   R3, M_cmd_run
        JALR R0, R3, 0
x_bt_m: LI   R3, M_m_rl
        JALR R0, R3, 0
x_bt_r: .string "RUN IRCHYS.IMX"

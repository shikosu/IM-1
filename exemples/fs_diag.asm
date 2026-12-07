; =============================================================================
;  fs_diag.asm : DIAGNOSTIC de la lecture d'un fichier par l'API du moniteur (jump table 0x15)
;
;  Pour chaque fichier (CLAVIER.IMX, VI.IMX, CUBE_MV.IMX), affiche ce que repond l'API sur la carte reelle :
;    nom=  code du montage/nom (0000 = ok)       taille= octets du fichier (poids faible / poids fort)
;    lire= code de la lecture (0000 = ok)       mots= nombre de mots ecrits en RAM (octets / 2)
;    w0=   1er mot lu (= adresse de chargement)  s1a/s1b= mots a la fin du 1er secteur (0x30FF) et au debut du 2e (0x3100)
;    fin=  dernier mot lu
;  Valeurs attendues : CLAVIER 020C/0000, mots 0106 ; VI 114C/0000, mots 08A6 ; CUBE_MV 0C56/0000, mots 062B.
;  Lancement : python3 outils/im1send.py exemples/fs_diag.asm -p /dev/cu.usbserial-XXXX1
; =============================================================================
.org 0x1100
.equ DEST, 0x3000

        PUSH R7
        LI   R1, m_titre
        CALL ps
        LI   R1, n_clavier
        CALL diag
        LI   R1, n_vi
        CALL diag
        LI   R1, n_cube
        CALL diag
        LI   R1, m_fin
        CALL ps
        POP  R7
        RET

; ---- diag : R1 = nom du fichier (1 caractere par mot, fini par 0) ----
diag:   PUSH R7
        LI   R2, vars
        SW   R1, 0(R2)            ; vars+0 = nom
        LI   R1, m_nl
        CALL ps
        LI   R2, vars
        LW   R2, 0(R2)
        LLI  R1, 1                ; op 1 : nom
        LLI  R5, 0x15
        JALR R7, R5, 0
        MOV  R2, R1
        LI   R1, m_nom
        CALL show
        LLI  R1, 2                ; op 2 : taille -> R2 = poids faible, R3 = poids fort
        LLI  R5, 0x15
        JALR R7, R5, 0
        LI   R5, vars
        SW   R1, 1(R5)
        SW   R2, 2(R5)
        SW   R3, 3(R5)
        LI   R1, m_tai
        LI   R5, vars
        LW   R2, 2(R5)
        CALL show
        LI   R1, m_slash
        LI   R5, vars
        LW   R2, 3(R5)
        CALL show
        LI   R1, m_av
        CALL ps
        CALL dmp
        LI   R2, DEST             ; op 3 : lire (R2 = destination, R3 = 0 : 2 octets par mot, R4 = limite haute)
        LLI  R3, 0
        LI   R4, 0x7000
        LLI  R1, 3
        LLI  R5, 0x15
        JALR R7, R5, 0
        LI   R5, vars
        SW   R1, 4(R5)
        SW   R2, 5(R5)
        LI   R1, m_lire
        LI   R5, vars
        LW   R2, 4(R5)
        CALL show
        LI   R1, m_mots
        LI   R5, vars
        LW   R2, 5(R5)
        CALL show
        LI   R1, m_w0
        LI   R5, DEST
        LW   R2, 0(R5)
        CALL show
        LI   R1, m_s1a
        LI   R5, 0x30FF
        LW   R2, 0(R5)
        CALL show
        LI   R1, m_s1b
        LI   R5, 0x3100
        LW   R2, 0(R5)
        CALL show
        LI   R1, m_fin2
        LI   R5, vars
        LW   R2, 5(R5)            ; dernier mot = DEST + mots - 1
        LI   R3, DEST
        ADD  R2, R2, R3
        LW   R2, -1(R2)
        CALL show
        LI   R1, m_nl
        CALL ps
        LI   R1, m_ap
        CALL ps
        CALL dmp
        LI   R1, m_seci            ; variables internes du moniteur apres la lecture
        LI   R5, 0x7EE1
        CALL peek
        LI   R1, m_lba
        LI   R5, 0x7EB5
        CALL peek
        LI   R1, m_slash
        LI   R5, 0x7EB6
        CALL peek
        LI   R1, m_src
        LI   R5, 0x7EDB
        CALL peek
        LI   R1, m_sb0
        LI   R5, 0x7C00            ; SECBUF = dernier secteur lu (le 2e du fichier)
        CALL peek
        LI   R1, m_sb1
        LI   R5, 0x7C01
        CALL peek
        LI   R1, m_r0
        LI   R5, 0x3100
        CALL peek
        LI   R1, m_r1
        LI   R5, 0x3101
        CALL peek
        POP  R7
        RET

; ---- dmp : affiche les variables du systeme de fichiers (SH, SPC, DAT, FS_CL, CLU) ----
dmp:    PUSH R7
        LI   R1, m_sh
        LI   R5, 0x7EA1
        CALL peek
        LI   R1, m_spc
        LI   R5, 0x7EA2
        CALL peek
        LI   R1, m_dat
        LI   R5, 0x7EA7
        CALL peek
        LI   R1, m_slash
        LI   R5, 0x7EA8
        CALL peek
        LI   R1, m_fcl
        LI   R5, 0x7EC8
        CALL peek
        LI   R1, m_slash
        LI   R5, 0x7EC9
        CALL peek
        LI   R1, m_clu
        LI   R5, 0x7EB7
        CALL peek
        LI   R1, m_slash
        LI   R5, 0x7EB8
        CALL peek
        LI   R1, m_nl
        CALL ps
        POP  R7
        RET

; ---- peek : R1 = texte, R5 = adresse -> affiche le texte puis le mot lu a cette adresse ----
peek:   PUSH R7
        LW   R2, 0(R5)
        CALL show
        POP  R7
        RET

; ---- show : R1 = texte, R2 = valeur -> affiche le texte puis la valeur en hexa, puis une espace ----
show:   PUSH R7
        LI   R3, vars
        SW   R2, 7(R3)
        CALL ps
        LI   R3, vars
        LW   R1, 7(R3)
        CALL ph
        LLI  R1, 32
        CALL pc
        POP  R7
        RET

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

m_titre: .string "fs_diag : lecture de fichiers par l'API 0x15\r"
m_nl:    .string "\r"
m_nom:   .string "nom="
m_tai:   .string "taille="
m_slash: .string "/"
m_lire:  .string "lire="
m_mots:  .string "mots="
m_w0:    .string "w0="
m_s1a:   .string "s1a="
m_s1b:   .string "s1b="
m_fin2:  .string "fin="
m_av:    .string "\ravant : "
m_ap:    .string "\rapres : "
m_sh:    .string "sh="
m_spc:   .string "spc="
m_dat:   .string "dat="
m_fcl:   .string "cl="
m_clu:   .string "clu="
m_seci:  .string "seci="
m_lba:   .string "lba="
m_src:   .string "src="
m_sb0:   .string "buf0="
m_sb1:   .string "buf1="
m_r0:    .string "ram3100="
m_r1:    .string "ram3101="
m_fin:   .string "\rfin du diagnostic\r"
n_clavier: .word 99, 108, 97, 118, 105, 101, 114, 46, 105, 109, 120, 0
n_vi:      .word 118, 105, 46, 105, 109, 120, 0
n_cube:    .word 99, 117, 98, 101, 95, 109, 118, 46, 105, 109, 120, 0
vars:   .word 0, 0, 0, 0, 0, 0, 0, 0

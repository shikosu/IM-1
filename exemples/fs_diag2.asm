; =============================================================================
;  fs_diag2.asm : qui abime la variable CLU (adresse 0x7EB7) ?
;  On prepare CLU = 0x000E et LBA = 0x7E76, puis on appelle les routines du moniteur une par une
;  en affichant CLU apres chaque appel. Valeurs attendues (emulateur) : CLU reste 000E partout.
;  Lancement : python3 outils/im1send.py exemples/fs_diag2.asm -p /dev/cu.usbserial-XXXX1
; =============================================================================
.org 0x1100
.equ CLU,   0x7EB7
.equ LBA,   0x7EB5
.equ SECBUF, 0x7C00

        PUSH R7
        LI   R1, m_titre
        CALL ps
        LLI  R1, 0                ; op 0 : monter la carte
        LLI  R5, 0x15
        JALR R7, R5, 0
        CALL prep
        LI   R1, m_init
        CALL etat
        ; --- 1) lecture d'un secteur par lba_rd (0x045E) ---
        LI   R2, SECBUF
        LI   R5, 0x045E
        JALR R7, R5, 0
        LI   R1, m_rd1
        CALL etat
        ; --- 2) 2e lecture du meme secteur ---
        LI   R2, SECBUF
        LI   R5, 0x045E
        JALR R7, R5, 0
        LI   R1, m_rd2
        CALL etat
        ; --- 3) lecture du secteur suivant (LBA + 1) ---
        LI   R2, LBA
        LW   R1, 0(R2)
        ADDI R1, R1, 1
        SW   R1, 0(R2)
        LI   R2, SECBUF
        LI   R5, 0x045E
        JALR R7, R5, 0
        LI   R1, m_rd3
        CALL etat
        ; --- 4) API op 1 (nom) : cherche un fichier dans le repertoire ---
        LI   R2, n_clavier
        LLI  R1, 1
        LLI  R5, 0x15
        JALR R7, R5, 0
        LI   R1, m_nom
        CALL etat
        LLI  R1, 2                ; op 2 : taille (fait la recherche dans le repertoire)
        LLI  R5, 0x15
        JALR R7, R5, 0
        LI   R1, m_tai
        CALL etat
        LI   R1, m_fin
        CALL ps
        POP  R7
        RET

; prep : CLU = 0x000E (2 mots), LBA = 0x7E76 (2 mots)
prep:   LI   R2, CLU
        LLI  R1, 14
        SW   R1, 0(R2)
        SW   R0, 1(R2)
        LI   R2, LBA
        LI   R1, 0x7E76
        SW   R1, 0(R2)
        SW   R0, 1(R2)
        RET

; etat : R1 = texte -> affiche "texte clu=xxxx lba=xxxx"
etat:   PUSH R7
        CALL ps
        LI   R1, m_clu
        CALL ps
        LI   R2, CLU
        LW   R1, 0(R2)
        CALL ph
        LI   R1, m_lba
        CALL ps
        LI   R2, LBA
        LW   R1, 0(R2)
        CALL ph
        LLI  R1, 13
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

m_titre: .string "fs_diag2 : qui abime CLU ?\r"
m_init:  .string "init        "
m_rd1:   .string "apres rd 1  "
m_rd2:   .string "apres rd 2  "
m_rd3:   .string "apres rd 3  "
m_nom:   .string "apres nom   "
m_tai:   .string "apres taille"
m_clu:   .string "clu="
m_lba:   .string " lba="
m_fin:   .string "fin\r"
n_clavier: .word 99, 108, 97, 118, 105, 101, 114, 46, 105, 109, 120, 0

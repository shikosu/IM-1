; =============================================================================
;  fs_diag3.asm : qui abime la variable CLU (adresse 0x7EB7) ?
;  On prepare CLU = 0x0002, puis on appelle les routines internes du moniteur de la recherche d'un fichier
;  (clu2lba, dir_open, dir_next, de_kind, de_word, de_match) en affichant CLU apres chaque appel.
;  Lancement : python3 outils/im1send.py exemples/fs_diag3.asm -p /dev/cu.usbserial-XXXX1
; =============================================================================
.org 0x1100
.equ CLU,   0x7EB7
.equ LBA,   0x7EB5

        PUSH R7
        LI   R1, m_titre
        CALL ps
        LLI  R1, 0                ; op 0 : monter la carte
        LLI  R5, 0x15
        JALR R7, R5, 0
        LI   R2, n_clavier        ; op 1 : nom -> FS_N
        LLI  R1, 1
        LLI  R5, 0x15
        JALR R7, R5, 0
        LI   R2, CLU
        LLI  R1, 2
        SW   R1, 0(R2)
        SW   R0, 1(R2)
        LI   R1, m_init
        CALL etat
        LI   R5, 0x05C5            ; clu2lba
        JALR R7, R5, 0
        LI   R1, m_a
        CALL etat
        LI   R5, 0x066F            ; dir_open
        JALR R7, R5, 0
        LI   R1, m_b
        CALL etat
        LI   R5, 0x0681            ; dir_next1
        JALR R7, R5, 0
        LI   R1, m_c
        CALL etat
        LI   R5, 0x0681            ; dir_next2
        JALR R7, R5, 0
        LI   R1, m_d
        CALL etat
        LI   R5, 0x06EF            ; de_kind
        JALR R7, R5, 0
        LI   R1, m_e
        CALL etat
        LLI  R1, 13
        LI   R5, 0x06D2            ; de_word
        JALR R7, R5, 0
        LI   R1, m_f
        CALL etat
        LI   R5, 0x0710            ; de_match
        JALR R7, R5, 0
        LI   R1, m_g
        CALL etat
        LI   R1, m_fin
        CALL ps
        POP  R7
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

m_titre: .string "fs_diag3 : quelle routine abime CLU ?\r"
m_init:  .string "init         "
m_a:     .string "clu2lba      "
m_b:     .string "dir_open     "
m_c:     .string "dir_next1    "
m_d:     .string "dir_next2    "
m_e:     .string "de_kind      "
m_f:     .string "de_word      "
m_g:     .string "de_match     "
m_clu:   .string "clu="
m_lba:   .string " lba="
m_fin:   .string "fin\r"
n_clavier: .word 99, 108, 97, 118, 105, 101, 114, 46, 105, 109, 120, 0

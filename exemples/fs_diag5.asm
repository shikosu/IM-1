; =============================================================================
;  fs_diag5.asm : qui abime la variable CLU (adresse 0x7EB7) ?
;  On prepare CLU = 0x0002, puis on appelle les routines internes du moniteur de la recherche d'un fichier
;  (clu2lba, dir_open, dir_next, de_kind, de_word, de_match) en affichant CLU apres chaque appel.
;  Lancement : python3 outils/im1send.py exemples/fs_diag5.asm -p /dev/cu.usbserial-XXXX1
; =============================================================================
.org 0x1100
.equ CLU,   0x7EB7
.equ LBA,   0x7EB5
.equ DCLU,  0x7EBF
.equ DLBA,  0x7EC4
.equ SECBUF, 0x7C00
.equ DIDX,  0x7EC2
.equ DSEC,  0x7EC1
.equ DOFF,  0x7EC3
.equ FS_SPC, 0x7EA2

        PUSH R7
        LI   R1, m_titre
        CALL ps
        LLI  R1, 0                ; op 0 : monter la carte
        LLI  R5, 0x15
        JALR R7, R5, 0
        LI   R2, CLU
        LLI  R1, 2
        SW   R1, 0(R2)
        SW   R0, 1(R2)
        LI   R1, m_init
        CALL etat
        LI   R5, 0x066F            ; dir_open
        JALR R7, R5, 0
        LI   R1, m_a
        CALL etat
        ; ---- debut de dir_next : DIDX += 1 ; secteur suivant ----
        LI   R1, DIDX
        LW   R1, 0(R1)
        ADDI R1, R1, 1
        LI   R2, DIDX
        SW   R1, 0(R2)
        LLI  R2, 16
        CMP  R1, R2
        LI   R1, DSEC
        LW   R1, 0(R1)
        ADDI R1, R1, 1
        LI   R2, FS_SPC
        LW   R2, 0(R2)
        CMP  R1, R2
        LI   R2, DSEC
        SW   R1, 0(R2)
        LI   R1, m_b
        CALL etat
        ; ---- milieu : CP32 CLU,DCLU ; clu2lba ; m32addk ; CP32 DLBA,LBA ; lba_rd ----
        LI   R1, CLU
        LI   R2, DCLU
        LI   R5, 0x03E1
        JALR R7, R5, 0
        LI   R5, 0x05C5
        JALR R7, R5, 0
        LI   R2, DSEC
        LW   R2, 0(R2)
        LI   R1, LBA
        LI   R5, 0x03F6
        JALR R7, R5, 0
        LI   R1, DLBA
        LI   R2, LBA
        LI   R5, 0x03E1
        JALR R7, R5, 0
        LI   R2, SECBUF
        LI   R5, 0x045E
        JALR R7, R5, 0
        LI   R1, m_c
        CALL etat
        ; ---- fin de dir_next : DIDX = 0 ; DOFF = DIDX * 16 ----
        LI   R2, DIDX
        SW   R0, 0(R2)
        LI   R1, DIDX
        LW   R1, 0(R1)
        LLI  R2, 4
        SLL  R1, R1, R2
        LI   R2, DOFF
        SW   R1, 0(R2)
        LI   R1, m_d
        CALL etat
        ; ---- pour comparer : le VRAI dir_next (0x0681) apres un nouveau dir_open ----
        LI   R2, CLU
        LLI  R1, 2
        SW   R1, 0(R2)
        SW   R0, 1(R2)
        LI   R5, 0x066F
        JALR R7, R5, 0
        LI   R1, m_e
        CALL etat
        LI   R5, 0x0681
        JALR R7, R5, 0
        LI   R1, m_f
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

m_titre: .string "fs_diag5 : copie de dir_next, morceau par morceau\r"
m_init:  .string "init         "
m_a:     .string "dir_open     "
m_b:     .string "debut        "
m_c:     .string "milieu       "
m_d:     .string "fin          "
m_e:     .string "2e dir_open  "
m_f:     .string "VRAI dir_next"
m_clu:   .string " clu="
m_lba:   .string " lba="
m_fin:   .string "fin\r"

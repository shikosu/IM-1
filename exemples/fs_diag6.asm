; =============================================================================
;  fs_diag6.asm : qui abime la variable CLU (adresse 0x7EB7) ?
;  On prepare CLU = 0x0002, puis on appelle les routines internes du moniteur de la recherche d'un fichier
;  (clu2lba, dir_open, dir_next, de_kind, de_word, de_match) en affichant CLU apres chaque appel.
;  Lancement : python3 outils/im1send.py exemples/fs_diag6.asm -p /dev/cu.usbserial-XXXX1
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
        CALL dn_copy               ; copie de dir_next qui tourne dans la RAM (avec ses branchements)
        LI   R1, m_b
        CALL etat
        LI   R2, CLU               ; on remet CLU = 2 et on rejoue le VRAI dir_next
        LLI  R1, 2
        SW   R1, 0(R2)
        SW   R0, 1(R2)
        LI   R5, 0x066F
        JALR R7, R5, 0
        LI   R5, 0x0681
        JALR R7, R5, 0
        LI   R1, m_c
        CALL etat
        LI   R1, m_fin
        CALL ps
        POP  R7
        RET

; dn_copy : meme code que dir_next (adresse 0x0681 du moniteur), mais place en RAM
dn_copy: PUSH R7
        LI   R1, DIDX
        LW   R1, 0(R1)
        ADDI R1, R1, 1
        LI   R2, DIDX
        SW   R1, 0(R2)
        LLI  R2, 16
        CMP  R1, R2
        BLTU dc_have
        LI   R1, DSEC
        LW   R1, 0(R1)
        ADDI R1, R1, 1
        LI   R2, FS_SPC
        LW   R2, 0(R2)
        CMP  R1, R2
        BLTU dc_sec
        J    dc_ret              ; (cas non utilise ici)
dc_sec: LI   R2, DSEC
        SW   R1, 0(R2)
        LI   R1, CLU
        LI   R2, DCLU
        LI   R5, 0x03E1          ; m32cp
        JALR R7, R5, 0
        LI   R5, 0x05C5          ; clu2lba
        JALR R7, R5, 0
        LI   R2, DSEC
        LW   R2, 0(R2)
        LI   R1, LBA
        LI   R5, 0x03F6          ; m32addk
        JALR R7, R5, 0
        LI   R1, DLBA
        LI   R2, LBA
        LI   R5, 0x03E1          ; m32cp
        JALR R7, R5, 0
        LI   R2, SECBUF
        LI   R5, 0x045E          ; lba_rd
        JALR R7, R5, 0
        TST  R1
        BNE  dc_ret
        LI   R2, DIDX
        SW   R0, 0(R2)
dc_have: LI   R1, DIDX
        LW   R1, 0(R1)
        LLI  R2, 4
        SLL  R1, R1, R2
        LI   R2, DOFF
        SW   R1, 0(R2)
        MOV  R1, R0
dc_ret: POP  R7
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

m_titre: .string "fs_diag6 : copie exacte de dir_next dans la RAM\r"
m_init:  .string "init         "
m_a:     .string "dir_open     "
m_b:     .string "copie en RAM  "
m_c:     .string "VRAI dir_next"
m_clu:   .string " clu="
m_lba:   .string " lba="
m_fin:   .string "fin\r"

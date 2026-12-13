; =============================================================================
;  usb_fat_sim.asm : programme du banc tb_usb7 (rapport 15, etape 7) : le CODE FAT32 REEL de exemples/usb.asm (lecture de secteurs par
;  les registres DSK_*, montage, repertoire, FAT, lecture d'un fichier), sans le moniteur. FICHIER GENERE par outils/mk_usb.py.
;  Place en 0x0000 A LA PLACE du moniteur. Resultats en RAM (0x0F80...), puis HALT :
;    0x0F80 code du montage (0 = bon)      0x0F81 secteurs par cluster      0x0F82 cluster de la racine (poids faible)
;    0x0F83/84 1er secteur de donnees      0x0F85 1er secteur de la partition (poids faible)      0x0F86 1er secteur de la FAT (poids faible)
;    0x0F88 nombre d'entrees (fichiers et dossiers) de la racine, 0x0F89 empreinte de leurs 6 premiers mots (voir rot_xor)
;    0x0F90... fichier 1, 0x0F98... fichier 2 : [code, taille lo, taille hi, octets lus lo, hi, empreinte du contenu]    0x0FA0 = 0xD0E6 : fini
;  empreinte : S = 0 ; pour chaque mot w (2 octets, octet haut d'abord ; fichier de taille impaire : octet bas = 0) : S = rot_gauche_1(S) XOR w
; =============================================================================
.org 0x0000
.equ S_SLOT, 0x2EB0
.equ S_CNT,  0x2EB1
.equ RES,    0x0F80

sim_main:
        LI   R6, 0x7F00
        CALL fs_ens
        LI   R2, RES
        SW   R1, 0(R2)
        LDV  R1, FS_SPC
        STV  R1, 0x0F81, R2
        LDV  R1, FS_ROOT
        STV  R1, 0x0F82, R2
        LDV  R1, FS_DAT
        STV  R1, 0x0F83, R2
        LI   R1, FS_DAT
        LW   R1, 1(R1)
        STV  R1, 0x0F84, R2
        LDV  R1, PART
        STV  R1, 0x0F85, R2
        LDV  R1, FS_FAT
        STV  R1, 0x0F86, R2
        ; ---- la racine : nombre d'entrees et empreinte
        STV  R0, S_CNT, R2
        CALL dir_open
        MOV  R4, R0
sl_l:   CALL dir_next
        TST  R1
        BNE  sl_d                 ; fin du repertoire (ou erreur)
        CALL de_kind
        TST  R1
        BEQ  sl_d
        ADDI R2, R1, -3
        BEQ  sl_k
        ADDI R2, R1, -4
        BNE  sl_l
sl_k:   LDV  R1, S_CNT
        ADDI R1, R1, 1
        STV  R1, S_CNT, R2
        MOV  R5, R0
sl_w:   MOV  R1, R5
        CALL de_word
        LLI  R2, 15               ; S = rot_gauche_1(S) XOR mot
        SRL  R2, R4, R2
        ADD  R4, R4, R4
        OR   R4, R4, R2
        XOR  R4, R4, R1
        ADDI R5, R5, 1
        ADDI R2, R5, -6
        BNE  sl_w
        J    sl_l
sl_d:   LDV  R1, S_CNT
        STV  R1, 0x0F88, R2
        STV  R4, 0x0F89, R2
        ; ---- deux fichiers
        LI   R1, n_f1
        LI   R2, 0x0F90
        CALL fsum
        LI   R1, n_f2
        LI   R2, 0x0F98
        CALL fsum
        LI   R1, 0xD0E6
        STV  R1, 0x0FA0, R2
        HALT

; fsum : R1 = nom (1 caractere par mot), R2 = zone de resultats (6 mots)
fsum:   PUSH R7
        PUSH R4
        PUSH R5
        LI   R3, 0xEEEE           ; « pas fini » tant que le code n'est pas ecrit
        SW   R3, 0(R2)
        STV  R2, S_SLOT, R3
        CALL fs_pname
        TST  R1
        BNE  fz_x
        CALL fs_find
        TST  R1
        BNE  fz_x
        LDV  R2, S_SLOT
        LDV  R1, FS_SIZE
        SW   R1, 1(R2)
        LI   R1, FS_SIZE
        LW   R1, 1(R1)
        SW   R1, 2(R2)
        CALL ur_open
        CLR32 U_TOT
        MOV  R4, R0
fz_l:   LI   R2, CHB
        CALL ur_chunk
        TST  R1
        BNE  fz_x
        LDV  R1, U_CH
        TST  R1
        BEQ  fz_d
        LDV  R2, U_CH
        LI   R1, U_TOT
        CALL m32addk
        LDV  R1, U_CH
        ADDI R1, R1, 1
        LLI  R2, 1
        SRL  R5, R1, R2           ; mots du morceau
        LI   R3, CHB
fz_s:   LW   R1, 0(R3)
        LLI  R2, 15               ; S = rot_gauche_1(S) XOR mot
        SRL  R2, R4, R2
        ADD  R4, R4, R4
        OR   R4, R4, R2
        XOR  R4, R4, R1
        ADDI R3, R3, 1
        ADDI R5, R5, -1
        BNE  fz_s
        J    fz_l
fz_d:   LDV  R2, S_SLOT
        LI   R1, U_TOT
        LW   R3, 0(R1)
        SW   R3, 3(R2)
        LW   R3, 1(R1)
        SW   R3, 4(R2)
        SW   R4, 5(R2)
        SW   R0, 0(R2)
        J    fz_r
fz_x:   LDV  R2, S_SLOT
        SW   R1, 0(R2)
fz_r:   POP  R5
        POP  R4
        POP  R7
        RET

putc:   RET                       ; (pd32 du code FAT32 : jamais appelee ici)
n_f1:   .string "A.BIN"
n_f2:   .string "FRAG.BIN"

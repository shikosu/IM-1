; =============================================================================
;  usb_fat_wsim.asm : programme du banc tb_usb8 (rapport 15, etape 8) : le CODE FAT32 REEL d'ECRITURE de exemples/usb.asm (kw_wopen, kw_wapp,
;  kw_wclose : allocation de clusters, FAT en double, entree de dossier) ecrit un fichier sur une cle FAT32 par les registres DSK_*,
;  sans le moniteur. FICHIER GENERE par outils/mk_usb.py. Place en 0x0000 A LA PLACE du moniteur. Resultats en RAM, puis HALT :
;    0x0F80 montage   0x0F81 kw_wopen(NEW.BIN)   0x0F82 kw_wapp 4096 octets   0x0F83 kw_wapp 905 octets   0x0F84 kw_wclose
;    0x0F85 kw_wopen(A.BIN existant) : attendu E_EXIST = 0x100A
;    0x0F90... NEW.BIN relu, 0x0F98... A.BIN relu (intact) : [code, taille lo, taille hi, octets lus lo, hi, empreinte]     0x0FA0 = 0xD0E6 : fini
;  contenu de NEW.BIN : mots 0x5A5A + 7*i (i = 0..2047), octet haut d'abord, 4096 octets puis les 905 premiers octets du meme motif
; =============================================================================
.org 0x0000
.equ S_SLOT, 0x2EB0
.equ RES,    0x0F80

sim_main:
        LI   R6, 0x7F00
        LI   R2, CHB              ; motif
        LI   R3, 0x5A5A
        LI   R4, 2048
pat:    SW   R3, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, 7
        ADDI R4, R4, -1
        BNE  pat
        CALL fs_ens
        LI   R2, RES
        SW   R1, 0(R2)
        LI   R1, n_new
        CALL fs_pname
        CALL t_wopen
        STV  R1, 0x0F81, R2
        LI   R2, CHB
        LLI  R3, 0
        LI   R4, 4096
        CALL t_wapp
        STV  R1, 0x0F82, R2
        LI   R2, CHB
        LLI  R3, 0
        LI   R4, 905
        CALL t_wapp
        STV  R1, 0x0F83, R2
        CALL t_wclose
        STV  R1, 0x0F84, R2
        LI   R1, n_f2
        CALL fs_pname
        CALL t_wopen
        STV  R1, 0x0F85, R2
        LI   R1, n_new
        LI   R2, 0x0F90
        CALL fsum
        LI   R1, n_f1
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
n_new:  .string "NEW.BIN"
n_f1:   .string "A.BIN"
n_f2:   .string "A.BIN"

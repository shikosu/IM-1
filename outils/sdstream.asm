; =============================================================================
;  sdstream.asm — lecture d'un fichier de la carte SD EN FLUX, par mots (SD_WORD + CMD18), et appels au moniteur.
;
;  Fragment à inclure (.include "../outils/sdstream.asm") A LA FIN d'un programme .IMX qui définit avant :
;    - les .equ de play.asm : VB, SDB, FATBUF, EXT, EXTEND, FS_SH, FS_FAT, FS_DAT, FS_CL, IO, VRAM, VARS, CURPOS,
;      les décalages de variables WLEFT, ACTIVE, EN, EXTP, ERR, FC, CL, SC, NCL, T0, GUARD, les codes E_C17, E_TOK, E_C18, E_FRAG, E_FAT ;
;    - R4 = VB et R5 = SDB (jamais modifiés), R6 = pile.
;  Mode d'emploi : le programme demande au moniteur où est le fichier (API 0x15, opérations 0 à 2), met SD_CTRL à 3, appelle
;  rdb puis build (qui remplit la table des morceaux contigus EXT), pose EXTP = EXT, puis lit avec getw (un mot par appel).
;  Routines : getw rdw nextsec rdb xfer sdcmd stop12 waittok rdsec build close shl_sh fatnext swap
;            api putc puts phex pdec textscr
;
;  Ce texte est COPIÉ mot pour mot de exemples/play.asm (lignes « lecture du fichier en flux » à textscr), qui est validé
;  sur la carte (Bad Apple, 5 décembre 2026). play.asm n'est pas modifié : il garde sa propre copie.
; =============================================================================
; ============================================================ lecture du fichier en flux
.equ SS_TMS, 0xF020               ; TIMER_MS : les attentes de la carte se comptent en millisecondes (même durée sur les deux cœurs du CPU)
; getw : mot suivant du fichier → R1. Détruit R2 seulement (R3 est préservé).
; En fin de fichier ou après une erreur : R1 = 0xC000 (marque de fin), à chaque appel.
getw:   LW   R1, WLEFT(R4)
        ADDI R1, R1, -1
        BLT  gw_new
        SW   R1, WLEFT(R4)
gw_rd:  LW   R2, 2(R5)            ; attend la fin de l'échange de 16 bits en cours
        TST  R2
        BNE  gw_rd
        LW   R1, 3(R5)            ; SD_WORD : le mot… et le suivant part tout de suite
        RET
gw_new: PUSH R7
        PUSH R3
        CALL nextsec
        POP  R3
        POP  R7
        TST  R1
        BEQ  gw_rd
        LI   R1, 0xC000
        RET

; rdw : lit 2 octets un par un par SD_DATA → R1 = mot (octet haut d'abord). Détruit R2.
; (sert seulement à lire la FAT ; le flux du fichier passe par SD_WORD, 2 fois plus rapide)
rdw:    LLI  R1, 0xFF
        SW   R1, 1(R5)
rw_1:   LW   R2, 2(R5)
        TST  R2
        BNE  rw_1
        LW   R2, 1(R5)
        SW   R1, 1(R5)
        LLI  R1, 8
        SLL  R2, R2, R1
rw_2:   LW   R1, 2(R5)
        TST  R1
        BNE  rw_2
        LW   R1, 1(R5)
        OR   R1, R1, R2
        RET

; nextsec : passe au secteur suivant du flux → R1 = 0 (prêt : WLEFT = 255, le 1er mot reste à lire),
; sinon fin du fichier / erreur. Détruit R1-R3.
nextsec:
        PUSH R7
        LW   R1, ERR(R4)
        TST  R1
        BNE  ns_no
        LW   R1, ACTIVE(R4)
        TST  R1
        BEQ  ns_ext
ns_crc: LW   R1, 2(R5)            ; les 2 octets de CRC du secteur fini : leur échange de 16 bits
        TST  R1                   ; est parti à la lecture du dernier mot ; on le lit par SD_WLAST
        BNE  ns_crc               ; (qui ne relance rien)
        LW   R1, 5(R5)
        LW   R1, EN(R4)
        LW   R2, EN+1(R4)
        OR   R3, R1, R2
        BNE  ns_tk
        CALL stop12               ; morceau fini : CMD12
ns_ext: LW   R3, EXTP(R4)         ; morceau suivant
        LW   R1, 2(R3)
        LW   R2, 3(R3)
        OR   R1, R1, R2
        BEQ  ns_no                ; marque de fin de la table : fin du fichier
        PUSH R3
        LW   R2, 1(R3)            ; secteur (haut)
        LW   R3, 0(R3)            ; secteur (bas)
        LLI  R1, 18
        CALL sdcmd
        POP  R3
        TST  R1
        BNE  ns_e18
        ADDI R1, R0, 1
        SW   R1, ACTIVE(R4)
        LW   R1, 2(R3)
        LW   R2, 3(R3)
        ADDI R3, R3, 4
        SW   R3, EXTP(R4)
ns_tk:  TST  R1                   ; EN - 1 (32 bits) : R1 bas, R2 haut
        BNE  ns_dl
        ADDI R2, R2, -1
ns_dl:  ADDI R1, R1, -1
        SW   R1, EN(R4)
        SW   R2, EN+1(R4)
        CALL waittok
        TST  R1
        BNE  ns_er
        LLI  R1, 255
        SW   R1, WLEFT(R4)
        SW   R0, 3(R5)            ; SD_WORD : lance la lecture du 1er mot du secteur
        MOV  R1, R0
        POP  R7
        RET
ns_e18: LI   R1, E_C18
ns_er:  SW   R1, ERR(R4)
ns_no:  ADDI R1, R0, 1
        POP  R7
        RET

; ============================================================ carte SD (mode SPI)
; rdb : lit un octet (envoie 0xFF) → R1. xfer : envoie R1 → R1 = octet reçu. Détruisent R2.
; Ils attendent d'abord la fin d'un éventuel échange de 16 bits lancé par SD_WORD.
rdb:    LLI  R1, 0xFF
xfer:   LW   R2, 2(R5)            ; un échange de 16 bits (SD_WORD) peut encore tourner : on attend
        TST  R2
        BNE  xfer
        SW   R1, 1(R5)
xf_w:   LW   R2, 2(R5)
        TST  R2
        BNE  xf_w
        LW   R1, 1(R5)
        RET

; sdcmd : R1 = commande, R2:R3 = argument (haut:bas) → R1 = réponse R1 de la carte (0xFF = aucune).
; CS reste bas (pas de relâchement : on peut l'envoyer pendant une lecture CMD18, c'est le cas de CMD12).
; Détruit R1-R3.
sdcmd:  PUSH R7
        PUSH R3
        PUSH R2
        PUSH R1
        CALL rdb                  ; 8 coups d'horloge avant la commande
        LW   R1, 0(R6)
        LLI  R2, 0x40
        OR   R1, R1, R2
        CALL xfer
        LW   R3, 1(R6)
        LLI  R2, 8
        SRL  R1, R3, R2
        CALL xfer                 ; argument [31:24]
        LW   R1, 1(R6)
        LLI  R2, 0xFF
        AND  R1, R1, R2
        CALL xfer                 ; [23:16]
        LW   R3, 2(R6)
        LLI  R2, 8
        SRL  R1, R3, R2
        CALL xfer                 ; [15:8]
        LW   R1, 2(R6)
        LLI  R2, 0xFF
        AND  R1, R1, R2
        CALL xfer                 ; [7:0]
        LLI  R1, 0xFF             ; CRC : ignoré par la carte en mode SPI (sauf CMD0 / CMD8)
        CALL xfer
        LW   R1, 0(R6)
        ADDI R1, R1, -12
        BNE  sc_r
        CALL rdb                  ; CMD12 : l'octet qui suit est à jeter
sc_r:   ADDI R3, R0, 16
sc_lp:  CALL rdb
        LLI  R2, 0x80
        AND  R2, R1, R2
        BEQ  sc_ok                ; bit 7 = 0 : c'est la réponse
        ADDI R3, R3, -1
        BNE  sc_lp
sc_ok:  ADDI R6, R6, 3
        POP  R7
        RET

; stop12 : arrête la lecture CMD18 (CMD12), puis attend que la carte ne soit plus occupée. Détruit R1-R3.
stop12: PUSH R7
        LLI  R1, 12
        MOV  R2, R0
        MOV  R3, R0
        CALL sdcmd
        LI   R2, SS_TMS
        LW   R3, 0(R2)            ; R3 = heure du début : 226 ms au plus (65 535 essais de l'ancien cœur)
s12_lp: CALL rdb
        LLI  R2, 0xFF
        CMP  R1, R2
        BEQ  s12_ok
        LI   R2, SS_TMS
        LW   R2, 0(R2)
        SUB  R2, R2, R3           ; millisecondes écoulées (juste aussi quand TIMER_MS repasse par 0)
        LLI  R1, 227
        CMP  R2, R1
        BLTU s12_lp
s12_ok: SW   R0, ACTIVE(R4)
        POP  R7
        RET

; waittok : attend le jeton 0xFE qui précède les données d'un secteur → R1 = 0 ou E_TOK. Détruit R1, R2.
waittok:
        PUSH R7
        PUSH R3
        LI   R2, SS_TMS
        LW   R3, 0(R2)            ; R3 = heure du début : 226 ms au plus (65 535 essais de l'ancien cœur)
wt_lp:  CALL rdb
        LLI  R2, 0xFF
        CMP  R1, R2
        BNE  wt_got
        LI   R2, SS_TMS
        LW   R2, 0(R2)
        SUB  R2, R2, R3           ; millisecondes écoulées
        LLI  R1, 227
        CMP  R2, R1
        BLTU wt_lp
        J    wt_bad
wt_got: LLI  R2, 0xFE
        CMP  R1, R2
        BNE  wt_bad
        MOV  R1, R0
        J    wt_ret
wt_bad: LI   R1, E_TOK
wt_ret: POP  R3
        POP  R7
        RET

; rdsec : lit le secteur R2:R3 (haut:bas) dans FATBUF → R1 = 0 ou code d'erreur. Détruit R1-R3.
rdsec:  PUSH R7
        LLI  R1, 17
        CALL sdcmd
        TST  R1
        BNE  rs_e17
        CALL waittok
        TST  R1
        BNE  rs_ret
        LI   R3, FATBUF
rs_lp:  CALL rdw
        SW   R1, 0(R3)
        ADDI R3, R3, 1
        LI   R7, FATBUF+256
        CMP  R3, R7
        BNE  rs_lp
        CALL rdb                  ; CRC
        CALL rdb
        MOV  R1, R0
        J    rs_ret
rs_e17: LI   R1, E_C17
rs_ret: POP  R7
        RET

; ============================================================ la FAT → table des morceaux contigus
; build : remplit EXT à partir de FS_CL. Erreur → ERR.
build:  PUSH R7
        ADDI R1, R0, -1
        SW   R1, FC(R4)           ; aucun secteur de FAT en mémoire
        SW   R1, FC+1(R4)
        SW   R1, GUARD(R4)
        LI   R1, EXT
        SW   R1, EXTP(R4)
        LI   R2, FS_CL
        LW   R1, 0(R2)
        LW   R2, 1(R2)
        SW   R1, CL(R4)
        SW   R2, CL+1(R4)
        SW   R1, SC(R4)
        SW   R2, SC+1(R4)
        ADDI R1, R0, 1
        SW   R1, NCL(R4)
bd_lp:  LW   R1, GUARD(R4)        ; au plus 65 535 clusters (garde-fou contre une FAT en boucle)
        ADDI R1, R1, -1
        SW   R1, GUARD(R4)
        BEQ  bd_fat
        CALL fatnext              ; R1:R2 = cluster suivant (bas, haut)
        LW   R3, ERR(R4)
        TST  R3
        BNE  bd_ret
        LI   R3, 0x0FFF           ; fin de chaîne : >= 0x0FFFFFF8
        CMP  R2, R3
        BNE  bd_nend
        LI   R3, 0xFFF8
        CMP  R1, R3
        BGEU bd_last
bd_nend:
        TST  R2                   ; cluster < 2 : incohérent
        BNE  bd_ok2
        LLI  R3, 2
        CMP  R1, R3
        BLTU bd_fat
bd_ok2: SW   R1, T0(R4)           ; suivant = courant + 1 ? (et le morceau n'est pas trop long)
        SW   R2, T0+1(R4)
        LW   R1, CL(R4)
        LW   R2, CL+1(R4)
        ADDI R1, R1, 1
        BNE  bd_c1
        ADDI R2, R2, 1
bd_c1:  LW   R3, T0(R4)
        CMP  R1, R3
        BNE  bd_brk
        LW   R3, T0+1(R4)
        CMP  R2, R3
        BNE  bd_brk
        LW   R1, NCL(R4)
        LI   R3, 0x7FFF
        CMP  R1, R3
        BEQ  bd_brk
        ADDI R1, R1, 1            ; contigu : le morceau s'allonge
        SW   R1, NCL(R4)
        J    bd_adv
bd_brk: CALL close                ; trou : on ferme le morceau, le suivant commence ici
        LW   R1, ERR(R4)
        TST  R1
        BNE  bd_ret
        LW   R1, T0(R4)
        LW   R2, T0+1(R4)
        SW   R1, SC(R4)
        SW   R2, SC+1(R4)
        ADDI R1, R0, 1
        SW   R1, NCL(R4)
bd_adv: LW   R1, T0(R4)
        LW   R2, T0+1(R4)
        SW   R1, CL(R4)
        SW   R2, CL+1(R4)
        J    bd_lp
bd_last:
        CALL close
        LW   R3, EXTP(R4)         ; marque de fin : nombre = 0
        SW   R0, 2(R3)
        SW   R0, 3(R3)
        J    bd_ret
bd_fat: LI   R1, E_FAT
        SW   R1, ERR(R4)
bd_ret: POP  R7
        RET

; close : ajoute le morceau (SC, NCL) à la table :
;   secteur = FS_DAT + (SC - 2) << FS_SH ; nombre de secteurs = NCL << FS_SH. Détruit R1-R3.
close:  PUSH R7
        LW   R3, EXTP(R4)
        LI   R1, EXTEND
        CMP  R3, R1
        BGEU cl_frag
        LW   R1, SC(R4)           ; SC - 2 (32 bits)
        LW   R2, SC+1(R4)
        LLI  R3, 2
        CMP  R1, R3
        BGEU cl_n
        ADDI R2, R2, -1
cl_n:   SUB  R1, R1, R3
        CALL shl_sh
        LI   R3, FS_DAT           ; + FS_DAT
        LW   R7, 0(R3)
        ADD  R1, R1, R7
        CMP  R1, R7
        BGEU cl_nc
        ADDI R2, R2, 1
cl_nc:  LW   R7, 1(R3)
        ADD  R2, R2, R7
        LW   R3, EXTP(R4)
        SW   R1, 0(R3)
        SW   R2, 1(R3)
        LW   R1, NCL(R4)
        MOV  R2, R0
        CALL shl_sh
        LW   R3, EXTP(R4)
        SW   R1, 2(R3)
        SW   R2, 3(R3)
        ADDI R3, R3, 4
        SW   R3, EXTP(R4)
        POP  R7
        RET
cl_frag:
        LI   R1, E_FRAG
        SW   R1, ERR(R4)
        POP  R7
        RET

; shl_sh : R2:R1 (haut:bas) <<= FS_SH. Détruit R3, R7.
shl_sh: LI   R3, FS_SH
        LW   R3, 0(R3)
sh_lp:  TST  R3
        BEQ  sh_end
        ADD  R2, R2, R2           ; haut × 2
        TST  R1
        BGE  sh_nb                ; bit 15 du bas → bit 0 du haut
        ADDI R2, R2, 1
sh_nb:  ADD  R1, R1, R1
        ADDI R3, R3, -1
        J    sh_lp
sh_end: RET

; fatnext : entrée de FAT du cluster CL → R1:R2 (bas, haut sur 28 bits). Erreur → ERR. Détruit R1-R3, R7.
;   secteur de FAT = FS_FAT + CL / 128 ; place dans le secteur = (CL mod 128) × 4 octets = 2 mots
fatnext:
        PUSH R7
        LW   R1, CL(R4)           ; CL >> 7 (32 bits) : bas = (bas >> 7) | (haut << 9), haut = haut >> 7
        LW   R2, CL+1(R4)
        LLI  R3, 7
        SRL  R1, R1, R3
        LLI  R3, 9
        SLL  R7, R2, R3
        OR   R1, R1, R7
        LLI  R3, 7
        SRL  R2, R2, R3
        LI   R3, FS_FAT           ; + FS_FAT
        LW   R7, 0(R3)
        ADD  R1, R1, R7
        CMP  R1, R7
        BGEU fn_nc
        ADDI R2, R2, 1
fn_nc:  LW   R7, 1(R3)
        ADD  R2, R2, R7
        LW   R3, FC(R4)           ; déjà en mémoire ?
        CMP  R1, R3
        BNE  fn_rd
        LW   R3, FC+1(R4)
        CMP  R2, R3
        BEQ  fn_have
fn_rd:  SW   R1, FC(R4)
        SW   R2, FC+1(R4)
        MOV  R3, R1
        CALL rdsec
        TST  R1
        BEQ  fn_have
        SW   R1, ERR(R4)
        ADDI R1, R0, -1
        SW   R1, FC(R4)
        POP  R7
        RET
fn_have:
        LW   R1, CL(R4)
        LLI  R2, 127
        AND  R1, R1, R2
        ADD  R1, R1, R1
        LI   R3, FATBUF
        ADD  R3, R3, R1
        LW   R1, 0(R3)            ; octets b0 b1 → bas = b1:b0
        CALL swap
        PUSH R1                   ; (pas dans R7 : CALL l'écrase)
        LW   R1, 1(R3)            ; octets b2 b3 → haut = b3:b2 (28 bits)
        CALL swap
        LI   R2, 0x0FFF
        AND  R2, R1, R2
        POP  R1
        POP  R7
        RET

; swap : échange les deux octets de R1. Détruit R2 (et pas R3 ni R7).
swap:   PUSH R3
        LLI  R3, 8
        SLL  R2, R1, R3
        SRL  R1, R1, R3
        OR   R1, R1, R2
        POP  R3
        RET

; ============================================================ appels au moniteur
; api : API fichiers (R1 = opération, R2-R4 arguments) ; R4 et R5 sont rechargés après.
api:    PUSH R7
        LLI  R5, 0x15
        JALR R7, R5, 0
        LI   R4, VB
        LI   R5, SDB
        POP  R7
        RET
putc:   PUSH R7
        LLI  R2, 0x10
        JALR R7, R2, 0
        LI   R4, VB
        LI   R5, SDB
        POP  R7
        RET
puts:   PUSH R7
        LLI  R2, 0x12
        JALR R7, R2, 0
        LI   R4, VB
        LI   R5, SDB
        POP  R7
        RET
phex:   PUSH R7
        LLI  R2, 0x13
        JALR R7, R2, 0
        LI   R4, VB
        LI   R5, SDB
        POP  R7
        RET

; pdec : affiche R1 en décimal (0 … 65 535), avec DIVU / REMU (ISA v1.1).
pdec:   PUSH R7
        MOV  R3, R0               ; nombre de chiffres empilés
        LLI  R2, 10
pd_lp:  REMU R7, R1, R2
        PUSH R7
        ADDI R3, R3, 1
        DIVU R1, R1, R2
        TST  R1
        BNE  pd_lp
pd_out: POP  R1
        LLI  R2, 0x30
        ADD  R1, R1, R2
        PUSH R3
        CALL putc
        POP  R3
        ADDI R3, R3, -1
        BNE  pd_out
        POP  R7
        RET

; textscr : retour au mode texte, écran effacé, curseur du moniteur en haut à gauche
textscr:
        LI   R2, IO
        SW   R0, 0x12(R2)         ; VID_MODE = texte
        LI   R1, VRAM
        LI   R2, VRAM+3072
        LI   R3, 0x0F20
ts_lp:  SW   R3, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  ts_lp
        LI   R1, VARS
        SW   R0, 0(R1)
        SW   R0, 2(R1)
        SW   R0, 3(R1)
        LI   R1, CURPOS
        SW   R0, 0(R1)
        RET


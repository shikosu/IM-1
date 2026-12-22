; =============================================================================
; Carte microSD en mode SPI : secteurs BRUTS de 512 octets = 256 mots.
; Un mot = 2 octets, octet HAUT d'abord (l'ordre lisible dans un « hexdump » du Mac).
; Registres d'E/S : SD_CTRL [0] carte sélectionnée (CS), [1] vitesse rapide ;
;                   SD_DATA écrire = envoyer un octet, lire = dernier octet reçu ;
;                   SD_STAT [0] échange en cours.
; Seules les cartes SDHC / SDXC (> 2 Go, adressage par secteur) sont gérées.
; Codes d'erreur affichés « SD erreur nnrr » :
;   à l'initialisation, nn = l'étape et rr = la dernière réponse de la carte (FF = silence) :
;     01rr pas de réponse correcte à CMD0 (carte absente ?)   02rr CMD8 refusée (carte SD v1)
;     03rr ACMD41 : la carte ne démarre pas (rr = 01 : elle reste « en démarrage »)
;     04rr carte non SDHC/SDXC (ou CMD58 refusée)
;   ensuite (lecture / écriture), nn = 00 :
;     0005 CMD17 refusée   0006 jeton de données absent   0007 CMD24 refusée
;     0008 données refusées   0009 carte occupée trop longtemps
; =============================================================================
.equ SD_CTRL,  0xF050
.equ SD_DATA,  0xF051
.equ SD_STAT,  0xF052
.equ SD_OK,    0x0F04         ; 1 = carte initialisée
.equ SD_SEC,   0x0F05         ; secteur courant
.equ SD_ADR,   0x0F06         ; adresse RAM courante
.equ SD_CNT,   0x0F07         ; secteurs restants
.equ SD_RW,    0x0F08         ; 0 = lecture (L), 1 = écriture (S)
.equ SD_HI,    0x0F09         ; poids fort du n° de secteur (cartes > 32 Go de secteurs : FAT32)
.equ SD_TMS,   0xF020         ; TIMER_MS (voir sd_dt)

; sd_xfer : envoie l'octet R1, renvoie R1 = octet reçu. Détruit R2 seulement.
sd_xfer:
        LI   R2, SD_DATA
        SW   R1, 0(R2)          ; lance l'échange de 8 bits
sx_w:   LI   R2, SD_STAT
        LW   R2, 0(R2)
        TST  R2
        BNE  sx_w               ; échange en cours
        LI   R2, SD_DATA
        LW   R1, 0(R2)
        RET

; sd_dt : R2 = TIMER_MS - R5 (millisecondes écoulées depuis R5, juste aussi quand TIMER_MS repasse par 0),
; puis CMP R2, R3 : au retour, BLTU = « moins de R3 ms ». Détruit R2 seulement.
; Les attentes de la carte se comptent en millisecondes, pas en tours de boucle : elles durent autant sur
; l'ancien cœur du CPU que sur le nouveau (rapport 03 d'Irchystem). Début d'une attente : CALL sd_dt puis
; ADD R5, R5, R2 (R5 + TIMER_MS - R5 = TIMER_MS).
sd_dt:  LI   R2, SD_TMS
        LW   R2, 0(R2)
        SUB  R2, R2, R5
        CMP  R2, R3
        RET

; sd_ctl : SD_CTRL ← R1 (bit 0 = CS, bit 1 = rapide). Détruit R2.
sd_ctl: LI   R2, SD_CTRL
        SW   R1, 0(R2)
        RET

; sd_desel : relâche CS (vitesse rapide) puis 8 coups d'horloge de fin. Détruit R1, R2.
sd_desel:
        PUSH R7
        ADDI R1, R0, 2
        CALL sd_ctl
        LLI  R1, 0xFF
        CALL sd_xfer
        POP  R7
        RET

; sd_cmd : R1 = n° de commande, R2:R3 = argument (haut:bas) → R1 = réponse R1 de la carte
; (0xFF si aucune). Format : 01cccccc, 4 octets d'argument, CRC (le CRC n'est vérifié que
; pour CMD0 = 0x95 et CMD8 = 0x87, ensuite la carte l'ignore).
sd_cmd: PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R2
        MOV  R5, R3
        PUSH R1                 ; n° de commande (relu pour choisir le CRC)
        LI   R2, SD_CTRL        ; chaque commande commence CS relâché puis repris, avec 8 coups
        LW   R1, 0(R2)          ; d'horloge entre les deux : certaines cartes l'exigent
        LLI  R2, 0xFE
        AND  R1, R1, R2
        CALL sd_ctl             ; CS relâché (la vitesse est conservée)
        LLI  R1, 0xFF
        CALL sd_xfer
        LI   R2, SD_CTRL
        LW   R1, 0(R2)
        LLI  R2, 1
        OR   R1, R1, R2
        CALL sd_ctl             ; CS repris
        LW   R1, 0(R6)          ; n° de commande
        LLI  R2, 0x40
        OR   R1, R1, R2
        CALL sd_xfer
        LLI  R2, 8
        SRL  R1, R4, R2
        CALL sd_xfer            ; argument [31:24]
        LLI  R1, 0xFF
        AND  R1, R4, R1
        CALL sd_xfer            ; argument [23:16]
        LLI  R2, 8
        SRL  R1, R5, R2
        CALL sd_xfer            ; argument [15:8]
        LLI  R1, 0xFF
        AND  R1, R5, R1
        CALL sd_xfer            ; argument [7:0]
        LW   R1, 0(R6)          ; n° de commande
        LLI  R5, 0xFF           ; CRC par défaut
        TST  R1
        BNE  sc_c8
        LLI  R5, 0x95           ; CMD0
sc_c8:  ADDI R2, R0, 8
        CMP  R1, R2
        BNE  sc_crc
        LLI  R5, 0x87           ; CMD8
sc_crc: MOV  R1, R5
        CALL sd_xfer
        ADDI R4, R0, 10         ; la réponse arrive dans les 8 octets suivants au plus
sc_rsp: LLI  R1, 0xFF
        CALL sd_xfer
        LLI  R2, 0x80
        AND  R2, R1, R2
        BEQ  sc_ok              ; bit 7 = 0 : c'est la réponse
        ADDI R4, R4, -1
        BNE  sc_rsp
sc_ok:  ADDI R6, R6, 1          ; dépile le n° de commande
        POP  R5
        POP  R4
        POP  R7
        RET

; sd_init : initialise la carte → R1 = 0 si OK, sinon le code d'erreur.
sd_init:
        PUSH R7
        PUSH R4
        PUSH R5
        MOV  R1, R0
        CALL sd_ctl             ; CS relâché, vitesse lente (≈ 394 kHz, obligatoire au début)
        ADDI R4, R0, 10
si_clk: LLI  R1, 0xFF
        CALL sd_xfer            ; 80 coups d'horloge CS haut : la carte se réveille
        ADDI R4, R4, -1
        BNE  si_clk
        ADDI R1, R0, 1
        CALL sd_ctl             ; CS bas, vitesse lente
        MOV  R1, R0             ; CMD0 : GO_IDLE_STATE (passe en mode SPI), réponse 0x01
        MOV  R2, R0
        MOV  R3, R0
        CALL sd_cmd
        ADDI R2, R0, 1
        CMP  R1, R2
        BEQ  si_8
        ADDI R5, R0, 1
        J    si_fail
si_8:   LLI  R1, 8             ; CMD8 : SEND_IF_COND, argument 0x000001AA (2,7-3,6 V + motif)
        MOV  R2, R0
        LI   R3, 0x01AA
        CALL sd_cmd
        ADDI R2, R0, 1
        CMP  R1, R2
        BNE  si_e2              ; pas 0x01 : carte SD v1 (non gérée)
        ADDI R4, R0, 4          ; reste de la réponse R7 : 4 octets, le dernier doit valoir 0xAA
si_r7:  LLI  R1, 0xFF
        CALL sd_xfer
        ADDI R4, R4, -1
        BNE  si_r7
        LLI  R2, 0xAA
        CMP  R1, R2
        BEQ  si_ac0
si_e2:  ADDI R5, R0, 2
        J    si_fail
si_ac0: CALL sd_dt
        ADD  R5, R5, R2         ; R5 = heure du début : ACMD41 répétée pendant 3,2 s (la carte a normalement jusqu'à 1 s)
si_ac:  LLI  R1, 55             ; CMD55 : « la commande suivante est applicative »
        MOV  R2, R0
        MOV  R3, R0
        CALL sd_cmd
        LLI  R1, 41             ; ACMD41 avec HCS (bit 30) : « je sais gérer les cartes SDHC »
        LI   R2, 0x4000
        MOV  R3, R0
        CALL sd_cmd
        TST  R1
        BEQ  si_58              ; 0x00 : carte prête
        LI   R3, 3200
        CALL sd_dt
        BLTU si_ac
        ADDI R5, R0, 3
        J    si_fail
si_58:  LLI  R1, 58             ; CMD58 : READ_OCR → le bit 30 (CCS) dit « adressage par secteur »
        MOV  R2, R0
        MOV  R3, R0
        CALL sd_cmd
        TST  R1
        BNE  si_e4
        LLI  R1, 0xFF
        CALL sd_xfer            ; OCR[31:24] : bit 6 = CCS
        MOV  R4, R1
        ADDI R5, R0, 3
si_oc:  LLI  R1, 0xFF
        CALL sd_xfer            ; 3 octets d'OCR restants (ignorés)
        ADDI R5, R5, -1
        BNE  si_oc
        LLI  R2, 0x40
        AND  R2, R4, R2
        BNE  si_up
        MOV  R1, R4             ; CCS = 0 : on affiche l'octet OCR[31:24] reçu
si_e4:  ADDI R5, R0, 4
        J    si_fail
si_up:  CALL sd_desel           ; CS relâché, vitesse rapide pour la suite
        LI   R2, SD_OK
        ADDI R1, R0, 1
        SW   R1, 0(R2)
        MOV  R1, R0             ; 0 = OK
        J    si_end
si_fail:
        LLI  R2, 0xFF
        AND  R1, R1, R2         ; dernière réponse de la carte (FF = elle ne répond pas)
        LLI  R2, 8
        SLL  R5, R5, R2
        OR   R4, R1, R5         ; code = n° d'erreur (octet haut) + dernière réponse (octet bas)
        CALL sd_desel
        MOV  R1, R4
si_end: POP  R5
        POP  R4
        POP  R7
        RET

; sd_ens : initialise la carte si ce n'est pas déjà fait → R1 = 0 si OK.
sd_ens: LI   R2, SD_OK
        LW   R1, 0(R2)
        TST  R1
        BEQ  sd_init
        MOV  R1, R0
        RET

; sd_rd : R1 = secteur, R2 = adresse RAM de destination → R1 = 0 si OK, sinon un code.
sd_rd:  LI   R3, SD_HI
        SW   R0, 0(R3)          ; secteur sur 16 bits : poids fort = 0
; sd_rdx : comme sd_rd, mais le poids fort du n° de secteur est lu dans SD_HI (secteur sur 32 bits)
sd_rdx: PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R2
        MOV  R3, R1
        ADDI R1, R0, 3
        CALL sd_ctl             ; CS bas, vitesse rapide (R3 préservé)
        LLI  R1, 17             ; CMD17 : READ_SINGLE_BLOCK, argument = n° de secteur
        LDV  R2, SD_HI
        CALL sd_cmd
        TST  R1
        BEQ  rd_tok
        ADDI R1, R0, 5
        J    sd_end
rd_tok: CALL sd_dt
        ADD  R5, R5, R2         ; R5 = heure du début : attend le jeton 0xFE pendant 150 ms au moins
rd_wt:  LLI  R1, 0xFF
        CALL sd_xfer
        LLI  R2, 0xFE
        CMP  R1, R2
        BEQ  rd_dat
        LLI  R3, 151            ; TIMER_MS avance de 1 par ms : moins de 151 → au moins 150 ms d'attente
        CALL sd_dt
        BLTU rd_wt
        ADDI R1, R0, 6
        J    sd_end
rd_dat: LI   R5, 256            ; 256 mots
rd_lp:  LLI  R1, 0xFF
        CALL sd_xfer
        LLI  R2, 8
        SLL  R3, R1, R2         ; octet haut
        LLI  R1, 0xFF
        CALL sd_xfer
        OR   R3, R3, R1         ; + octet bas
        SW   R3, 0(R4)
        ADDI R4, R4, 1
        ADDI R5, R5, -1
        BNE  rd_lp
        LLI  R1, 0xFF
        CALL sd_xfer            ; 2 octets de CRC, ignorés
        LLI  R1, 0xFF
        CALL sd_xfer
        MOV  R1, R0             ; OK
sd_end: MOV  R4, R1             ; fin commune de sd_rd / sd_wr : relâche CS, garde le code
        CALL sd_desel
        MOV  R1, R4
        POP  R5
        POP  R4
        POP  R7
        RET

; sd_wr : R1 = secteur, R2 = adresse RAM source → R1 = 0 si OK, sinon un code.
sd_wr:  LI   R3, SD_HI
        SW   R0, 0(R3)
sd_wrx: PUSH R7                 ; (poids fort du secteur dans SD_HI)
        PUSH R4
        PUSH R5
        MOV  R4, R2
        MOV  R3, R1
        ADDI R1, R0, 3
        CALL sd_ctl
        LLI  R1, 24             ; CMD24 : WRITE_BLOCK
        LDV  R2, SD_HI
        CALL sd_cmd
        TST  R1
        BEQ  wr_go
        ADDI R1, R0, 7
        J    sd_end
wr_go:  LLI  R1, 0xFF
        CALL sd_xfer            ; 1 octet d'espacement
        LLI  R1, 0xFE
        CALL sd_xfer            ; jeton « début de données »
        LI   R5, 256
wr_lp:  LW   R3, 0(R4)
        LLI  R2, 8
        SRL  R1, R3, R2
        CALL sd_xfer            ; octet haut
        LLI  R1, 0xFF
        AND  R1, R3, R1
        CALL sd_xfer            ; octet bas
        ADDI R4, R4, 1
        ADDI R5, R5, -1
        BNE  wr_lp
        LLI  R1, 0xFF
        CALL sd_xfer            ; 2 octets de CRC (ignorés en mode SPI)
        LLI  R1, 0xFF
        CALL sd_xfer
        LLI  R1, 0xFF
        CALL sd_xfer            ; réponse : xxx00101 = données acceptées
        LLI  R2, 0x1F
        AND  R1, R1, R2
        ADDI R2, R0, 5
        CMP  R1, R2
        BEQ  wr_bz0
        ADDI R1, R0, 8
        J    sd_end
wr_bz0: CALL sd_dt
        ADD  R5, R5, R2         ; R5 = heure du début : la carte tient MISO à 0 pendant l'écriture, 1 s au plus
wr_bz:  LLI  R1, 0xFF
        CALL sd_xfer
        LLI  R2, 0xFF
        CMP  R1, R2
        BEQ  wr_ok
        LI   R3, 1000
        CALL sd_dt
        BLTU wr_bz
        ADDI R1, R0, 9
        J    sd_end
wr_ok:  MOV  R1, R0
        J    sd_end

; -----------------------------------------------------------------------------
; Commandes du moniteur  (appelées par JAL depuis la boucle principale : elles
; finissent par JAL main). R4 = reste de la ligne tapée.
;   I            : (ré)initialise la carte
;   S n aaaa [c] : SAUVE  c secteurs (1 par défaut) depuis la RAM aaaa vers la carte, secteur n
;   L n aaaa [c] : CHARGE c secteurs depuis la carte, secteur n, vers la RAM aaaa
; n et aaaa en hexa ; 1 secteur = 256 mots = 0x100 adresses.
; -----------------------------------------------------------------------------
cmd_i:  LI   R2, SD_OK
        SW   R0, 0(R2)          ; force une nouvelle initialisation
        CALL sd_init
        J    sd_rep

cmd_s:  ADDI R5, R0, 1          ; 1 = écriture
        J    sl_go
cmd_l:  MOV  R5, R0             ; 0 = lecture
sl_go:  LI   R2, SD_RW
        SW   R5, 0(R2)
        MOV  R1, R4
        CALL parse_hex
        TST  R3
        BNE  sl_err
        LI   R3, SD_SEC
        SW   R1, 0(R3)
        MOV  R1, R2
        CALL parse_hex
        TST  R3
        BNE  sl_err
        LI   R3, SD_ADR
        SW   R1, 0(R3)
        MOV  R1, R2
        CALL parse_hex          ; nombre de secteurs, facultatif
        TST  R3
        BEQ  sl_n
        ADDI R1, R0, 1          ; absent : 1 secteur
sl_n:   TST  R1
        BEQ  sl_err             ; 0 secteur : erreur de syntaxe
        LI   R3, SD_CNT
        SW   R1, 0(R3)
        CALL sd_ens
        TST  R1
        BNE  sd_rep
sl_lp:  LI   R2, SD_RW
        LW   R3, 0(R2)
        LI   R2, SD_SEC
        LW   R1, 0(R2)
        LI   R2, SD_ADR
        LW   R2, 0(R2)
        TST  R3
        BEQ  sl_rd
        CALL sd_wr
        J    sl_nx
sl_rd:  CALL sd_rd
sl_nx:  TST  R1
        BNE  sd_rep             ; erreur : on l'affiche et on s'arrête
        LI   R2, SD_SEC
        LW   R1, 0(R2)
        ADDI R1, R1, 1
        SW   R1, 0(R2)          ; secteur suivant
        LI   R2, SD_ADR
        LW   R1, 0(R2)
        LI   R3, 256
        ADD  R1, R1, R3
        SW   R1, 0(R2)          ; adresse + 256
        LI   R2, SD_CNT
        LW   R1, 0(R2)
        ADDI R1, R1, -1
        SW   R1, 0(R2)
        BNE  sl_lp
        MOV  R1, R0
        J    sd_rep
sl_err: JAL  err

; sd_rep : R1 = 0 → « OK », sinon « SD erreur nnnn » ; puis retour au moniteur.
sd_rep: TST  R1
        BNE  sr_e
        LI   R1, msg_ok
        CALL puts
        JAL  main
sr_e:   MOV  R4, R1
        LI   R1, msg_sderr
        CALL puts
        MOV  R1, R4
        CALL print_hex16
        ADDI R1, R0, 13
        CALL putc
        JAL  main

msg_ok:    .string "OK\r"
msg_sderr: .string "SD erreur "


; =============================================================================
;  IM-1 — MONITEUR DE RÉFÉRENCE v0.1 + CONSOLE UART (variante de bring-up)
;  Fichier GÉNÉRÉ par outils/mk_monitor_uart.py : ne pas modifier à la main.
; =============================================================================
;  Commandes : H aide, C effacer, R aaaa lire, W aaaa vvvv écrire,
;              D aaaa afficher 64 mots, E aaaa saisir, G aaaa exécuter,
;              K codes clavier bruts (Échap pour sortir)
;  Commandes et chiffres hexa acceptés en minuscules ou en majuscules.
;
;  Convention d'appel (rapport 01 §8) : arguments R1-R3, résultat R1,
;  R4-R5 préservés par l'appelé, R6 = pile (descend depuis 0x7FFF), R7 = retour.
;
;  Organisation (rapport 06 §2) :
;    0x0000 point d'entrée          0x0E00 table HID → caractère sans Maj
;    0x0010 table de saut (API)     0x0E80 table HID → caractère avec Maj
;    0x0020 routines + commandes    0x0F00 variables, 0x0F10 tampon de ligne
;  Le matériel interdit les écritures en 0x0000-0x0EFF : seules les
;  variables (0x0F00-0x0FFF) sont modifiables par le moniteur.
; =============================================================================

.equ VRAM,        0x8000
.equ VRAM_LAST,   0x8910      ; VRAM + 29*80 : début de la dernière ligne
.equ VRAM_END,    0x8960      ; VRAM + 2400
.equ KBD_STATUS,  0xF000      ; [0] événement en attente
.equ UART_STATUS, 0xF040      ; [0] octet reçu, [1] émetteur libre ; +1 = UART_DATA
.equ CURSOR_POS,  0xF010
.equ CURSOR_CTRL, 0xF011
.equ VARS,        0x0F00      ; +0 CURSEUR (index), +1 LONGUEUR, +2 LIGNE, +3 COLONNE
.equ BUF,         0x0F10      ; tampon de ligne (79 caractères + 0)
; TAB_N, TAB_S : etiquettes des tables compactees (fin du moniteur)


; -----------------------------------------------------------------------------
; Point d'entrée. init est à plus de 256 mots : JAL au lieu de B (R7 sans importance ici)
; -----------------------------------------------------------------------------
.org 0x0000
        JAL  init

; -----------------------------------------------------------------------------
; Table de saut : adresses FIXES pour les programmes utilisateur
; (depuis 0x1000 : LLI R5, 0x10 puis JALR R7, R5, 0 pour putc, etc.)
; -----------------------------------------------------------------------------
.org 0x0010
        J    putc               ; 0x0010
        J    getc               ; 0x0011
        J    puts               ; 0x0012
        J    print_hex16        ; 0x0013
        J    readline           ; 0x0014
        LI   R5, fs_api         ; 0x0015 : API fichiers (R1 = opération, R5 détruit)
        JALR R0, R5, 0
readline: LI R2, rl_main        ; 0x0018 : relais vers l'éditeur de ligne rl_main (saut sans lien : le RET revient à l'appelant)
        JALR R0, R2, 0
        RET
        RET
        RET
        RET
        RET

.org 0x0020
; -----------------------------------------------------------------------------
; putc : R1 = caractère. CR (0x0D) → ligne suivante ; BS (0x08) → recule et
; efface ; sinon écrit (blanc sur noir) et avance. Défile après la ligne 29.
; Met à jour CURSEUR, LIGNE, COLONNE et le curseur matériel (0xF010).
; -----------------------------------------------------------------------------
putc:   PUSH R7
        PUSH R4
        PUSH R5
        ADDI R2, R0, 2
        CMP  R1, R2
        BNE  pu_n2
        ADDI R1, R0, 8          ; code 2 (curseur à gauche) : le terminal reçoit un simple BS
        CALL utx
        ADDI R1, R0, 2
        J    pu_ok
pu_n2:  CALL utx                ; copie du caractère sur l'UART (détruit R2-R5, garde R1)
        ADDI R2, R0, 13
        CMP  R1, R2
        BNE  pu_nc
        ADDI R1, R0, 10         ; CR : le terminal reçoit CR puis LF
        CALL utx
        ADDI R1, R0, 13
        J    pu_ok
pu_nc:  ADDI R2, R0, 8
        CMP  R1, R2
        BNE  pu_ok
        LLI  R1, 32             ; retour arrière : BS, espace, BS (efface sur le terminal)
        CALL utx
        ADDI R1, R0, 8
        CALL utx
pu_ok:  LI   R2, VARS
        LW   R3, 3(R2)          ; R3 = colonne
        LW   R4, 2(R2)          ; R4 = ligne
        ADDI R5, R0, 13
        CMP  R1, R5
        BEQ  pc_cr
        ADDI R5, R0, 2
        CMP  R1, R5
        BEQ  pc_lf
        ADDI R5, R0, 8
        CMP  R1, R5
        BEQ  pc_bs
        CALL vaddr              ; R2 = adresse VRAM de la case
        LUI  R1, 0x0F           ; attribut 0x0F, le caractère reste dans l'octet bas
        SW   R1, 0(R2)
        ADDI R3, R3, 1          ; colonne + 1
        LLI  R5, 80
        CMP  R3, R5
        BLT  pc_store           ; pas en bout de ligne
pc_cr:  MOV  R3, R0             ; colonne 0
        ADDI R4, R4, 1          ; ligne suivante
        LLI  R5, 30
        CMP  R4, R5
        BLT  pc_store
        CALL scroll             ; dépassement : on remonte tout d'une ligne
        ADDI R4, R0, 29         ; dernière ligne
        MOV  R3, R0             ; colonne 0 (scroll a modifié R3)
        J    pc_store
pc_lf:  TST  R3              ; code 2 : une case à gauche, sans effacer
        BNE  pc_l1
        TST  R4
        BEQ  pc_store
        ADDI R4, R4, -1
        LLI  R3, 80
pc_l1:  ADDI R3, R3, -1
        J    pc_store
pc_bs:  TST  R3
        BNE  pc_bs1
        TST  R4
        BEQ  pc_store           ; déjà en haut à gauche : rien à faire
        ADDI R4, R4, -1         ; fin de la ligne précédente
        LLI  R3, 80
pc_bs1: ADDI R3, R3, -1
        CALL vaddr
        LI   R1, 0x0F20         ; espace
        SW   R1, 0(R2)
pc_store:
        LI   R2, VARS
        SW   R3, 3(R2)
        SW   R4, 2(R2)
        CALL vaddr              ; R5 = index de la case
        LI   R2, VARS
        SW   R5, 0(R2)          ; CURSEUR
        LI   R2, CURSOR_POS
        SW   R5, 0(R2)          ; curseur matériel
        POP  R5
        POP  R4
        POP  R7
        RET

; -----------------------------------------------------------------------------
; getc : attend une touche, renvoie R1 = caractère (Latin-1).
; Choisit la table selon Maj ; ignore les touches sans caractère et AltGr.
; -----------------------------------------------------------------------------
getc:   LI   R2, KBD_STATUS
gc_wt:  LW   R1, 0(R2)
        ADDI R3, R0, 1
        AND  R1, R1, R3
        BNE  gc_kb              ; une touche attend dans la FIFO clavier
        LI   R2, UART_STATUS
        LW   R1, 0(R2)
        AND  R1, R1, R3         ; bit 0 : un octet est arrivé sur l'UART
        BNE  gc_ur
        LI   R2, KBD_STATUS
        J    gc_wt
gc_ur:  LW   R1, 1(R2)          ; UART_DATA : lit l'octet et l'efface
        ADDI R2, R0, 10
        CMP  R1, R2
        BEQ  getc               ; LF ignoré (terminal qui envoie CR LF)
        LLI  R2, 127
        CMP  R1, R2
        BNE  gc_ue
        ADDI R1, R0, 8          ; DEL du terminal = retour arrière
gc_ue:  RET
gc_kb:  LW   R1, 1(R2)          ; KBD_DATA = {modificateurs, code} (retire l'événement)
        LLI  R3, 0xFF
        AND  R3, R1, R3         ; R3 = code HID
        LI   R2, 0x4000         ; AltGr (modificateur bit 6)
        AND  R2, R1, R2
        BNE  getc
        LLI  R2, 0x66
        CMP  R3, R2
        BGEU getc               ; code hors des tables
        LI   R2, 0x2200         ; Maj gauche (bit 1) ou Maj droite (bit 5)
        AND  R2, R1, R2
        BEQ  gc_n
        LI   R2, TAB_S
        J    gc_lk
gc_n:   LI   R2, TAB_N
gc_lk:  LLI  R1, 1
        SRL  R1, R3, R1
        ADD  R2, R2, R1         ; mot contenant le caractère (2 par mot)
        LW   R1, 0(R2)
        ADDI R2, R0, 1
        AND  R2, R3, R2
        BNE  gc_lo              ; code HID impair : octet bas
        LLI  R2, 8
        SRL  R1, R1, R2         ; code HID pair : octet haut
        J    gc_ck
gc_lo:  LLI  R2, 0xFF
        AND  R1, R1, R2
gc_ck:  TST  R1
        BEQ  getc               ; 0 = pas de caractère
        RET

; -----------------------------------------------------------------------------
; utb : envoie l'octet R1 sur l'UART (attend que l'émetteur soit libre).
;       Détruit R2, R3, R4. Garde R1.
; utx : idem pour un caractère Latin-1, envoyé en UTF-8 (0x80-0xBF → C2 xx,
;       0xC0-0xFF → C3 xx-0x40). Détruit R2-R5. Garde R1.
; -----------------------------------------------------------------------------
utb:    LI   R2, UART_STATUS
ub_w:   LW   R3, 0(R2)
        ADDI R4, R0, 2
        AND  R3, R3, R4
        BEQ  ub_w               ; émetteur occupé
        SW   R1, 1(R2)          ; UART_DATA : lance l'envoi
        RET

utx:    PUSH R7
        MOV  R5, R1             ; copie du caractère
        LLI  R2, 128
        CMP  R1, R2
        BLTU ux_1               ; ASCII : un seul octet
        LLI  R2, 0xC0
        CMP  R1, R2
        BGEU ux_hi
        LLI  R1, 0xC2           ; 0x80-0xBF : C2 puis l'octet tel quel
        CALL utb
        MOV  R1, R5
        J    ux_1
ux_hi:  LLI  R1, 0xC3           ; 0xC0-0xFF : C3 puis (octet - 0x40)
        CALL utb
        LLI  R2, 0x40
        SUB  R1, R5, R2
ux_1:   CALL utb
        MOV  R1, R5
        POP  R7
        RET

; -----------------------------------------------------------------------------
; puts : R1 = adresse d'une chaîne (1 caractère par mot, terminée par 0)
; -----------------------------------------------------------------------------
puts:   PUSH R7
        PUSH R4
        MOV  R4, R1
ps_lp:  LW   R1, 0(R4)
        TST  R1
        BEQ  ps_end
        CALL putc
        ADDI R4, R4, 1
        J    ps_lp
ps_end: POP  R4
        POP  R7
        RET

; putsp : R1 = adresse d'une chaîne compactée (2 caractères par mot, octet haut d'abord ; octet 0 = fin)
putsp:  PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R1
sp_lp:  LW   R5, 0(R4)
        LLI  R1, 8
        SRL  R1, R5, R1
        TST  R1
        BEQ  sp_end
        CALL putc
        LLI  R1, 0xFF
        AND  R1, R5, R1
        BEQ  sp_end
        CALL putc
        ADDI R4, R4, 1
        J    sp_lp
sp_end: POP  R5
        POP  R4
        POP  R7
        RET

; -----------------------------------------------------------------------------
; print_hex16 : R1 = valeur, affiche 4 chiffres hexadécimaux
; -----------------------------------------------------------------------------
print_hex16:
        PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R1
        ADDI R5, R0, 4          ; 4 chiffres
ph_lp:  ADDI R1, R0, 12
        SRL  R1, R4, R1         ; quartet de poids fort
        ADDI R2, R0, 10
        CMP  R1, R2
        BLTU ph_dig
        ADDI R1, R1, 7          ; 10..15 → 'A'..'F'
ph_dig: LLI  R2, 0x30
        ADD  R1, R1, R2         ; + '0'
        CALL putc
        ADDI R1, R0, 4
        SLL  R4, R4, R1         ; quartet suivant
        ADDI R5, R5, -1
        BNE  ph_lp
        POP  R5
        POP  R4
        POP  R7
        RET

; -----------------------------------------------------------------------------
; readline : lit une ligne dans BUF avec écho et retour arrière, jusqu'à Entrée.
; Renvoie R1 = longueur. BUF est terminé par 0. Passe à la ligne à la fin.
; -----------------------------------------------------------------------------
; -----------------------------------------------------------------------------
; vaddr (interne) : R4 = ligne, R3 = colonne
;   → R5 = ligne*80 + colonne, R2 = VRAM + R5. Ne touche qu'à R2 et R5.
; -----------------------------------------------------------------------------
vaddr:  ADDI R5, R0, 4
        SLL  R5, R4, R5         ; ligne*16
        ADD  R2, R5, R5         ; ligne*32
        ADD  R2, R2, R2         ; ligne*64
        ADD  R5, R5, R2         ; ligne*80
        ADD  R5, R5, R3         ; + colonne
        LI   R2, VRAM
        ADD  R2, R2, R5
        RET

; -----------------------------------------------------------------------------
; scroll (interne) : lignes 1-29 → 0-28, efface la ligne 29. Préserve R4, R5.
; -----------------------------------------------------------------------------
scroll: PUSH R4
        LI   R2, VRAM           ; destination
        LI   R4, VRAM+80        ; source
        LI   R3, VRAM_LAST
sc_cp:  LW   R1, 0(R4)
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        ADDI R4, R4, 1
        CMP  R2, R3
        BNE  sc_cp
        LI   R1, 0x0F20
        LI   R3, VRAM_END
sc_clr: SW   R1, 0(R2)
        ADDI R2, R2, 1
        CMP  R2, R3
        BNE  sc_clr
        POP  R4
        RET

; -----------------------------------------------------------------------------
; cls : efface l'écran (espaces blancs sur noir), curseur en haut à gauche
; -----------------------------------------------------------------------------
cls:    LI   R2, VRAM
        LI   R3, VRAM_END
        LI   R1, 0x0F20
cl_lp:  SW   R1, 0(R2)
        ADDI R2, R2, 1
        CMP  R2, R3
        BNE  cl_lp
        LI   R2, VARS
        SW   R0, 0(R2)
        SW   R0, 2(R2)
        SW   R0, 3(R2)
        LI   R2, CURSOR_POS
        SW   R0, 0(R2)
        RET

; -----------------------------------------------------------------------------
; parse_hex : R1 = pointeur dans une chaîne. Saute les espaces, lit 1 à 4
; chiffres hexa (0-9, A-F, a-f).
;   → R1 = valeur, R2 = pointeur après le nombre, R3 = 0 si OK (≠ 0 : aucun chiffre)
; -----------------------------------------------------------------------------
parse_hex:
        PUSH R4
        PUSH R5
        MOV  R2, R1
px_sp:  LW   R3, 0(R2)
        LLI  R4, 0x20
        CMP  R3, R4
        BNE  px_go
        ADDI R2, R2, 1
        J    px_sp
px_go:  MOV  R1, R0             ; valeur
        MOV  R5, R0             ; nombre de chiffres
px_dig: LW   R3, 0(R2)
        LLI  R4, 0x30
        SUB  R3, R3, R4         ; c - '0'
        ADDI R4, R0, 10
        CMP  R3, R4
        BLTU px_ok              ; '0'..'9'
        ADDI R3, R3, -17        ; 'A' → 0
        ADDI R4, R0, 6
        CMP  R3, R4
        BLTU px_let             ; 'A'..'F'
        ADDI R3, R3, -32        ; 'a' → 0
        CMP  R3, R4
        BLTU px_let             ; 'a'..'f'
        J    px_end             ; pas un chiffre : fin du nombre
px_let: ADDI R3, R3, 10
px_ok:  ADDI R4, R0, 4
        SLL  R1, R1, R4
        OR   R1, R1, R3         ; valeur = valeur*16 + chiffre
        ADDI R2, R2, 1
        ADDI R5, R5, 1
        CMP  R5, R4             ; 4 chiffres au plus
        BNE  px_dig
px_end: ADDI R3, R0, 1
        TST  R5
        BEQ  px_ret             ; aucun chiffre : R3 = 1
        MOV  R3, R0
px_ret: POP  R5
        POP  R4
        RET

; =============================================================================
; Initialisation et boucle de commandes
; =============================================================================
init:   LI   R6, 0x8000         ; pile : le 1er PUSH écrit en 0x7FFF
        LI   R2, CURSOR_CTRL
        ADDI R1, R0, 3          ; curseur visible et clignotant
        SW   R1, 0(R2)
        CALL cls
        LI   R1, msg_banner
        CALL putsp
.equ EXT_BOOT, 0x97FD           ; extension : démarrage automatique (contrat 06 d'Irchystem §7)
        LI   R5, EXT_BOOT       ; écrit l'invite, attend 1 s (une touche ou un octet UART : on reste ici) puis RUN IRCHYS.IMX ;
        JALR R0, R5, 0          ; revient à m_rl si le moniteur garde la main

main:   LI   R6, 0x8000         ; pile remise à neuf (un programme G a pu la déranger)
        LI   R1, msg_prompt
        CALL puts
m_rl:   CALL readline
        LI   R4, BUF
m_sp:   LW   R1, 0(R4)          ; saute les espaces de tête
        LLI  R2, 0x20
        CMP  R1, R2
        BNE  m_cmd
        ADDI R4, R4, 1
        J    m_sp
m_cmd:  TST  R1
        BEQ  main               ; ligne vide
        LI   R5, wc_try         ; FS, LS, CAT… (ne revient ici que si ce n'est pas un mot-commande)
        JALR R7, R5, 0
        LLI  R2, 0x61           ; 'a'
        CMP  R1, R2
        BLTU m_up
        LLI  R2, 0x7B           ; 'z' + 1
        CMP  R1, R2
        BGEU m_up
        ADDI R1, R1, -32        ; minuscule → majuscule
m_up:   ADDI R4, R4, 1          ; R4 = reste de la ligne
        LLI  R2, 0x48           ; 'H'
        CMP  R1, R2
        BEQ  cmd_h
        LLI  R2, 0x43           ; 'C'
        CMP  R1, R2
        BEQ  cmd_c
        LLI  R2, 0x52           ; 'R'
        CMP  R1, R2
        BEQ  cmd_r
        LLI  R2, 0x57           ; 'W'
        CMP  R1, R2
        BEQ  cmd_w
        LLI  R2, 0x44           ; 'D'
        CMP  R1, R2
        BEQ  cmd_d
        LLI  R2, 0x45           ; 'E'
        CMP  R1, R2
        BEQ  cmd_e
        LLI  R2, 0x47           ; 'G'
        CMP  R1, R2
        BEQ  cmd_g
        LLI  R2, 0x4B           ; 'K'
        CMP  R1, R2
        BEQ  cmd_k
        LLI  R2, 0x53           ; 'S'
        CMP  R1, R2
        BNE  m_nl
        JAL  cmd_s
m_nl:   LLI  R2, 0x4C           ; 'L'
        CMP  R1, R2
        BNE  m_ni
        JAL  cmd_l
m_ni:   LLI  R2, 0x49           ; 'I'
        CMP  R1, R2
        BNE  err
        JAL  cmd_i
err:    LI   R1, msg_err        ; commande inconnue ou nombre invalide
        CALL puts
        J    main

; H : aide
cmd_h:  LI   R1, msg_help
        CALL putsp
        J    main

; C : efface l'écran
cmd_c:  CALL cls
        J    main

; R aaaa : affiche « aaaa: vvvv »
cmd_r:  MOV  R1, R4
        CALL parse_hex
        TST  R3
        BNE  err
        MOV  R4, R1
        CALL print_hex16
        LI   R1, msg_colon
        CALL putsp
        LW   R1, 0(R4)
        CALL print_hex16
        ADDI R1, R0, 13
        CALL putc
        J    main

; W aaaa vvvv : écrit vvvv en aaaa
cmd_w:  MOV  R1, R4
        CALL parse_hex
        TST  R3
        BNE  err
        MOV  R5, R1             ; adresse
        MOV  R1, R2             ; suite de la ligne
        CALL parse_hex
        TST  R3
        BNE  err
        SW   R1, 0(R5)
        J    main

; D aaaa : 8 lignes de 8 mots
cmd_d:  MOV  R1, R4
        CALL parse_hex
        TST  R3
        BNE  err
        MOV  R4, R1             ; adresse courante
        LLI  R5, 64             ; mots restants
d_line: MOV  R1, R4
        CALL print_hex16
        LLI  R1, 0x3A           ; ':'
        CALL putc
d_word: LLI  R1, 0x20
        CALL putc
        LW   R1, 0(R4)
        CALL print_hex16
        ADDI R4, R4, 1
        ADDI R5, R5, -1
        ADDI R1, R0, 7
        AND  R1, R5, R1
        BNE  d_word             ; 8 mots par ligne
        ADDI R1, R0, 13
        CALL putc
        TST  R5
        BNE  d_line
        J    main

; E aaaa : saisie de mots, une ligne vide termine
cmd_e:  MOV  R1, R4
        CALL parse_hex
        TST  R3
        BNE  err
        MOV  R4, R1
e_lp:   MOV  R1, R4
        CALL print_hex16
        LI   R1, msg_colon
        CALL putsp
        CALL readline
        TST  R1
        BEQ  e_end              ; ligne vide : fin
        LI   R1, BUF
        CALL parse_hex
        TST  R3
        BNE  e_bad
        SW   R1, 0(R4)
        ADDI R4, R4, 1
        J    e_lp
e_bad:  LI   R1, msg_err
        CALL puts
        J    e_lp
e_end:  J    main

; G aaaa : appelle le programme ; il revient au moniteur par RET
cmd_g:  MOV  R1, R4
        CALL parse_hex
        TST  R3
        BNE  err
        JALR R7, R1, 0
        J    main

; K : affiche {modificateurs, code} de chaque touche, Échap (0x29) pour sortir
cmd_k:  LI   R2, KBD_STATUS
k_wt:   LW   R1, 0(R2)
        ADDI R3, R0, 1
        AND  R1, R1, R3
        BEQ  k_wt
        LW   R5, 1(R2)
        MOV  R1, R5
        CALL print_hex16
        LLI  R1, 0x20
        CALL putc
        LLI  R1, 0xFF
        AND  R1, R5, R1
        LLI  R2, 0x29           ; code HID d'Échap
        CMP  R1, R2
        BNE  cmd_k
        ADDI R1, R0, 13
        CALL putc
        J    main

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
        LI   R2, SD_HI   ; LDV  R2, SD_HI
        LW   R2, 0(R2)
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
        LI   R2, SD_HI   ; LDV  R2, SD_HI
        LW   R2, 0(R2)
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
        CALL putsp
        JAL  main
sr_e:   MOV  R4, R1
        LI   R1, msg_sderr
        CALL putsp
        MOV  R1, R4
        CALL print_hex16
        ADDI R1, R0, 13
        CALL putc
        JAL  main

msg_ok:
        .word 0x4F4B, 0x0D00
msg_sderr:
        .word 0x5344, 0x2065, 0x7272, 0x6575, 0x7220, 0x0000
; =============================================================================
; Système de fichiers FAT32 (racine seulement, noms 8.3) au-dessus de la carte microSD.
; Fichier lu par outils/mk_monitor_uart.py : les macros LDV, STV, CP32, ADD32… sont développées
; par outils/asmpp.py (voir ce fichier pour leur description).
;
; Disposition de la carte attendue : table de partitions MBR (type 0B/0C) ou « superfloppy », FAT32,
; 512 octets par secteur. Un fichier est lu octet par octet (octet haut du mot d'abord quand on
; compacte 2 octets par mot, comme pour les secteurs bruts).
;
; Conventions : arguments R1-R3, résultat R1 (0 = OK, sinon un code d'erreur), R4-R5 préservés,
; R6 = pile, R7 = retour. Les fonctions « m32… » et « sb_… » détruisent R1-R3.
; Tampons (RAM utilisateur haute) : SECBUF = 0x7C00 (secteur de données / répertoire),
; FATBUF = 0x7D00 (secteur de FAT). Les programmes utilisateur ne doivent pas y toucher.
; =============================================================================
.equ SECBUF,  0x7C00
.equ FATBUF,  0x7D00

; ---- variables du système de fichiers : RAM haute 0x7EA0-0x7EFB (la page 0x0F60-0x0FFF du moniteur sert de code) ----
.equ FS_OK,    0x7EA0         ; 1 = monté
.equ FS_SH,    0x7EA1         ; log2 (secteurs par cluster)
.equ FS_SPC,   0x7EA2         ; secteurs par cluster
.equ FS_FAT,   0x7EA3         ; (2) 1er secteur de la FAT 1
.equ FS_FSZ,   0x7EA5         ; (2) secteurs par FAT
.equ FS_DAT,   0x7EA7         ; (2) 1er secteur de la zone de données (cluster 2)
.equ FS_ROOT,  0x7EA9         ; (2) 1er cluster du répertoire racine
.equ FS_NFAT,  0x7EAB         ; nombre de FAT
.equ FS_MAXCL, 0x7EAC         ; (2) 1er numéro de cluster qui n'existe pas
.equ FS_FSI,   0x7EAE         ; (2) secteur FSInfo (0 = aucun)
.equ FS_DIRTY, 0x7EB0         ; 1 = FSInfo déjà invalidé depuis le montage
.equ FS_HINT,  0x7EB1         ; (2) où chercher un cluster libre
.equ FC_LBA,   0x7EB3         ; (2) secteur de FAT présent dans FATBUF (FFFFFFFF = aucun)
.equ LBA,      0x7EB5         ; (2) numéro de secteur de travail
.equ CLU,      0x7EB7         ; (2) cluster de travail
.equ NXT,      0x7EB9         ; (2) résultat de fat_get / argument de fat_set
.equ T1,       0x7EBB         ; (2) temporaires
.equ T2,       0x7EBD         ; (2)
.equ DCLU,     0x7EBF         ; (2) cluster du répertoire en cours de lecture
.equ DSEC,     0x7EC1         ; numéro de secteur dans le cluster (FFFF = pas commencé)
.equ DIDX,     0x7EC2         ; entrée courante 0..15
.equ DOFF,     0x7EC3         ; décalage (en mots) de l'entrée dans SECBUF
.equ DLBA,     0x7EC4         ; (2) secteur contenant l'entrée courante
.equ FS_SIZE,  0x7EC6         ; (2) taille du fichier trouvé
.equ FS_CL,    0x7EC8         ; (2) 1er cluster du fichier trouvé
.equ FS_ATTR,  0x7ECA         ; attributs du fichier trouvé
.equ FS_N,     0x7ECB         ; (6) nom 8.3 compacté, 2 octets par mot
.equ W_DLBA,   0x7ED1         ; (2) entrée choisie pour l'écriture
.equ W_DOFF,   0x7ED3
.equ W_OCL,    0x7ED4         ; (2) ancien 1er cluster
.equ W_FC,     0x7ED6         ; (2) nouveau 1er cluster
.equ FS_LEN,   0x7ED8         ; (2) entrée de fs_wr : nombre d'octets à écrire
.equ FS_LIMIT, 0x7EDA         ; entrée de fs_rd : adresse haute exclusive de la destination (0 = pas de limite)
.equ FS_SRC,   0x7EDB         ; adresse RAM source / destination
.equ FS_MODE,  0x7EDC         ; 0 = 2 octets par mot, 1 = 1 octet par mot, 2 = console
.equ REM,      0x7EDD         ; (2) octets restants
.equ PREV,     0x7EDF         ; (2) cluster précédent de la chaîne
.equ SECI,     0x7EE1         ; secteur dans le cluster
.equ FS_HDR,   0x7EE2         ; 1 = le 1er mot du fichier est l'adresse de chargement (.IMX)
.equ FS_ENTRY, 0x7EE3         ; adresse de chargement lue dans l'en-tête
.equ NB,       0x7EE4         ; (12) nom 8.3 avant compactage, 1 caractère par mot
.equ ODD,      0x7EF6         ; lecture : 1 = un octet haut est en attente dans HOLD
.equ HOLD,     0x7EF7
.equ FS_CNT,   0x7EF8         ; mots écrits dans la destination
.equ LASTCH,   0x7EF9         ; dernier caractère affiché par CAT
.equ AWRAP,    0x7EFA         ; alloc_one : 1 = déjà reparti du début de la FAT
.equ W_NEW,    0x7EFB         ; 1 = nouvelle entrée de répertoire
.equ PART,     0x7EF0         ; (2) 1er secteur de la partition
.equ TOT,      0x7EF2         ; (2) nombre total de secteurs de la partition
.equ DATREL,   0x7EF4         ; (2) secteurs avant la zone de données (relatif à la partition)

; ---- codes d'erreur du système de fichiers (les erreurs de carte restent < 0x1000) ----
.equ E_NOFAT,  0x1001
.equ E_NOTF,   0x1002
.equ E_NAME,   0x1003
.equ E_FULLD,  0x1004
.equ E_FULLC,  0x1005
.equ E_BIG,    0x1006
.equ E_CORR,   0x1007
.equ E_ISDIR,  0x1008
.equ E_END,    0xFFFF         ; fin du répertoire (interne)

; ---- extension du moniteur en BSRAM, 0x9000-0x9FFF (rapport 08, phase M6 ; code dans outils/monitor_ext.asm) ----
.equ EXT_API,  0x9000         ; table d'entrée : API fichiers, opérations 6 et plus (appel par JALR R7)
.equ EXT_BK,   0x9001         ; commande BK  (saut sans lien, R4 = reste de la ligne, retour par main)
.equ EXT_MT,   0x9002         ; commande MT
.equ EXT_GIF,  0x9003         ; commande GIF (lecteur de GIF animé, rapport 14)
.equ EXT_PNUP, 0x9004         ; fs_pname : majuscule + refus des caractères interdits en FAT (rapport 15 §21)
.equ EXT_TAB,  0x9005         ; table des mots-commandes (FS, LS, CP…), lue par wc_try

; =============================================================================
;  1. Nombres de 32 bits (2 mots : poids faible, poids fort)
; =============================================================================
m32cp:  LW   R3, 0(R2)          ; R1 = destination, R2 = source
        SW   R3, 0(R1)
        LW   R3, 1(R2)
        SW   R3, 1(R1)
        RET

m32add: PUSH R4                 ; [R1] += [R2]
        LW   R3, 0(R1)
        LW   R4, 0(R2)
        ADD  R3, R3, R4
        SW   R3, 0(R1)
        CMP  R3, R4             ; somme < opérande : il y a eu une retenue (C = 1)
        LW   R3, 1(R1)
        LW   R4, 1(R2)
        BGEU m32a1
        ADDI R3, R3, 1
m32a1:  ADD  R3, R3, R4
        SW   R3, 1(R1)
        POP  R4
        RET

m32addk:                        ; [R1] += R2 (16 bits non signé)
        LW   R3, 0(R1)
        ADD  R3, R3, R2
        SW   R3, 0(R1)
        CMP  R3, R2
        BGEU m32k1
        LW   R3, 1(R1)
        ADDI R3, R3, 1
        SW   R3, 1(R1)
m32k1:  RET

m32sub: PUSH R4                 ; [R1] -= [R2]
        LW   R3, 0(R1)
        LW   R4, 0(R2)
        SUB  R3, R3, R4         ; C = emprunt
        SW   R3, 0(R1)
        LW   R3, 1(R1)
        LW   R4, 1(R2)
        BGEU m32s1
        ADDI R3, R3, -1
m32s1:  SUB  R3, R3, R4
        SW   R3, 1(R1)
        POP  R4
        RET

m32subk:                        ; [R1] -= R2
        LW   R3, 0(R1)
        SUB  R3, R3, R2
        SW   R3, 0(R1)
        BGEU m32t1
        LW   R3, 1(R1)
        ADDI R3, R3, -1
        SW   R3, 1(R1)
m32t1:  RET

m32shl: PUSH R4                 ; [R1] <<= R2 (R2 petit)
        PUSH R5
        LW   R3, 0(R1)
        LW   R4, 1(R1)
shl_lp:  TST  R2
        BEQ  shl_dn
        LLI  R5, 1
        SLL  R4, R4, R5
        LLI  R5, 15
        SRL  R5, R3, R5
        OR   R4, R4, R5
        LLI  R5, 1
        SLL  R3, R3, R5
        ADDI R2, R2, -1
        J    shl_lp
shl_dn:  SW   R3, 0(R1)
        SW   R4, 1(R1)
        POP  R5
        POP  R4
        RET

m32shr: PUSH R4                 ; [R1] >>= R2
        PUSH R5
        LW   R3, 0(R1)
        LW   R4, 1(R1)
shr_lp:  TST  R2
        BEQ  shr_dn
        LLI  R5, 1
        SRL  R3, R3, R5
        LLI  R5, 15
        SLL  R5, R4, R5
        OR   R3, R3, R5
        LLI  R5, 1
        SRL  R4, R4, R5
        ADDI R2, R2, -1
        J    shr_lp
shr_dn:  SW   R3, 0(R1)
        SW   R4, 1(R1)
        POP  R5
        POP  R4
        RET

m32cmp: PUSH R4                 ; R1 = adresse de a, R2 = adresse de b → R1 = 0 (=), 1 (>), 0xFFFF (<)
        LW   R3, 1(R1)
        LW   R4, 1(R2)
        CMP  R3, R4
        BNE  mc_1
        LW   R3, 0(R1)
        LW   R4, 0(R2)
        CMP  R3, R4
mc_1:   BEQ  mc_eq
        BLTU mc_lt
        LLI  R1, 1
        J    mc_dn
mc_lt:  ADDI   R1, R0, -1
        J    mc_dn
mc_eq:  MOV  R1, R0
mc_dn:  POP  R4
        RET

swap16: LLI  R2, 8              ; R1 = octets échangés (valeur d'un champ « petit-boutiste »)
        SLL  R3, R1, R2
        SRL  R1, R1, R2
        OR   R1, R1, R3
        RET

; =============================================================================
;  2. Secteurs : lecture/écriture à l'adresse LBA, octets d'un secteur déjà lu dans SECBUF
; =============================================================================
lba_rd: PUSH R7                 ; lit le secteur LBA dans le tampon R2 → R1 = 0 / code
        MOV  R3, R2
        LI   R1, LBA
        LW   R2, 1(R1)
        LW   R1, 0(R1)
        LI   R7, SD_HI   ; STV  R2, SD_HI, R7
        SW   R2, 0(R7)
        MOV  R2, R3
        CALL sd_rdx
        POP  R7
        RET

lba_wr: PUSH R7                 ; écrit le tampon R2 dans le secteur LBA → R1 = 0 / code
        MOV  R3, R2
        LI   R1, LBA
        LW   R2, 1(R1)
        LW   R1, 0(R1)
        LI   R7, SD_HI   ; STV  R2, SD_HI, R7
        SW   R2, 0(R7)
        MOV  R2, R3
        CALL sd_wrx
        POP  R7
        RET

sb_get: LLI  R2, 1              ; R1 = n° d'octet (0..511) dans SECBUF → R1 = l'octet
        SRL  R3, R1, R2
        LI   R2, SECBUF
        ADD  R3, R3, R2
        LW   R3, 0(R3)
        ADDI R2, R0, 1
        AND  R1, R1, R2
        BNE  sg_lo
        LLI  R2, 8
        SRL  R3, R3, R2         ; numéro pair : octet haut du mot
sg_lo:  LLI  R2, 0xFF
        AND  R1, R3, R2
        RET

sb_le16:                        ; R1 = n° d'octet → R1 = valeur sur 16 bits (petit-boutiste)
        PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R1
        CALL sb_get
        MOV  R5, R1
        ADDI R1, R4, 1
        CALL sb_get
        LLI  R2, 8
        SLL  R1, R1, R2
        OR   R1, R1, R5
        POP  R5
        POP  R4
        POP  R7
        RET

sb_le32:                        ; R1 = n° d'octet, R2 = adresse du résultat (2 mots)
        PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R1
        MOV  R5, R2
        CALL sb_le16
        SW   R1, 0(R5)
        ADDI R1, R4, 2
        CALL sb_le16
        SW   R1, 1(R5)
        POP  R5
        POP  R4
        POP  R7
        RET

; =============================================================================
;  3. Montage : trouve la partition FAT32, lit son secteur de démarrage (BPB)
; =============================================================================
fs_mount:
        PUSH R7
        PUSH R4
        PUSH R5
        CALL sd_ens
        TST  R1
        BNE  fm_ret
        LI   R1, LBA   ; CLR32 LBA               ; secteur 0
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  fm_ret
        LI   R1, PART   ; CLR32 PART
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        LI   R1, 510
        CALL sb_le16
        LI   R2, 0xAA55
        CMP  R1, R2
        BNE  fm_nofat
        MOV  R1, R0
        CALL sb_get             ; 1er octet : EB / E9 = saut d'un secteur de démarrage (disque sans partitions)
        LLI  R2, 0xEB
        CMP  R1, R2
        BEQ  fm_bpb
        LLI  R2, 0xE9
        CMP  R1, R2
        BEQ  fm_bpb
        MOV  R4, R0             ; sinon : MBR → cherche une partition de type 0B / 0C
fm_pl:  LLI  R2, 4
        SLL  R1, R4, R2
        LI   R2, 450
        ADD  R1, R1, R2         ; octet 446 + 16*i + 4 = type
        CALL sb_get
        LLI  R2, 0x0B
        CMP  R1, R2
        BEQ  fm_pf
        LLI  R2, 0x0C
        CMP  R1, R2
        BEQ  fm_pf
        ADDI R4, R4, 1
        ADDI R2, R0, 4
        CMP  R4, R2
        BNE  fm_pl
        J    fm_nofat
fm_pf:  LLI  R2, 4
        SLL  R1, R4, R2
        LI   R2, 454
        ADD  R1, R1, R2         ; octet 446 + 16*i + 8 = 1er secteur de la partition
        LI   R2, PART
        CALL sb_le32
        LI   R1, LBA   ; CP32 LBA, PART
        LI   R2, PART
        CALL m32cp
        LI   R2, SECBUF
        CALL lba_rd             ; secteur de démarrage de la partition
        TST  R1
        BNE  fm_ret
        LI   R1, 510
        CALL sb_le16
        LI   R2, 0xAA55
        CMP  R1, R2
        BNE  fm_nofat
fm_bpb: LI   R1, 11
        CALL sb_le16            ; octets par secteur : 512 exigés
        LI   R2, 0x200
        CMP  R1, R2
        BNE  fm_nofat
        LI   R1, 17
        CALL sb_le16            ; entrées de racine FAT12/16 : 0 en FAT32
        TST  R1
        BNE  fm_nofat
        LI   R1, 22
        CALL sb_le16            ; secteurs par FAT FAT12/16 : 0 en FAT32
        TST  R1
        BNE  fm_nofat
        LI   R1, 13
        CALL sb_get             ; secteurs par cluster
        TST  R1
        BEQ  fm_nofat
        LI   R2, FS_SPC   ; STV  R1, FS_SPC, R2
        SW   R1, 0(R2)
        MOV  R3, R0
fm_lg:  ADDI R2, R0, 1          ; log2
        CMP  R1, R2
        BEQ  fm_lgd
        LLI  R2, 1
        SRL  R1, R1, R2
        ADDI R3, R3, 1
        J    fm_lg
fm_lgd: LI   R2, FS_SH   ; fm_lgd: STV  R3, FS_SH, R2
SW   R3, 0(R2)
        LI   R1, 16
        CALL sb_get             ; nombre de FAT
        LI   R2, FS_NFAT   ; STV  R1, FS_NFAT, R2
        SW   R1, 0(R2)
        LI   R1, FS_FAT   ; CP32 FS_FAT, PART
        LI   R2, PART
        CALL m32cp
        LI   R1, 14
        CALL sb_le16            ; secteurs réservés
        LI   R2, DATREL
        SW   R1, 0(R2)
        SW   R0, 1(R2)
        MOV  R2, R1
        LI   R1, FS_FAT
        CALL m32addk            ; FAT 1 = partition + réservés
        LI   R1, 32
        LI   R2, TOT
        CALL sb_le32
        LI   R1, TOT
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BNE  fm_t
        LLI  R1, 19             ; petit volume : le nombre de secteurs est dans le champ 16 bits
        CALL sb_le16
        LI   R2, TOT
        SW   R1, 0(R2)
fm_t:
        LI   R1, 36
        LI   R2, FS_FSZ
        CALL sb_le32
        LI   R1, 44
        LI   R2, FS_ROOT
        CALL sb_le32
        LI   R4, FS_NFAT   ; LDV  R4, FS_NFAT
        LW   R4, 0(R4)
fm_nf:  TST  R4
        BEQ  fm_nd
        LI   R1, DATREL   ; ADD32 DATREL, FS_FSZ    ; + une taille de FAT par copie
        LI   R2, FS_FSZ
        CALL m32add
        ADDI R4, R4, -1
        J    fm_nf
fm_nd:  LI   R1, FS_DAT   ; fm_nd:  CP32 FS_DAT, PART
LI   R2, PART
CALL m32cp
        LI   R1, FS_DAT   ; ADD32 FS_DAT, DATREL
        LI   R2, DATREL
        CALL m32add
        LI   R1, T1   ; CP32 T1, TOT
        LI   R2, TOT
        CALL m32cp
        LI   R1, T1   ; SUB32 T1, DATREL        ; secteurs de données
        LI   R2, DATREL
        CALL m32sub
        LI   R1, T1
        LI   R2, FS_SH   ; LDV  R2, FS_SH
        LW   R2, 0(R2)
        CALL m32shr             ; nombre de clusters
        LI   R1, T1   ; ADDK T1, 2
        LLI  R2, 2
        CALL m32addk
        LI   R1, FS_MAXCL   ; CP32 FS_MAXCL, T1
        LI   R2, T1
        CALL m32cp
        LI   R1, FS_FSI   ; CLR32 FS_FSI
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        LI   R1, 48
        CALL sb_le16            ; secteur FSInfo
        TST  R1
        BEQ  fm_nfi
        ADDI   R2, R0, -1
        CMP  R1, R2
        BEQ  fm_nfi
        MOV  R4, R1
        LI   R1, FS_FSI   ; CP32 FS_FSI, PART
        LI   R2, PART
        CALL m32cp
        MOV  R2, R4
        LI   R1, FS_FSI
        CALL m32addk
fm_nfi: LI   R1, FC_LBA
        ADDI   R2, R0, -1
        SW   R2, 0(R1)
        SW   R2, 1(R1)
        LI   R1, FS_HINT   ; CLR32 FS_HINT
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        LI   R1, FS_HINT   ; ADDK FS_HINT, 2
        LLI  R2, 2
        CALL m32addk
        LI   R2, FS_DIRTY   ; STV  R0, FS_DIRTY, R2
        SW   R0, 0(R2)
        ADDI R1, R0, 1
        LI   R2, FS_OK   ; STV  R1, FS_OK, R2
        SW   R1, 0(R2)
        MOV  R1, R0
        J    fm_ret
fm_nofat:
        LI   R1, E_NOFAT
fm_ret: POP  R5
        POP  R4
        POP  R7
        RET

; fs_ens : monte si ce n'est pas déjà fait → R1 = 0 / code
fs_ens: LI   R1, FS_OK   ; fs_ens: LDV  R1, FS_OK
LW   R1, 0(R1)
        TST  R1
        BNE  fe_done
        LI   R2, fs_mount       ; saut lointain sans toucher à R7
        JALR R0, R2, 0
fe_done:
        MOV  R1, R0
        RET

; =============================================================================
;  4. FAT : cluster → secteur, lecture / écriture d'une entrée de FAT
; =============================================================================
clu2lba:                        ; LBA ← secteur de données du cluster CLU
        PUSH R7
        LI   R1, LBA   ; CP32 LBA, CLU
        LI   R2, CLU
        CALL m32cp
        LI   R1, LBA   ; SUBK LBA, 2
        LLI  R2, 2
        CALL m32subk
        LI   R1, LBA
        LI   R2, FS_SH   ; LDV  R2, FS_SH
        LW   R2, 0(R2)
        CALL m32shl
        LI   R1, LBA   ; ADD32 LBA, FS_DAT
        LI   R2, FS_DAT
        CALL m32add
        POP  R7
        RET

fat_pos:                        ; charge si besoin le secteur de FAT du cluster CLU
        PUSH R7                 ; → R1 = 0 / code, R2 = adresse de l'entrée dans FATBUF
        LI   R1, LBA   ; CP32 LBA, CLU
        LI   R2, CLU
        CALL m32cp
        LI   R1, LBA   ; SHR32 LBA, 7            ; 128 entrées de 4 octets par secteur
        LLI  R2, 7
        CALL m32shr
        LI   R1, LBA   ; ADD32 LBA, FS_FAT
        LI   R2, FS_FAT
        CALL m32add
        LI   R1, LBA   ; CMP32 LBA, FC_LBA
        LI   R2, FC_LBA
        CALL m32cmp
        TST  R1
        BEQ  fp_have            ; déjà dans FATBUF
        LI   R2, FATBUF
        CALL lba_rd
        TST  R1
        BNE  fp_ret
        LI   R1, FC_LBA   ; CP32 FC_LBA, LBA
        LI   R2, LBA
        CALL m32cp
fp_have:
        LI   R1, CLU   ; LDV  R1, CLU
        LW   R1, 0(R1)
        LLI  R2, 127
        AND  R1, R1, R2
        ADD  R1, R1, R1         ; 2 mots par entrée
        LI   R2, FATBUF
        ADD  R2, R2, R1
        MOV  R1, R0
fp_ret: POP  R7
        RET

fat_get:                        ; NXT ← entrée de FAT du cluster CLU
        PUSH R7
        PUSH R4
        CALL fat_pos
        TST  R1
        BNE  fg_ret
        MOV  R4, R2
        LW   R1, 0(R4)
        CALL swap16
        LI   R2, NXT   ; STV  R1, NXT, R2
        SW   R1, 0(R2)
        LW   R1, 1(R4)
        CALL swap16
        LI   R2, 0x0FFF         ; 28 bits seulement
        AND  R1, R1, R2
        LI   R2, NXT
        SW   R1, 1(R2)
        MOV  R1, R0
fg_ret: POP  R4
        POP  R7
        RET

fat_set:                        ; entrée de FAT du cluster CLU ← NXT (dans les deux copies de la FAT)
        PUSH R7
        PUSH R4
        CALL fat_pos
        TST  R1
        BNE  fe_ret
        MOV  R4, R2
        LI   R1, NXT   ; LDV  R1, NXT
        LW   R1, 0(R1)
        CALL swap16
        SW   R1, 0(R4)
        LI   R2, NXT
        LW   R1, 1(R2)
        CALL swap16
        SW   R1, 1(R4)
        LI   R1, LBA   ; CP32 LBA, FC_LBA
        LI   R2, FC_LBA
        CALL m32cp
        LI   R2, FATBUF
        CALL lba_wr
        TST  R1
        BNE  fe_ret
        LI   R1, FS_NFAT   ; LDV  R1, FS_NFAT
        LW   R1, 0(R1)
        ADDI R2, R0, 1
        CMP  R1, R2
        BEQ  fe_ok              ; une seule FAT
        LI   R1, LBA   ; ADD32 LBA, FS_FSZ       ; 2e copie
        LI   R2, FS_FSZ
        CALL m32add
        LI   R2, FATBUF
        CALL lba_wr
        TST  R1
        BNE  fe_ret
fe_ok:  MOV  R1, R0
fe_ret: POP  R4
        POP  R7
        RET

nxt_end:                        ; R1 = 1 si NXT marque la fin de chaîne (ou est invalide), sinon 0
        LI   R1, NXT
        LW   R2, 1(R1)
        LW   R1, 0(R1)
        TST  R2
        BNE  ne_hi
        LLI  R3, 2
        CMP  R1, R3
        BLTU ne_yes             ; 0 ou 1 : libre / réservé
        J    ne_no
ne_hi:  LI   R3, 0x0FFF
        CMP  R2, R3
        BNE  ne_no
        LI   R3, 0xFFF8
        CMP  R1, R3
        BGEU ne_yes             ; 0FFFFFF8..F : fin de chaîne
ne_no:  MOV  R1, R0
        RET
ne_yes: ADDI R1, R0, 1
        RET

; =============================================================================
;  5. Répertoire racine : lecture des entrées de 32 octets (16 mots)
; =============================================================================
dir_open:
        PUSH R7
        LI   R1, DCLU   ; CP32 DCLU, FS_ROOT
        LI   R2, FS_ROOT
        CALL m32cp
        LI   R1, DSEC
        ADDI   R2, R0, -1
        SW   R2, 0(R1)
        LI   R1, DIDX
        LLI  R2, 15
        SW   R2, 0(R1)
        POP  R7
        RET

; dir_next : entrée suivante → R1 = 0 (DOFF et DLBA décrivent l'entrée, son secteur est dans SECBUF),
;            E_END = plus d'entrées, ou un code d'erreur
dir_next:
        PUSH R7
        LI   R1, DIDX   ; LDV  R1, DIDX
        LW   R1, 0(R1)
        ADDI R1, R1, 1
        LI   R2, DIDX   ; STV  R1, DIDX, R2
        SW   R1, 0(R2)
        LLI  R2, 16
        CMP  R1, R2
        BLTU dn_have            ; encore une entrée dans le secteur chargé
        LI   R1, DSEC   ; LDV  R1, DSEC
        LW   R1, 0(R1)
        ADDI R1, R1, 1          ; secteur suivant (FFFF + 1 = 0 : début du répertoire)
        LI   R2, FS_SPC   ; LDV  R2, FS_SPC
        LW   R2, 0(R2)
        CMP  R1, R2
        BLTU dn_sec             ; toujours dans le même cluster
        LI   R1, CLU   ; CP32 CLU, DCLU
        LI   R2, DCLU
        CALL m32cp
        CALL fat_get
        TST  R1
        BNE  dn_ret
        CALL nxt_end
        TST  R1
        BNE  dn_end
        LI   R1, DCLU   ; CP32 DCLU, NXT
        LI   R2, NXT
        CALL m32cp
        MOV  R1, R0
dn_sec: LI   R2, DSEC   ; dn_sec: STV  R1, DSEC, R2
SW   R1, 0(R2)
        LI   R1, CLU   ; CP32 CLU, DCLU
        LI   R2, DCLU
        CALL m32cp
        CALL clu2lba
        LI   R2, DSEC   ; LDV  R2, DSEC
        LW   R2, 0(R2)
        LI   R1, LBA
        CALL m32addk
        LI   R1, DLBA   ; CP32 DLBA, LBA
        LI   R2, LBA
        CALL m32cp
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  dn_ret
        LI   R2, DIDX   ; STV  R0, DIDX, R2
        SW   R0, 0(R2)
dn_have:
        LI   R1, DIDX   ; LDV  R1, DIDX
        LW   R1, 0(R1)
        LLI  R2, 4
        SLL  R1, R1, R2
        LI   R2, DOFF   ; STV  R1, DOFF, R2
        SW   R1, 0(R2)
        MOV  R1, R0
dn_ret: POP  R7
        RET
dn_end: LI   R1, E_END
        J    dn_ret

de_word:                        ; R1 = n° de mot (0..15) → R1 = mot de l'entrée courante
        LI   R2, DOFF   ; LDV  R2, DOFF
        LW   R2, 0(R2)
        ADD  R2, R2, R1
        LI   R3, SECBUF
        ADD  R2, R2, R3
        LW   R1, 0(R2)
        RET

de_byte:                        ; R1 = n° d'octet (0..31) → R1 = octet de l'entrée courante
        PUSH R7
        PUSH R4
        MOV  R4, R1
        LLI  R2, 1
        SRL  R1, R1, R2
        CALL de_word
        ADDI R2, R0, 1
        AND  R2, R4, R2
        BNE  db_lo
        LLI  R2, 8
        SRL  R1, R1, R2
db_lo:  LLI  R2, 0xFF
        AND  R1, R1, R2
        POP  R4
        POP  R7
        RET

; de_kind : 0 = fin du répertoire, 1 = entrée libre, 2 = à ignorer (nom long, volume, caché), 3 = fichier, 4 = dossier
de_kind:
        PUSH R7
        MOV  R1, R0
        CALL de_byte
        TST  R1
        BNE  dk_1
        MOV  R1, R0
        J    dk_ret
dk_1:   LLI  R2, 0xE5
        CMP  R1, R2
        BNE  dk_2
        ADDI R1, R0, 1
        J    dk_ret
dk_2:   LLI  R1, 11
        CALL de_byte            ; attributs
        LLI  R2, 0x0F
        AND  R3, R1, R2
        CMP  R3, R2
        BEQ  dk_skip            ; 0F : morceau de nom long
        LLI  R2, 0x0E
        AND  R3, R1, R2
        BNE  dk_skip            ; caché (2), système (4) ou volume (8)
        LLI  R2, 0x10
        AND  R3, R1, R2
        BNE  dk_dir
        ADDI R1, R0, 3
        J    dk_ret
dk_dir: ADDI R1, R0, 4
        J    dk_ret
dk_skip:
        ADDI R1, R0, 2
dk_ret: POP  R7
        RET

de_match:                       ; R1 = 1 si le nom de l'entrée courante est FS_N
        PUSH R7
        PUSH R4
        MOV  R4, R0
dm_lp:  MOV  R1, R4
        CALL de_word
        LI   R2, FS_N
        ADD  R2, R2, R4
        LW   R2, 0(R2)
        XOR  R1, R1, R2
        ADDI R3, R4, -5
        BEQ  dm_last
        TST  R1
        BNE  dm_no
        ADDI R4, R4, 1
        J    dm_lp
dm_last:
        LI   R2, 0xFF00         ; mot 5 : seul l'octet haut fait partie du nom (le bas = attributs)
        AND  R1, R1, R2
        BNE  dm_no
        ADDI R1, R0, 1
        J    dm_ret
dm_no:  MOV  R1, R0
dm_ret: POP  R4
        POP  R7
        RET

; fs_pname : R1 = adresse d'un nom tapé (1 caractère par mot, fini par 0 ou espace)
;            → FS_N (8.3 en majuscules, complété par des espaces) ; R1 = 0 / E_NAME ;
;            R2 = adresse après le nom et les espaces qui suivent
fs_pname:
        PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R1
pn_s:   LW   R1, 0(R4)          ; saute les espaces de tête
        LLI  R2, 0x20
        CMP  R1, R2
        BNE  pn_s2
        ADDI R4, R4, 1
        J    pn_s
pn_s2:  LI   R2, NB
        LLI  R3, 0x20
        LLI  R5, 12
pn_f:   SW   R3, 0(R2)
        ADDI R2, R2, 1
        ADDI R5, R5, -1
        BNE  pn_f
        MOV  R5, R0             ; nombre de caractères de la base
pn_b:   LW   R1, 0(R4)
        TST  R1
        BEQ  pn_eb
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  pn_eb
        LLI  R2, 0x2E
        CMP  R1, R2
        BEQ  pn_dot
        ADDI R2, R0, 8
        CMP  R5, R2
        BGEU pn_bad             ; plus de 8 caractères
        CALL pn_up
        LI   R2, NB
        ADD  R2, R2, R5
        SW   R1, 0(R2)
        ADDI R5, R5, 1
        ADDI R4, R4, 1
        J    pn_b
pn_dot: TST  R5
        BEQ  pn_bad             ; « .ASM » : pas de nom
        ADDI R4, R4, 1
        MOV  R5, R0             ; nombre de caractères de l'extension
pn_e:   LW   R1, 0(R4)
        TST  R1
        BEQ  pn_pk
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  pn_pk
        LLI  R2, 0x2E
        CMP  R1, R2
        BEQ  pn_bad             ; deux points
        ADDI R2, R0, 3
        CMP  R5, R2
        BGEU pn_bad             ; plus de 3 caractères
        CALL pn_up
        LI   R2, NB+8
        ADD  R2, R2, R5
        SW   R1, 0(R2)
        ADDI R5, R5, 1
        ADDI R4, R4, 1
        J    pn_e
pn_eb:  TST  R5
        BEQ  pn_bad             ; nom vide
pn_pk:  MOV  R5, R0             ; compacte les 12 octets en 6 mots
pn_k:   ADD  R1, R5, R5
        LI   R2, NB
        ADD  R2, R2, R1
        LW   R1, 0(R2)
        LW   R3, 1(R2)
        LLI  R2, 8
        SLL  R1, R1, R2
        OR   R1, R1, R3
        LI   R2, FS_N
        ADD  R2, R2, R5
        SW   R1, 0(R2)
        ADDI R5, R5, 1
        ADDI R2, R0, 6
        CMP  R5, R2
        BNE  pn_k
pn_sp:  LW   R1, 0(R4)
        LLI  R2, 0x20
        CMP  R1, R2
        BNE  pn_ok
        ADDI R4, R4, 1
        J    pn_sp
pn_ok:  MOV  R2, R4
        MOV  R1, R0
        J    pn_ret
pn_bad: MOV  R2, R4
        LI   R1, E_NAME
pn_ret: POP  R5
        POP  R4
        POP  R7
        RET
pn_up:  LI   R3, EXT_PNUP      ; R1 → majuscule ; caractère interdit : part dans pn_bad (R3 est libre dans fs_pname)
        JALR R0, R3, 0

; fs_find : cherche FS_N dans la racine → R1 = 0 (FS_SIZE, FS_CL, FS_ATTR, DLBA, DOFF) / E_NOTF / code
fs_find:
        PUSH R7
        CALL dir_open
ff_lp:  CALL dir_next
        TST  R1
        BEQ  ff_ent
        LI   R2, E_END
        CMP  R1, R2
        BNE  ff_ret             ; vraie erreur
ff_nf:  LI   R1, E_NOTF
        J    ff_ret
ff_ent: CALL de_kind
        TST  R1
        BEQ  ff_nf              ; marqueur de fin
        ADDI R2, R1, -3
        BEQ  ff_cmp             ; fichier
        ADDI R2, R1, -4
        BNE  ff_lp              ; ni fichier ni dossier
ff_cmp: CALL de_match
        TST  R1
        BEQ  ff_lp
        LLI  R1, 10
        CALL de_word
        CALL swap16
        LI   R2, FS_CL
        SW   R1, 1(R2)          ; cluster, poids fort
        LLI  R1, 13
        CALL de_word
        CALL swap16
        LI   R2, FS_CL
        SW   R1, 0(R2)          ; cluster, poids faible
        LLI  R1, 14
        CALL de_word
        CALL swap16
        LI   R2, FS_SIZE
        SW   R1, 0(R2)
        LLI  R1, 15
        CALL de_word
        CALL swap16
        LI   R2, FS_SIZE
        SW   R1, 1(R2)
        LLI  R1, 5
        CALL de_word
        LLI  R2, 0xFF
        AND  R1, R1, R2
        LI   R2, FS_ATTR   ; STV  R1, FS_ATTR, R2
        SW   R1, 0(R2)
        MOV  R1, R0
ff_ret: POP  R7
        RET

; fs_slot : cherche une entrée libre (0x00 ou 0xE5) → R1 = 0 (DLBA, DOFF) / E_FULLD / code
fs_slot:
        PUSH R7
        CALL dir_open
fl_lp:  CALL dir_next
        TST  R1
        BEQ  fl_ent
        LI   R2, E_END
        CMP  R1, R2
        BNE  fl_ret
        LI   R1, E_FULLD
        J    fl_ret
fl_ent: CALL de_kind
        TST  R1
        BEQ  fl_ok              ; 0 : fin du répertoire = place libre
        ADDI R2, R1, -1
        BNE  fl_lp              ; ni 0 ni 1
fl_ok:  MOV  R1, R0
fl_ret: POP  R7
        RET

; =============================================================================
;  6. Lecture d'un fichier (FS_CL / FS_SIZE viennent de fs_find)
;     FS_SRC = adresse de destination, FS_LIMIT = capacité en mots (0 = illimitée),
;     FS_MODE : 0 = 2 octets par mot (octet haut d'abord), 1 = 1 octet par mot (CR ignoré),
;               2 = affichage sur la console (LF → retour chariot, CR ignoré)
;     → R1 = 0 / code ; FS_CNT = nombre de mots écrits
; =============================================================================
; put_out : écrit le mot R1 en [FS_SRC] et avance → R1 = 0 / E_BIG
;   FS_LIMIT = adresse haute exclusive (0 = pas de limite) ; FS_HDR = 1 : le 1er mot est l'adresse de chargement
put_out:
        LI   R2, FS_HDR   ; LDV  R2, FS_HDR
        LW   R2, 0(R2)
        TST  R2
        BEQ  po_n
        LI   R2, 0x1000
        CMP  R1, R2
        BLTU po_big             ; en dessous de 0x1000 : zone du moniteur
        LI   R3, FS_SRC   ; STV  R1, FS_SRC, R3     ; 1er mot d'un .IMX : adresse de chargement (et d'exécution)
        SW   R1, 0(R3)
        LI   R3, FS_ENTRY   ; STV  R1, FS_ENTRY, R3
        SW   R1, 0(R3)
        LI   R3, FS_HDR   ; STV  R0, FS_HDR, R3
        SW   R0, 0(R3)
        MOV  R1, R0
        RET
po_n:   LI   R2, FS_SRC   ; po_n:   LDV  R2, FS_SRC
LW   R2, 0(R2)
        LI   R3, FS_LIMIT   ; LDV  R3, FS_LIMIT
        LW   R3, 0(R3)
        TST  R3
        BEQ  po_w
        CMP  R2, R3
        BGEU po_big
po_w:   SW   R1, 0(R2)
        ADDI R2, R2, 1
        LI   R3, FS_SRC   ; STV  R2, FS_SRC, R3
        SW   R2, 0(R3)
        LI   R2, FS_CNT   ; LDV  R2, FS_CNT
        LW   R2, 0(R2)
        ADDI R2, R2, 1
        LI   R3, FS_CNT   ; STV  R2, FS_CNT, R3
        SW   R2, 0(R3)
        MOV  R1, R0
        RET
po_big: LI   R1, E_BIG
        RET

; emit : traite l'octet R1 selon FS_MODE → R1 = 0 / E_BIG (garde R4, R5)
emit:   PUSH R7
        LI   R2, FS_MODE   ; LDV  R2, FS_MODE
        LW   R2, 0(R2)
        ADDI R3, R2, -2
        BEQ  em_con
        TST  R2
        BNE  em_chr
        LI   R2, ODD   ; LDV  R2, ODD
        LW   R2, 0(R2)
        TST  R2
        BNE  em_od
        LLI  R2, 8
        SLL  R1, R1, R2
        LI   R2, HOLD   ; STV  R1, HOLD, R2
        SW   R1, 0(R2)
        ADDI R1, R0, 1
        LI   R2, ODD   ; STV  R1, ODD, R2
        SW   R1, 0(R2)
        MOV  R1, R0
        J    em_ret
em_od:  LI   R2, HOLD   ; em_od:  LDV  R2, HOLD
LW   R2, 0(R2)
        OR   R1, R1, R2
        LI   R2, ODD   ; STV  R0, ODD, R2
        SW   R0, 0(R2)
        CALL put_out
        J    em_ret
em_chr: LLI  R2, 13
        CMP  R1, R2
        BEQ  em_skip
        CALL put_out
        J    em_ret
em_con: LLI  R2, 13
        CMP  R1, R2
        BEQ  em_skip
        LLI  R2, 10
        CMP  R1, R2
        BNE  em_pc
        ADDI R1, R0, 13
em_pc:  LI   R2, LASTCH   ; em_pc:  STV  R1, LASTCH, R2
SW   R1, 0(R2)
        CALL fp_putc
em_skip:
        MOV  R1, R0
em_ret: POP  R7
        RET

fs_rd:  PUSH R7
        PUSH R4
        PUSH R5
        LI   R1, ODD   ; STV  R0, ODD, R1
        SW   R0, 0(R1)
        LI   R1, FS_CNT   ; STV  R0, FS_CNT, R1
        SW   R0, 0(R1)
        LI   R1, LASTCH   ; STV  R0, LASTCH, R1
        SW   R0, 0(R1)
        LI   R1, REM   ; CP32 REM, FS_SIZE
        LI   R2, FS_SIZE
        CALL m32cp
        LI   R1, CLU   ; CP32 CLU, FS_CL
        LI   R2, FS_CL
        CALL m32cp
        LI   R1, REM
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  rd_done            ; fichier vide
        LI   R1, FS_CL   ; LDV  R1, FS_CL
        LW   R1, 0(R1)
        LLI  R2, 2
        CMP  R1, R2
        BGEU rd_cl
        LI   R2, FS_CL
        LW   R2, 1(R2)
        TST  R2
        BEQ  rd_corr            ; cluster 0 ou 1 avec des données : FAT incohérente
rd_cl:  LI   R1, SECI   ; rd_cl:  STV  R0, SECI, R1
SW   R0, 0(R1)
rd_sec: LI   R1, SECI   ; rd_sec: LDV  R1, SECI
LW   R1, 0(R1)
        LI   R2, FS_SPC   ; LDV  R2, FS_SPC
        LW   R2, 0(R2)
        CMP  R1, R2
        BGEU rd_nx
        CALL clu2lba
        LI   R2, SECI   ; LDV  R2, SECI
        LW   R2, 0(R2)
        LI   R1, LBA
        CALL m32addk
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  rd_ret
        LI   R1, REM            ; n = min(512, REM) octets dans ce secteur
        LW   R2, 1(R1)
        LW   R5, 0(R1)
        LI   R3, 512
        TST  R2
        BNE  rd_full
        CMP  R5, R3
        BLTU rd_n
rd_full:
        MOV  R5, R3
rd_n:   LI   R1, REM
        MOV  R2, R5
        CALL m32subk
        MOV  R4, R0
rd_by:  CMP  R4, R5
        BGEU rd_sd
        LLI  R2, 1
        SRL  R1, R4, R2
        LI   R3, SECBUF
        ADD  R1, R1, R3
        LW   R1, 0(R1)
        ADDI R2, R0, 1
        AND  R2, R4, R2
        BNE  rd_lo
        LLI  R2, 8
        SRL  R1, R1, R2
rd_lo:  LLI  R2, 0xFF
        AND  R1, R1, R2
        CALL emit
        TST  R1
        BNE  rd_ret
        ADDI R4, R4, 1
        J    rd_by
rd_sd:  LI   R1, SECI   ; rd_sd:  LDV  R1, SECI
LW   R1, 0(R1)
        ADDI R1, R1, 1
        LI   R2, SECI   ; STV  R1, SECI, R2
        SW   R1, 0(R2)
        LI   R1, REM
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BNE  rd_sec
        J    rd_done
rd_nx:  CALL fat_get            ; cluster suivant de la chaîne
        TST  R1
        BNE  rd_ret
        CALL nxt_end
        TST  R1
        BNE  rd_corr
        LI   R1, CLU   ; CP32 CLU, NXT
        LI   R2, NXT
        CALL m32cp
        J    rd_cl
rd_corr:
        LI   R1, E_CORR
        J    rd_ret
rd_done:
        MOV  R1, R0
        LI   R2, FS_MODE   ; LDV  R2, FS_MODE
        LW   R2, 0(R2)
        TST  R2
        BNE  rd_ret
        LI   R2, ODD   ; LDV  R2, ODD            ; mode « 2 octets par mot » : dernier octet seul → complété par 0
        LW   R2, 0(R2)
        TST  R2
        BEQ  rd_ret
        LI   R1, HOLD   ; LDV  R1, HOLD
        LW   R1, 0(R1)
        LI   R2, ODD   ; STV  R0, ODD, R2
        SW   R0, 0(R2)
        CALL put_out
rd_ret: POP  R5
        POP  R4
        POP  R7
        RET

; =============================================================================
;  6b. Écriture : allocation de clusters, création / remplacement / suppression de fichiers
; =============================================================================
; alloc_one : trouve un cluster libre, le marque « fin de chaîne » → CLU = ce cluster ; R1 = 0 / E_FULLC / code
alloc_one:
        PUSH R7
        LI   R1, AWRAP   ; STV  R0, AWRAP, R1
        SW   R0, 0(R1)
        LI   R1, CLU   ; CP32 CLU, FS_HINT
        LI   R2, FS_HINT
        CALL m32cp
ao_lp:  LI   R1, CLU
        LI   R2, FS_MAXCL
        CALL m32cmp
        ADDI R1, R1, 1          ; 0xFFFF (CLU < MAXCL) → 0
        BEQ  ao_ok
        LI   R1, AWRAP   ; LDV  R1, AWRAP
        LW   R1, 0(R1)
        TST  R1
        BNE  ao_full            ; déjà fait un tour complet
        ADDI R1, R0, 1
        LI   R2, AWRAP   ; STV  R1, AWRAP, R2
        SW   R1, 0(R2)
        LI   R1, CLU   ; CLR32 CLU
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        LI   R1, CLU   ; ADDK CLU, 2             ; repart du cluster 2
        LLI  R2, 2
        CALL m32addk
        J    ao_lp
ao_ok:  CALL fat_get
        TST  R1
        BNE  ao_ret
        LI   R1, NXT
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  ao_got             ; entrée = 0 : libre
        LI   R1, CLU   ; ADDK CLU, 1
        LLI  R2, 1
        CALL m32addk
        J    ao_lp
ao_got: LI   R1, NXT
        ADDI   R2, R0, -1
        SW   R2, 0(R1)
        LI   R2, 0x0FFF
        SW   R2, 1(R1)
        CALL fat_set            ; fin de chaîne
        TST  R1
        BNE  ao_ret
        LI   R1, FS_HINT   ; CP32 FS_HINT, CLU
        LI   R2, CLU
        CALL m32cp
        LI   R1, FS_HINT   ; ADDK FS_HINT, 1
        LLI  R2, 1
        CALL m32addk
        MOV  R1, R0
        J    ao_ret
ao_full:
        LI   R1, E_FULLC
ao_ret: POP  R7
        RET

; chain_free : libère toute la chaîne qui commence à CLU
chain_free:
        PUSH R7
cf_lp:  LI   R1, CLU
        LW   R2, 1(R1)
        LW   R1, 0(R1)
        TST  R2
        BNE  cf_go
        LLI  R3, 2
        CMP  R1, R3
        BLTU cf_ok
cf_go:  CALL fat_get
        TST  R1
        BNE  cf_ret
        LI   R1, T2   ; CP32 T2, NXT
        LI   R2, NXT
        CALL m32cp
        LI   R1, NXT   ; CLR32 NXT
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        CALL fat_set            ; libère le cluster
        TST  R1
        BNE  cf_ret
        LI   R1, NXT   ; CP32 NXT, T2
        LI   R2, T2
        CALL m32cp
        CALL nxt_end
        TST  R1
        BNE  cf_ok
        LI   R1, CLU   ; CP32 CLU, T2
        LI   R2, T2
        CALL m32cp
        J    cf_lp
cf_ok:  MOV  R1, R0
cf_ret: POP  R7
        RET

; fill_sec : remplit SECBUF avec les (au plus 512) octets suivants de la source (FS_SRC, FS_MODE), complète par des 0
fill_sec:
        PUSH R7
        PUSH R4
        PUSH R5
        LI   R1, REM
        LW   R2, 1(R1)
        LW   R5, 0(R1)
        LI   R3, 512
        TST  R2
        BNE  fl_f
        CMP  R5, R3
        BLTU fl_n
fl_f:   MOV  R5, R3
fl_n:   LI   R1, REM
        MOV  R2, R5
        CALL m32subk
        MOV  R4, R0
fl_w:   ADD  R1, R4, R4
        CMP  R1, R5
        BGEU fl_z               ; plus de données : zéros
fl_c:   LI   R2, FS_SRC   ; fl_c:   LDV  R2, FS_SRC         ; un mot = un caractère
LW   R2, 0(R2)
        LW   R3, 0(R2)
        ADDI R2, R2, 1
        LLI  R1, 8
        SLL  R3, R3, R1
        ADD  R1, R4, R4
        ADDI R1, R1, 1
        CMP  R1, R5
        BGEU fl_c1
        LW   R1, 0(R2)
        ADDI R2, R2, 1
        OR   R3, R3, R1
fl_c1:  LI   R1, FS_SRC   ; fl_c1:  STV  R2, FS_SRC, R1
SW   R2, 0(R1)
fl_st:  LI   R1, SECBUF
        ADD  R1, R1, R4
        SW   R3, 0(R1)
        J    fl_nx
fl_z:   LI   R1, SECBUF
        ADD  R1, R1, R4
        SW   R0, 0(R1)
fl_nx:  ADDI R4, R4, 1
        LI   R1, 256
        CMP  R4, R1
        BNE  fl_w
        POP  R5
        POP  R4
        POP  R7
        MOV  R1, R0
        RET

; fsi_inv : la 1re modification après le montage rend « inconnus » le nombre de clusters libres et le
; prochain cluster libre du secteur FSInfo (0xFFFFFFFF), pour que le Mac / Linux ne se fient pas à des valeurs périmées.
fsi_inv:
        PUSH R7
        LI   R1, FS_DIRTY   ; LDV  R1, FS_DIRTY
        LW   R1, 0(R1)
        TST  R1
        BNE  fi_ok
        LI   R1, FS_FSI
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  fi_ok              ; pas de secteur FSInfo
        LI   R1, LBA   ; CP32 LBA, FS_FSI
        LI   R2, FS_FSI
        CALL m32cp
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  fi_ret
        LI   R2, SECBUF
        LW   R1, 0(R2)
        LI   R3, 0x5252         ; « RR »
        CMP  R1, R3
        BNE  fi_mk
        LW   R1, 1(R2)
        LI   R3, 0x6141         ; « aA »
        CMP  R1, R3
        BNE  fi_mk
        LI   R2, SECBUF+244     ; octets 488..495 : nombre de clusters libres, prochain cluster libre
        ADDI   R3, R0, -1
        SW   R3, 0(R2)
        SW   R3, 1(R2)
        SW   R3, 2(R2)
        SW   R3, 3(R2)
        LI   R2, SECBUF
        CALL lba_wr
        TST  R1
        BNE  fi_ret
fi_mk:  ADDI R1, R0, 1
        LI   R2, FS_DIRTY   ; STV  R1, FS_DIRTY, R2
        SW   R1, 0(R2)
fi_ok:  MOV  R1, R0
fi_ret: POP  R7
        RET

; fs_wr : crée ou remplace le fichier FS_N avec FS_LEN octets pris à FS_SRC (FS_MODE 0 ou 1) → R1 = 0 / code
fs_wr:  PUSH R7
        PUSH R4
        PUSH R5
        CALL fs_ens
        TST  R1
        BNE  fw_ret
        CALL fsi_inv
        TST  R1
        BNE  fw_ret
        CALL fs_find
        TST  R1
        BEQ  fw_ex
        LI   R2, E_NOTF
        CMP  R1, R2
        BNE  fw_ret
        CALL fs_slot
        TST  R1
        BNE  fw_ret
        LI   R1, W_OCL   ; CLR32 W_OCL
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        ADDI R1, R0, 1
        LI   R2, W_NEW   ; STV  R1, W_NEW, R2
        SW   R1, 0(R2)
        J    fw_go
fw_ex:  LI   R1, FS_ATTR   ; fw_ex:  LDV  R1, FS_ATTR
LW   R1, 0(R1)
        LLI  R2, 0x10
        AND  R1, R1, R2
        BEQ  fw_e2
        LI   R1, E_ISDIR
        J    fw_ret
fw_e2:  LI   R1, W_OCL   ; fw_e2:  CP32 W_OCL, FS_CL
LI   R2, FS_CL
CALL m32cp
        LI   R2, W_NEW   ; STV  R0, W_NEW, R2
        SW   R0, 0(R2)
fw_go:  LI   R1, W_DLBA   ; fw_go:  CP32 W_DLBA, DLBA
LI   R2, DLBA
CALL m32cp
        LI   R1, DOFF   ; LDV  R1, DOFF
        LW   R1, 0(R1)
        LI   R2, W_DOFF   ; STV  R1, W_DOFF, R2
        SW   R1, 0(R2)
        LI   R1, W_FC   ; CLR32 W_FC
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        LI   R1, PREV   ; CLR32 PREV
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        LI   R1, REM   ; CP32 REM, FS_LEN
        LI   R2, FS_LEN
        CALL m32cp
fw_cl:  LI   R1, REM
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  fw_ent             ; tout est écrit
        CALL alloc_one
        TST  R1
        BNE  fw_fail
        LI   R1, PREV
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BNE  fw_lk
        LI   R1, W_FC   ; CP32 W_FC, CLU          ; premier cluster
        LI   R2, CLU
        CALL m32cp
        J    fw_fl
fw_lk:  LI   R1, T1   ; fw_lk:  CP32 T1, CLU
LI   R2, CLU
CALL m32cp
        LI   R1, CLU   ; CP32 CLU, PREV
        LI   R2, PREV
        CALL m32cp
        LI   R1, NXT   ; CP32 NXT, T1
        LI   R2, T1
        CALL m32cp
        CALL fat_set            ; ancien dernier cluster → nouveau
        TST  R1
        BNE  fw_fail
        LI   R1, CLU   ; CP32 CLU, T1
        LI   R2, T1
        CALL m32cp
fw_fl:  LI   R1, PREV   ; fw_fl:  CP32 PREV, CLU
LI   R2, CLU
CALL m32cp
        LI   R1, SECI   ; STV  R0, SECI, R1
        SW   R0, 0(R1)
fw_sc:  LI   R1, SECI   ; fw_sc:  LDV  R1, SECI
LW   R1, 0(R1)
        LI   R2, FS_SPC   ; LDV  R2, FS_SPC
        LW   R2, 0(R2)
        CMP  R1, R2
        BGEU fw_cl
        LI   R1, REM
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  fw_cl              ; plus de données : on n'écrit pas le reste du cluster
        CALL fill_sec
        CALL clu2lba
        LI   R2, SECI   ; LDV  R2, SECI
        LW   R2, 0(R2)
        LI   R1, LBA
        CALL m32addk
        LI   R2, SECBUF
        CALL lba_wr
        TST  R1
        BNE  fw_fail
        LI   R1, SECI   ; LDV  R1, SECI
        LW   R1, 0(R1)
        ADDI R1, R1, 1
        LI   R2, SECI   ; STV  R1, SECI, R2
        SW   R1, 0(R2)
        J    fw_sc
; (fw_ent est aussi l'entrée de la FERMETURE d'un flux d'écriture, op 10 de l'extension : elle y saute après avoir
;  empilé R7, R4, R5 comme fs_wr. Ne pas renommer ni changer ce qu'elle attend : W_DLBA, W_DOFF, W_NEW, W_FC, W_OCL, FS_LEN, FS_N.)
fw_ent: LI   R1, LBA   ; fw_ent: CP32 LBA, W_DLBA        ; met à jour l'entrée de répertoire
LI   R2, W_DLBA
CALL m32cp
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  fw_ret
        LI   R4, W_DOFF   ; LDV  R4, W_DOFF
        LW   R4, 0(R4)
        LI   R1, SECBUF
        ADD  R4, R4, R1         ; R4 = adresse de l'entrée
        LI   R1, W_NEW   ; LDV  R1, W_NEW
        LW   R1, 0(R1)
        TST  R1
        BEQ  we_up
        MOV  R5, R0             ; nouvelle entrée : nom, attribut « archive », le reste à 0
we_nm:  LI   R1, FS_N
        ADD  R1, R1, R5
        LW   R1, 0(R1)
        ADD  R2, R4, R5
        SW   R1, 0(R2)
        ADDI R5, R5, 1
        ADDI R2, R0, 5
        CMP  R5, R2
        BNE  we_nm
        LI   R1, FS_N
        LW   R1, 5(R1)
        LI   R2, 0xFF00
        AND  R1, R1, R2
        LLI  R2, 0x20
        OR   R1, R1, R2         ; octet bas : attribut 0x20 (archive)
        SW   R1, 5(R4)
we_z:   ADDI R5, R0, 6
we_zl:  ADD  R2, R4, R5
        SW   R0, 0(R2)
        ADDI R5, R5, 1
        ADDI R2, R0, 16
        CMP  R5, R2
        BNE  we_zl
we_up:  LI   R1, 0x835D         ; date 2026-12-03 (constante)
        SW   R1, 8(R4)
        SW   R1, 9(R4)
        SW   R1, 12(R4)
        LI   R5, W_FC
        LW   R1, 1(R5)
        CALL swap16
        SW   R1, 10(R4)
        LW   R1, 0(R5)
        CALL swap16
        SW   R1, 13(R4)
        LI   R5, FS_LEN
        LW   R1, 0(R5)
        CALL swap16
        SW   R1, 14(R4)
        LW   R1, 1(R5)
        CALL swap16
        SW   R1, 15(R4)
        LI   R1, LBA   ; CP32 LBA, W_DLBA
        LI   R2, W_DLBA
        CALL m32cp
        LI   R2, SECBUF
        CALL lba_wr
        TST  R1
        BNE  fw_ret
        LI   R1, CLU   ; CP32 CLU, W_OCL         ; l'ancien contenu n'est libéré qu'une fois le nouveau en place
        LI   R2, W_OCL
        CALL m32cp
        CALL chain_free
        J    fw_ret
fw_fail:
        PUSH R1                 ; échec : libère ce qui vient d'être alloué, l'ancien fichier est intact
        LI   R1, CLU   ; CP32 CLU, W_FC
        LI   R2, W_FC
        CALL m32cp
        CALL chain_free
        POP  R1
fw_ret: POP  R5
        POP  R4
        POP  R7
        RET

; fs_del : supprime le fichier FS_N → R1 = 0 / code
fs_del: PUSH R7
        CALL fs_ens
        TST  R1
        BNE  fd_ret
        CALL fsi_inv
        TST  R1
        BNE  fd_ret
        CALL fs_find
        TST  R1
        BNE  fd_ret
        LI   R1, FS_ATTR   ; LDV  R1, FS_ATTR
        LW   R1, 0(R1)
        LLI  R2, 0x10
        AND  R1, R1, R2
        BEQ  fd_ok
        LI   R1, E_ISDIR
        J    fd_ret
fd_ok:  LI   R1, LBA   ; fd_ok:  CP32 LBA, DLBA
LI   R2, DLBA
CALL m32cp
        LI   R2, SECBUF
        CALL lba_rd
        TST  R1
        BNE  fd_ret
        LI   R2, DOFF   ; LDV  R2, DOFF
        LW   R2, 0(R2)
        LI   R3, SECBUF
        ADD  R2, R2, R3
        LW   R1, 0(R2)
        LLI  R3, 0xFF
        AND  R1, R1, R3
        LI   R3, 0xE500
        OR   R1, R1, R3         ; 1er octet du nom = E5 : entrée supprimée
        SW   R1, 0(R2)
        LI   R1, LBA   ; CP32 LBA, DLBA
        LI   R2, DLBA
        CALL m32cp
        LI   R2, SECBUF
        CALL lba_wr
        TST  R1
        BNE  fd_ret
        LI   R1, CLU   ; CP32 CLU, FS_CL
        LI   R2, FS_CL
        CALL m32cp
        CALL chain_free
fd_ret: POP  R7
        RET

; =============================================================================
;  7. Affichage décimal (32 bits)
; =============================================================================
div10:  PUSH R4                 ; T1 ← T1 / 10 ; R1 = reste
        PUSH R5
        LI   R1, T1
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        MOV  R4, R0
        LLI  R5, 32
dv_lp:  LLI  R1, 15
        SRL  R1, R3, R1         ; bit de poids fort
        ADD  R4, R4, R4
        OR   R4, R4, R1         ; reste = reste*2 + bit
        ADD  R3, R3, R3
        LLI  R1, 15
        SRL  R1, R2, R1
        OR   R3, R3, R1
        ADD  R2, R2, R2         ; décale le dividende
        LLI  R1, 10
        CMP  R4, R1
        BLTU dv_n
        SUB  R4, R4, R1
        ADDI R2, R2, 1          ; bit de quotient = 1
dv_n:   ADDI R5, R5, -1
        BNE  dv_lp
        LI   R1, T1
        SW   R2, 0(R1)
        SW   R3, 1(R1)
        MOV  R1, R4
        POP  R5
        POP  R4
        RET

pd32:   PUSH R7                 ; R1 = adresse d'un nombre de 32 bits → affiché en décimal
        PUSH R4
        MOV  R4, R0
        MOV  R2, R1
        LI   R1, T1
        CALL m32cp
pd_lp:  CALL div10
        PUSH R1
        ADDI R4, R4, 1
        LI   R1, T1
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BNE  pd_lp
pd_pr:  POP  R1
        LLI  R2, 0x30
        ADD  R1, R1, R2
        CALL fp_putc
        ADDI R4, R4, -1
        BNE  pd_pr
        POP  R4
        POP  R7
        RET

; =============================================================================
;  8. Commandes du moniteur : FS, LS, CAT
; =============================================================================
; fs_rep : R1 = 0 → « OK » ; < 0x1000 → erreur de carte ; sinon message du système de fichiers.
fs_rep: TST  R1
        BNE  fr_e
        LI   R1, msg_ok
        CALL fp_putsp
        JAL  fp_main
fr_e:   MOV  R4, R1
        LI   R2, 0x1000
        CMP  R1, R2
        BGEU fr_fs
        JAL  sd_rep
fr_fs:  SUB  R1, R1, R2         ; 1..8
        BEQ  fr_unk
        ADDI R2, R0, 9
        CMP  R1, R2
        BGEU fr_unk
        LI   R2, fs_msgs
        ADD  R2, R2, R1
        LW   R1, -1(R2)
        CALL fp_putsp
        JAL  fp_main
fr_unk: MOV  R1, R4             ; code inconnu : affiché comme les erreurs de carte
        JAL  sd_rep

cmd_fs: LI   R2, FS_OK   ; cmd_fs: STV  R0, FS_OK, R2      ; force un nouveau montage : « OK » ou la raison de l'échec
SW   R0, 0(R2)
        CALL fs_mount
        J    fs_rep

cmd_ls: CALL fs_ens
        TST  R1
        BNE  fs_rep
        CALL dir_open
ls_lp:  CALL dir_next
        TST  R1
        BEQ  ls_ent
        LI   R2, E_END
        CMP  R1, R2
        BNE  fs_rep
        JAL  fp_main               ; fin du répertoire
ls_ent: CALL de_kind
        TST  R1
        BNE  ls_k
        JAL  fp_main               ; 0 : plus rien après
ls_k:   ADDI R2, R1, -3
        BEQ  ls_ok
        ADDI R2, R1, -4
        BNE  ls_lp
ls_ok:  MOV  R4, R0             ; colonne
        MOV  R5, R0             ; n° d'octet du nom
ls_nm:  MOV  R1, R5
        CALL de_byte
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  ls_nx
        CALL fp_putc
        ADDI R4, R4, 1
ls_nx:  ADDI R5, R5, 1
        ADDI R2, R0, 8
        CMP  R5, R2
        BNE  ls_nm
        LLI  R1, 8
        CALL de_byte
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  ls_pad             ; pas d'extension
        LLI  R1, 0x2E
        CALL fp_putc
        ADDI R4, R4, 1
        LLI  R5, 8
ls_e:   MOV  R1, R5
        CALL de_byte
        LLI  R2, 0x20
        CMP  R1, R2
        BEQ  ls_pad
        CALL fp_putc
        ADDI R4, R4, 1
        ADDI R5, R5, 1
        ADDI R2, R0, 11
        CMP  R5, R2
        BNE  ls_e
ls_pad: LLI  R1, 0x20
        CALL fp_putc
        ADDI R4, R4, 1
        LLI  R2, 14
        CMP  R4, R2
        BLTU ls_pad
        CALL de_kind
        ADDI R2, R1, -4
        BEQ  ls_dir
        LLI  R1, 14
        CALL de_word
        CALL swap16
        LI   R2, T2
        SW   R1, 0(R2)
        LLI  R1, 15
        CALL de_word
        CALL swap16
        LI   R2, T2
        SW   R1, 1(R2)
        LI   R1, T2
        CALL pd32
        J    ls_cr
ls_dir: LI   R1, msg_dir
        CALL fp_putsp
ls_cr:  LLI  R1, 13
        CALL fp_putc
        J    ls_lp

; nm_find : R4 = ligne après la commande → analyse le nom, monte, cherche le fichier → R1 = 0 / code
nm_find:
        PUSH R7
        MOV  R1, R4
        CALL fs_pname
        TST  R1
        BNE  nf_ret
        MOV  R4, R2             ; reste de la ligne (arguments éventuels)
        CALL fs_ens
        TST  R1
        BNE  nf_ret
        CALL fs_find
nf_ret: POP  R7
        RET

cmd_cat:
        CALL nm_find
        TST  R1
        BNE  fs_rep
        LI   R1, FS_ATTR   ; LDV  R1, FS_ATTR
        LW   R1, 0(R1)
        LLI  R2, 0x10
        AND  R1, R1, R2
        BEQ  ct_f
        LI   R1, E_ISDIR
        J    fs_rep
ct_f:   LLI  R1, 2
        LI   R2, FS_MODE   ; STV  R1, FS_MODE, R2
        SW   R1, 0(R2)
        LI   R2, FS_LIMIT   ; STV  R0, FS_LIMIT, R2
        SW   R0, 0(R2)
        CALL fs_rd
        TST  R1
        BNE  fs_rep
        LI   R1, LASTCH   ; LDV  R1, LASTCH
        LW   R1, 0(R1)
        TST  R1
        BEQ  ct_e               ; fichier vide
        LLI  R2, 13
        CMP  R1, R2
        BEQ  ct_e               ; déjà à la ligne
        LLI  R1, 13
        CALL fp_putc
ct_e:   JAL  fp_main

fs_rl:  JAL  fs_rep
ld_err: LI   R1, msg_err
        CALL fp_puts
        JAL  fp_main

cmd_rm: MOV  R1, R4
        CALL fs_pname
        TST  R1
        BNE  fs_rl
        CALL fs_del
        JAL  fs_rep

; RUN nom : charge un programme .IMX (1er mot = adresse de chargement, puis les mots) et l'exécute (retour par RET)
cmd_run:
        CALL nm_find
        TST  R1
        BNE  fs_rl
        LI   R1, FS_N
        LW   R2, 4(R1)          ; l'extension doit être « IMX »
        LI   R3, 0x494D
        CMP  R2, R3
        BNE  ld_err
        LLI  R1, 1
        LI   R2, FS_HDR   ; STV  R1, FS_HDR, R2
        SW   R1, 0(R2)
        LI   R1, 0x7C00
        LI   R2, FS_LIMIT   ; STV  R1, FS_LIMIT, R2
        SW   R1, 0(R2)
        LI   R2, FS_MODE   ; STV  R0, FS_MODE, R2
        SW   R0, 0(R2)
        CALL fs_rd
        TST  R1
        BNE  fs_rl
        LI   R3, FS_ENTRY   ; LDV  R3, FS_ENTRY
        LW   R3, 0(R3)
        JALR R7, R3, 0
        JAL  fp_main

; ---- API pour les programmes (jump table 0x15) : R1 = opération, R5 détruit ----
;   6 à 10 : lecture et écriture EN FLUX, dans l'extension 0x9000 (outils/monitor_ext.asm, rapport 08 M6).
;   0 monter ; 1 nom (R2 = chaîne, 1 caractère par mot) ; 2 taille → R2 = octets (poids faible), R3 = poids fort ;
;   3 lire  (R2 = destination, R3 = mode 0/1, R4 = adresse haute exclusive) → R2 = mots écrits ;
;   4 écrire (R2 = source, R3 = mode 0/1, R4 = nombre d'octets) ; 5 supprimer. Résultat R1 = 0 ou code d'erreur.
fs_api: PUSH R7
        TST  R1
        BNE  ap_1
        CALL fs_ens
        J    ap_ret
ap_1:   ADDI R5, R1, -1
        BNE  ap_2
        MOV  R1, R2
        CALL fs_pname
        J    ap_ret
ap_2:   ADDI R5, R1, -2
        BNE  ap_3
        CALL fs_ens
        TST  R1
        BNE  ap_ret
        CALL fs_find
        TST  R1
        BNE  ap_ret
        LI   R3, FS_SIZE
        LW   R2, 0(R3)
        LW   R3, 1(R3)
        J    ap_ret
ap_3:   ADDI R5, R1, -3
        BNE  ap_4
        LI   R5, FS_SRC   ; STV  R2, FS_SRC, R5
        SW   R2, 0(R5)
        LI   R5, FS_MODE   ; STV  R3, FS_MODE, R5
        SW   R3, 0(R5)
        LI   R5, FS_LIMIT   ; STV  R4, FS_LIMIT, R5
        SW   R4, 0(R5)
        LI   R5, FS_HDR   ; STV  R0, FS_HDR, R5
        SW   R0, 0(R5)
        CALL fs_ens
        TST  R1
        BNE  ap_ret
        CALL fs_find
        TST  R1
        BNE  ap_ret
        CALL fs_rd
        LI   R2, FS_CNT   ; LDV  R2, FS_CNT
        LW   R2, 0(R2)
        J    ap_ret
ap_4:   ADDI R5, R1, -4
        BNE  ap_5
        LI   R5, FS_SRC   ; STV  R2, FS_SRC, R5
        SW   R2, 0(R5)
        LI   R5, FS_MODE   ; STV  R3, FS_MODE, R5
        SW   R3, 0(R5)
        LI   R5, FS_LEN
        SW   R4, 0(R5)
        SW   R0, 1(R5)
        CALL fs_wr
        J    ap_ret
ap_5:   ADDI R5, R1, -5
        BNE  ap_bad
        CALL fs_del
        J    ap_ret
ap_bad: LI   R5, EXT_API        ; opérations 6 à 10 (flux) : extension 0x9000 ; R1 et R2-R4 sont intacts ; code inconnu → E_NAME
        JALR R7, R5, 0
ap_ret: POP  R7
        RET

; ---- messages ----
msg_dir:
        .word 0x3C44, 0x4952, 0x3E00
fs_m1:
        .word 0x7061, 0x7320, 0x6465, 0x2046, 0x4154, 0x3332, 0x0D00
fs_m2:
        .word 0x696E, 0x7472, 0x6F75, 0x7661, 0x626C, 0x650D, 0x0000
fs_m3:
        .word 0x6E6F, 0x6D20, 0x382E, 0x3320, 0x696E, 0x7661, 0x6C69, 0x6465
        .word 0x0D00
fs_m4:
        .word 0x72E9, 0x7065, 0x7274, 0x6F69, 0x7265, 0x2070, 0x6C65, 0x696E
        .word 0x0D00
fs_m5:
        .word 0x6361, 0x7274, 0x6520, 0x706C, 0x6569, 0x6E65, 0x0D00
fs_m6:
        .word 0x7472, 0x6F70, 0x2067, 0x7261, 0x6E64, 0x0D00
fs_m7:
        .word 0x4641, 0x5420, 0x636F, 0x7272, 0x6F6D, 0x7075, 0x650D, 0x0000
fs_m8:
        .word 0x646F, 0x7373, 0x6965, 0x720D, 0x0000
fs_msgs: .word fs_m1, fs_m2, fs_m3, fs_m4, fs_m5, fs_m6, fs_m7, fs_m8

; ---- commandes à plusieurs lettres : nom (0 final) puis adresse du gestionnaire ----
; wc_try : R1 = 1re lettre, R4 = début de la ligne. Si la ligne commence par un de ces mots (suivi d'un
; espace ou de la fin), saute au gestionnaire avec R4 = reste de la ligne. Sinon revient (R1, R4 intacts).
wc_try: PUSH R7
        PUSH R1
        LI   R5, EXT_TAB
wt_ent: LW   R1, 0(R5)
        TST  R1
        BEQ  wt_none            ; fin de la table
        MOV  R2, R4
wt_cmp: LW   R3, 0(R2)
        LLI  R1, 0x61
        CMP  R3, R1
        BLTU wt_u
        LLI  R1, 0x7B
        CMP  R3, R1
        BGEU wt_u
        ADDI R3, R3, -32
wt_u:   LW   R1, 0(R5)
        TST  R1
        BEQ  wt_term
        CMP  R1, R3
        BNE  wt_skip
        ADDI R5, R5, 1
        ADDI R2, R2, 1
        J    wt_cmp
wt_term:
        TST  R3
        BEQ  wt_hit
        LLI  R1, 0x20
        CMP  R3, R1
        BEQ  wt_hit
wt_skip:
        LW   R1, 0(R5)          ; avance jusqu'au 0 final du nom
        ADDI R5, R5, 1
        TST  R1
        BNE  wt_skip
        ADDI R5, R5, 1          ; saute l'adresse du gestionnaire
        J    wt_ent
wt_hit: LW   R3, 1(R5)
        MOV  R4, R2
        JALR R0, R3, 0
wt_none:
        POP  R1
        POP  R7
        RET

; (la table des mots-commandes, EXT_TAB, est dans la ROM d'extension : outils/monitor_ext.asm ; 36 mots gagnés ici, rapport 15 §21)

; ---- sauts vers le début du moniteur (trop loin pour un CALL/JAL direct) ----
fp_putc: LLI R2, 0x10           ; table de saut : putc
        JALR R0, R2, 0
fp_puts: LLI R2, 0x12
        JALR R0, R2, 0
fp_getc: LLI R2, 0x11           ; table de saut : getc
        JALR R0, R2, 0
fp_putsp: LI  R2, putsp
        JALR R0, R2, 0
fp_main: LI   R2, main
        JALR R0, R2, 0
fp_parse: LI  R2, parse_hex
        JALR R0, R2, 0
; =============================================================================
; readline : saisie d'une ligne dans BUF avec écho, curseur mobile et historique.
;   ← → déplacent le curseur, Début / Fin, Suppr, retour arrière et insertion à n'importe quelle position,
;   ↑ ↓ rappellent les 4 dernières lignes (31 caractères au plus). Entrée valide.
;   Codes internes (clavier USB : voir les tables ; terminal : Ctrl-A/B/D/E/F/N/P ou flèches ESC [ A..H) :
;   1 Début, 2 ←, 4 Suppr, 5 Fin, 6 →, 14 ↓, 16 ↑.
; Point d'entrée : readline (relais au début du moniteur) → rl_main (ici, vers la fin).
; Renvoie R1 = longueur. BUF est terminé par 0 (VARS+1 = longueur). Passe à la ligne à la fin. Préserve R4, R5.
;   Dans la routine : R4 = longueur, R5 = position du curseur.
; Variables RLV : +0 prochaine case de l'historique (0..3), +1 nombre de lignes mémorisées (0..4),
;   +2 position de consultation (0 = ligne en cours), +3 heure (rl_pol).
; Historique : 4 entrées de 32 mots à HIST (mot 0 = longueur, puis les caractères).
; La suite de l'éditeur (historique, séquences ESC, mémorisation) est dans la page 0x0F60 : voir PARTIE 2.
; =============================================================================
.equ RLV,   0x0F0A
.equ HIST,  0x7E00
.equ TIMER, 0xF020

rl_main:
        PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R0             ; longueur
        MOV  R5, R0             ; position du curseur
        LI   R2, RLV
        SW   R0, 2(R2)          ; on n'est pas dans l'historique
rl_lp:  CALL fp_getc
rl_dp:  ADDI R2, R0, 13
        CMP  R1, R2
        BEQ  rl_end
        ADDI R2, R0, 8
        CMP  R1, R2
        BEQ  rl_bs
        ADDI R2, R0, 2
        CMP  R1, R2
        BEQ  rl_lf
        ADDI R2, R0, 6
        CMP  R1, R2
        BEQ  rl_rt
        LLI  R2, 16
        CMP  R1, R2
        BEQ  rl_up
        ADDI R2, R0, 14
        CMP  R1, R2
        BEQ  rl_dn
        ADDI R2, R0, 1
        CMP  R1, R2
        BEQ  rl_hm
        ADDI R2, R0, 5
        CMP  R1, R2
        BEQ  rl_nd
        ADDI R2, R0, 4
        CMP  R1, R2
        BEQ  rl_dl
        LLI  R2, 27
        CMP  R1, R2
        BEQ  rl_esc
        LLI  R2, 0x20
        CMP  R1, R2
        BLTU rl_lp              ; autres codes de contrôle ignorés
        LLI  R2, 79
        CMP  R4, R2
        BGEU rl_lp              ; tampon plein
        PUSH R1                 ; --- insertion du caractère R1 à la position R5
        MOV  R3, R4
rl_i1:  CMP  R3, R5
        BEQ  rl_i2
        LI   R2, BUF
        ADD  R2, R2, R3
        LW   R1, -1(R2)
        SW   R1, 0(R2)
        ADDI R3, R3, -1
        J    rl_i1
rl_i2:  POP  R1
        LI   R2, BUF
        ADD  R2, R2, R5
        SW   R1, 0(R2)
        ADDI R4, R4, 1
        ADDI R5, R5, 1
        CALL fp_putc               ; écho du caractère
        MOV  R1, R0
        CALL rl_tl              ; réécrit la suite de la ligne (rien si on est en bout de ligne)
        J    rl_lp

rl_bs:  TST  R5                 ; retour arrière : recule d'une case puis supprime
        BEQ  rl_lp
        CALL rl_l1
        J    rl_del
rl_dl:  CMP  R5, R4             ; Suppr : supprime le caractère sous le curseur
        BGEU rl_lp
rl_del: MOV  R3, R5
        ADDI R4, R4, -1
rl_d1:  CMP  R3, R4
        BGEU rl_d2
        LI   R2, BUF
        ADD  R2, R2, R3
        LW   R1, 1(R2)
        SW   R1, 0(R2)
        ADDI R3, R3, 1
        J    rl_d1
rl_d2:  ADDI R1, R0, 1         ; réécrit la suite, plus un espace pour effacer le dernier caractère
        CALL rl_tl
        J    rl_lp

rl_lf:  CALL rl_l1
        J    rl_lp
rl_rt:  CALL rl_r1
        J    rl_lp
rl_hm:  TST  R5
        BEQ  rl_lp
        CALL rl_l1
        J    rl_hm
rl_nd:  CALL rl_ed
        J    rl_lp
rl_up:  JAL  rl_up2             ; historique et séquences ESC : PARTIE 2 (trop loin pour un Bcc)
rl_dn:  JAL  rl_dn2
rl_esc: JAL  rl_esc2

rl_end: JAL  rl_end2            ; validation de la ligne : PARTIE 2

; rl_l1 : curseur d'une case à gauche (sans effacer). rl_r1 : d'une case à droite (en réécrivant le caractère).
; rl_ed : curseur tout à droite.
rl_l1:  TST  R5
        BEQ  rl_ret
        ADDI R5, R5, -1
        LLI  R1, 2
        J    fp_putc
rl_r1:  CMP  R5, R4
        BGEU rl_ret
        LI   R2, BUF
        ADD  R2, R2, R5
        LW   R1, 0(R2)
        ADDI R5, R5, 1
        J    fp_putc            ; saut sans lien : retour direct à l'appelant
rl_ed:  PUSH R7
rl_ed1: CMP  R5, R4
        BGEU rl_ed2
        CALL rl_r1
        J    rl_ed1
rl_ed2: POP  R7
rl_ret: RET

; rl_tl : réécrit BUF[R5..R4), puis R1 espace(s) (0 ou 1), puis ramène le curseur à la position R5.
rl_tl:  PUSH R7
        PUSH R5
        PUSH R1
rl_t1:  CMP  R5, R4
        BGEU rl_t2
        LI   R2, BUF
        ADD  R2, R2, R5
        LW   R1, 0(R2)
        ADDI R5, R5, 1
        CALL fp_putc
        J    rl_t1
rl_t2:  POP  R1
        TST  R1
        BEQ  rl_t3
        LLI  R1, 32
        CALL fp_putc
        ADDI R5, R5, 1
rl_t3:  LW   R2, 0(R6)          ; position d'origine
        CMP  R5, R2
        BEQ  rl_t4
        ADDI R5, R5, -1
        LLI  R1, 2
        CALL fp_putc
        J    rl_t3
rl_t4:  POP  R5
        POP  R7
        RET

; -----------------------------------------------------------------------------
; Messages (1 caractère Latin-1 par mot)
; -----------------------------------------------------------------------------
msg_banner:
        .word 0x494D, 0x2D31, 0x204D, 0x6F6E, 0x6974, 0x6575, 0x7220, 0x7630
        .word 0x2E32, 0x2046, 0x4154, 0x3332, 0x0D00
msg_prompt: .string "> "
msg_colon:
        .word 0x3A20, 0x0000
msg_err:    .string "?\r"
msg_help:
        .word 0x5220, 0x6120, 0x2020, 0x2020, 0x2020, 0x206C, 0x6972, 0x6520
        .word 0x756E, 0x206D, 0x6F74, 0x0D57, 0x2061, 0x2076, 0x2020, 0x2020
        .word 0x2020, 0xE963, 0x7269, 0x7265, 0x2075, 0x6E20, 0x6D6F, 0x740D
        .word 0x4420, 0x6120, 0x2020, 0x2020, 0x2020, 0x2036, 0x3420, 0x6D6F
        .word 0x7473, 0x0D45, 0x2061, 0x2020, 0x2020, 0x2020, 0x2020, 0x7361
        .word 0x6973, 0x6972, 0x2064, 0x6573, 0x206D, 0x6F74, 0x7320, 0x2876
        .word 0x6964, 0x6520, 0x3D20, 0x6669, 0x6E29, 0x0D47, 0x2061, 0x2020
        .word 0x2020, 0x2020, 0x2020, 0x6578, 0xE963, 0x7574, 0x6572, 0x0D43
        .word 0x2020, 0x2020, 0x2020, 0x2020, 0x2020, 0x6566, 0x6661, 0x6365
        .word 0x7220, 0x6C27, 0xE963, 0x7261, 0x6E0D, 0x4B20, 0x2020, 0x2020
        .word 0x2020, 0x2020, 0x2063, 0x6F64, 0x6573, 0x2063, 0x6C61, 0x7669
        .word 0x6572, 0x0D49, 0x2020, 0x2020, 0x2020, 0x2020, 0x2020, 0x696E
        .word 0x6974, 0x2053, 0x440D, 0x5320, 0x6E20, 0x6120, 0x5B63, 0x5D20
        .word 0x2073, 0x6175, 0x7665, 0x7220, 0x6320, 0x7365, 0x6374, 0x6575
        .word 0x7273, 0x2062, 0x7275, 0x7473, 0x0D4C, 0x206E, 0x2061, 0x205B
        .word 0x635D, 0x2020, 0x6368, 0x6172, 0x6765, 0x7220, 0x6320, 0x7365
        .word 0x6374, 0x6575, 0x7273, 0x2062, 0x7275, 0x7473, 0x0D46, 0x5320
        .word 0x2020, 0x2020, 0x2020, 0x2020, 0x6D6F, 0x6E74, 0x6572, 0x206C
        .word 0x6120, 0x6361, 0x7274, 0x6520, 0x4641, 0x5433, 0x320D, 0x4C53
        .word 0x2020, 0x2020, 0x2020, 0x2020, 0x2066, 0x6963, 0x6869, 0x6572
        .word 0x730D, 0x4341, 0x5420, 0x6E6F, 0x6D20, 0x2020, 0x2020, 0x6166
        .word 0x6669, 0x6368, 0x6572, 0x0D52, 0x4D20, 0x6E6F, 0x6D20, 0x2020
        .word 0x2020, 0x2073, 0x7570, 0x7072, 0x696D, 0x6572, 0x0D52, 0x554E
        .word 0x206E, 0x6F6D, 0x205B, 0x785D, 0x206C, 0x616E, 0x6365, 0x7220
        .word 0x756E, 0x202E, 0x494D, 0x580D, 0x4C53, 0x202F, 0x7573, 0x6220
        .word 0x2020, 0x2020, 0x636C, 0xE920, 0x5553, 0x420D, 0x4350, 0x202F
        .word 0x7573, 0x622F, 0x6120, 0x5B2F, 0x7364, 0x2F62, 0x5D20, 0x636F
        .word 0x7069, 0x6572, 0x0D43, 0x5020, 0x2F73, 0x642F, 0x6120, 0x5B2F
        .word 0x7573, 0x622F, 0x625D, 0x2063, 0x6F70, 0x6965, 0x720D, 0x0000
; Tables HID -> caractere (AZERTY, Latin-1), compactees : 2 caracteres par mot (code HID pair = octet haut)
.org 0x0E9A
TAB_N:
        .word 0x0000     ; HID 0x00-0x01
        .word 0x0000     ; HID 0x02-0x03
        .word 0x7162     ; HID 0x04-0x05
        .word 0x6364     ; HID 0x06-0x07
        .word 0x6566     ; HID 0x08-0x09
        .word 0x6768     ; HID 0x0A-0x0B
        .word 0x696A     ; HID 0x0C-0x0D
        .word 0x6B6C     ; HID 0x0E-0x0F
        .word 0x2C6E     ; HID 0x10-0x11
        .word 0x6F70     ; HID 0x12-0x13
        .word 0x6172     ; HID 0x14-0x15
        .word 0x7374     ; HID 0x16-0x17
        .word 0x7576     ; HID 0x18-0x19
        .word 0x7A78     ; HID 0x1A-0x1B
        .word 0x7977     ; HID 0x1C-0x1D
        .word 0x26E9     ; HID 0x1E-0x1F
        .word 0x2227     ; HID 0x20-0x21
        .word 0x282D     ; HID 0x22-0x23
        .word 0xE85F     ; HID 0x24-0x25
        .word 0xE7E0     ; HID 0x26-0x27
        .word 0x0D1B     ; HID 0x28-0x29
        .word 0x0809     ; HID 0x2A-0x2B
        .word 0x2029     ; HID 0x2C-0x2D
        .word 0x3D5E     ; HID 0x2E-0x2F
        .word 0x242A     ; HID 0x30-0x31
        .word 0x2A6D     ; HID 0x32-0x33
        .word 0xF9B2     ; HID 0x34-0x35
        .word 0x3B3A     ; HID 0x36-0x37
        .word 0x2100     ; HID 0x38-0x39
        .word 0x0000     ; HID 0x3A-0x3B
        .word 0x0000     ; HID 0x3C-0x3D
        .word 0x0000     ; HID 0x3E-0x3F
        .word 0x0000     ; HID 0x40-0x41
        .word 0x0000     ; HID 0x42-0x43
        .word 0x0000     ; HID 0x44-0x45
        .word 0x0000     ; HID 0x46-0x47
        .word 0x0000     ; HID 0x48-0x49
        .word 0x0100     ; HID 0x4A-0x4B
        .word 0x0405     ; HID 0x4C-0x4D
        .word 0x0006     ; HID 0x4E-0x4F
        .word 0x020E     ; HID 0x50-0x51
        .word 0x1000     ; HID 0x52-0x53
        .word 0x2F2A     ; HID 0x54-0x55
        .word 0x2D2B     ; HID 0x56-0x57
        .word 0x0D31     ; HID 0x58-0x59
        .word 0x3233     ; HID 0x5A-0x5B
        .word 0x3435     ; HID 0x5C-0x5D
        .word 0x3637     ; HID 0x5E-0x5F
        .word 0x3839     ; HID 0x60-0x61
        .word 0x302E     ; HID 0x62-0x63
        .word 0x3C00     ; HID 0x64-0x65
TAB_S:
        .word 0x0000     ; HID 0x00-0x01
        .word 0x0000     ; HID 0x02-0x03
        .word 0x5142     ; HID 0x04-0x05
        .word 0x4344     ; HID 0x06-0x07
        .word 0x4546     ; HID 0x08-0x09
        .word 0x4748     ; HID 0x0A-0x0B
        .word 0x494A     ; HID 0x0C-0x0D
        .word 0x4B4C     ; HID 0x0E-0x0F
        .word 0x3F4E     ; HID 0x10-0x11
        .word 0x4F50     ; HID 0x12-0x13
        .word 0x4152     ; HID 0x14-0x15
        .word 0x5354     ; HID 0x16-0x17
        .word 0x5556     ; HID 0x18-0x19
        .word 0x5A58     ; HID 0x1A-0x1B
        .word 0x5957     ; HID 0x1C-0x1D
        .word 0x3132     ; HID 0x1E-0x1F
        .word 0x3334     ; HID 0x20-0x21
        .word 0x3536     ; HID 0x22-0x23
        .word 0x3738     ; HID 0x24-0x25
        .word 0x3930     ; HID 0x26-0x27
        .word 0x0D1B     ; HID 0x28-0x29
        .word 0x0809     ; HID 0x2A-0x2B
        .word 0x20B0     ; HID 0x2C-0x2D
        .word 0x2BA8     ; HID 0x2E-0x2F
        .word 0xA3B5     ; HID 0x30-0x31
        .word 0xB54D     ; HID 0x32-0x33
        .word 0x2500     ; HID 0x34-0x35
        .word 0x2E2F     ; HID 0x36-0x37
        .word 0xA700     ; HID 0x38-0x39
        .word 0x0000     ; HID 0x3A-0x3B
        .word 0x0000     ; HID 0x3C-0x3D
        .word 0x0000     ; HID 0x3E-0x3F
        .word 0x0000     ; HID 0x40-0x41
        .word 0x0000     ; HID 0x42-0x43
        .word 0x0000     ; HID 0x44-0x45
        .word 0x0000     ; HID 0x46-0x47
        .word 0x0000     ; HID 0x48-0x49
        .word 0x0100     ; HID 0x4A-0x4B
        .word 0x0405     ; HID 0x4C-0x4D
        .word 0x0006     ; HID 0x4E-0x4F
        .word 0x020E     ; HID 0x50-0x51
        .word 0x1000     ; HID 0x52-0x53
        .word 0x2F2A     ; HID 0x54-0x55
        .word 0x2D2B     ; HID 0x56-0x57
        .word 0x0D31     ; HID 0x58-0x59
        .word 0x3233     ; HID 0x5A-0x5B
        .word 0x3435     ; HID 0x5C-0x5D
        .word 0x3637     ; HID 0x5E-0x5F
        .word 0x3839     ; HID 0x60-0x61
        .word 0x302E     ; HID 0x62-0x63
        .word 0x3E00     ; HID 0x64-0x65
; =============================================================================
; PARTIE 2 de l'éditeur de ligne (placée à la fin de la zone du moniteur, à partir de 0x0F60)
; =============================================================================
.org 0x0F60
rp_lp:  JAL  rl_lp

rl_end2: LI   R2, BUF
        ADD  R2, R2, R4
        SW   R0, 0(R2)          ; 0 final
        LI   R2, VARS
        SW   R4, 1(R2)          ; LONGUEUR
        CALL rl_sv              ; mémorise la ligne dans l'historique
        ADDI R1, R0, 13
        CALL fp_putc
        MOV  R1, R4
        POP  R5
        POP  R4
        POP  R7
        RET

rl_up2: LI   R2, RLV            ; ↑ : ligne plus ancienne
        LW   R1, 2(R2)
        LW   R3, 1(R2)
        CMP  R1, R3
        BGEU rp_lp
        ADDI R1, R1, 1
        J    rl_hs
rl_dn2: LI   R2, RLV            ; ↓ : ligne plus récente (0 = ligne vide)
        LW   R1, 2(R2)
        TST  R1
        BEQ  rp_lp
        ADDI R1, R1, -1
rl_hs:  SW   R1, 2(R2)          ; R1 = nouvelle position dans l'historique
        CALL rl_ed              ; curseur en fin de ligne
rl_h1:  TST  R4                 ; efface la ligne affichée (retour arrière en boucle)
        BEQ  rl_h2
        ADDI R4, R4, -1
        ADDI R1, R0, 8
        CALL fp_putc
        J    rl_h1
rl_h2:  MOV  R5, R0
        LI   R2, RLV
        LW   R1, 2(R2)
        TST  R1
        BEQ  rp_lp              ; position 0 : ligne vide
        LW   R3, 0(R2)
        SUB  R3, R3, R1
        ADDI R2, R0, 3
        AND  R3, R3, R2         ; (prochaine case - position) modulo 4
        LLI  R2, 5
        SLL  R3, R3, R2
        LI   R2, HIST
        ADD  R3, R3, R2         ; R3 = adresse de l'entrée
        LW   R4, 0(R3)          ; sa longueur
rl_h3:  CMP  R5, R4
        BGEU rl_h4
        ADD  R1, R3, R5
        LW   R1, 1(R1)
        LI   R2, BUF
        ADD  R2, R2, R5
        SW   R1, 0(R2)
        ADDI R5, R5, 1
        J    rl_h3
rl_h4:  MOV  R5, R0
        CALL rl_ed              ; réaffiche la ligne rappelée, curseur à la fin
        J    rp_lp

rl_esc2: CALL rl_pol            ; ESC [ lettre : flèches du terminal (un ESC seul est ignoré après 10 ms)
        LLI  R2, 0x5B
        CMP  R1, R2
        BNE  rp_lp
        CALL rl_pol
        LLI  R2, 0x41
        SUB  R1, R1, R2         ; A B C D E F G H → 0..7
        LLI  R2, 8
        CMP  R1, R2
        BGEU rp_lp
        LI   R2, rl_et
        ADD  R2, R2, R1
        LW   R1, 0(R2)
        TST  R1
        BEQ  rp_lp
        JAL  rl_dp              ; même traitement qu'une touche
rl_et:  .word 16, 14, 6, 2, 0, 5, 0, 1     ; ↑ ↓ → ← . Fin . Début

; rl_sv : mémorise BUF (R4 caractères) dans la case suivante de l'historique (lignes vides ou > 31 caractères : non)
rl_sv:  TST  R4
        BEQ  rl_sr
        LLI  R2, 32
        CMP  R4, R2
        BGEU rl_sr
        LI   R2, RLV
        LW   R3, 0(R2)
        LLI  R1, 5
        SLL  R3, R3, R1
        LI   R1, HIST
        ADD  R3, R3, R1         ; R3 = entrée à remplir
        SW   R4, 0(R3)
        MOV  R5, R0
rl_s1:  CMP  R5, R4
        BGEU rl_s2
        LI   R1, BUF
        ADD  R1, R1, R5
        LW   R1, 0(R1)
        ADD  R2, R3, R5
        SW   R1, 1(R2)
        ADDI R5, R5, 1
        J    rl_s1
rl_s2:  LI   R2, RLV
        LW   R3, 0(R2)
        ADDI R3, R3, 1
        ADDI R1, R0, 3
        AND  R3, R3, R1
        SW   R3, 0(R2)          ; case suivante (modulo 4)
        LW   R3, 1(R2)
        ADDI R1, R0, 4
        CMP  R3, R1
        BGEU rl_sr
        ADDI R3, R3, 1
        SW   R3, 1(R2)          ; une ligne de plus en mémoire (4 au plus)
rl_sr:  RET

; rl_pol : attend un octet de l'UART au plus 10 ms → R1 = octet, ou 0xFFFF
rl_pol: LI   R2, TIMER
        LW   R3, 0(R2)
        LI   R2, RLV
        SW   R3, 3(R2)
rl_p1:  LI   R2, UART_STATUS
        LW   R1, 0(R2)
        ADDI R3, R0, 1
        AND  R1, R1, R3
        BEQ  rl_p2
        LW   R1, 1(R2)
        RET
rl_p2:  LI   R2, TIMER
        LW   R1, 0(R2)
        LI   R2, RLV
        LW   R3, 3(R2)
        SUB  R1, R1, R3
        LLI  R2, 10
        CMP  R1, R2
        BLTU rl_p1
        ADDI R1, R0, -1
        RET

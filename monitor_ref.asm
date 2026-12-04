; =============================================================================
;  IM-1 — MONITEUR DE RÉFÉRENCE v0.1 (rapport 06)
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
.equ CURSOR_POS,  0xF010
.equ CURSOR_CTRL, 0xF011
.equ VARS,        0x0F00      ; +0 CURSEUR (index), +1 LONGUEUR, +2 LIGNE, +3 COLONNE
.equ BUF,         0x0F10      ; tampon de ligne (79 caractères + 0)
.equ TAB_N,       0x0E00
.equ TAB_S,       0x0E80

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
        RET                     ; 0x0015-0x001F réservés : retour immédiat
        RET
        RET
        RET
        RET
        RET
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
        LI   R2, VARS
        LW   R3, 3(R2)          ; R3 = colonne
        LW   R4, 2(R2)          ; R4 = ligne
        ADDI R5, R0, 13
        CMP  R1, R5
        BEQ  pc_cr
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
        BEQ  gc_wt              ; rien dans la FIFO
        LW   R1, 1(R2)          ; KBD_DATA = {modificateurs, code} (retire l'événement)
        LLI  R3, 0xFF
        AND  R3, R1, R3         ; R3 = code HID
        LI   R2, 0x4000         ; AltGr (modificateur bit 6)
        AND  R2, R1, R2
        BNE  getc
        LLI  R2, 128
        CMP  R3, R2
        BGEU getc               ; code hors des tables
        LI   R2, 0x2200         ; Maj gauche (bit 1) ou Maj droite (bit 5)
        AND  R2, R1, R2
        BEQ  gc_n
        LI   R2, TAB_S
        J    gc_lk
gc_n:   LI   R2, TAB_N
gc_lk:  ADD  R2, R2, R3
        LW   R1, 0(R2)
        TST  R1
        BEQ  getc               ; 0 = pas de caractère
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
readline:
        PUSH R7
        PUSH R4
        MOV  R4, R0             ; R4 = longueur
rl_lp:  CALL getc
        ADDI R2, R0, 13
        CMP  R1, R2
        BEQ  rl_end
        ADDI R2, R0, 8
        CMP  R1, R2
        BEQ  rl_bs
        LLI  R2, 0x20
        CMP  R1, R2
        BLTU rl_lp              ; autres codes de contrôle ignorés
        LLI  R2, 79
        CMP  R4, R2
        BGEU rl_lp              ; tampon plein
        LI   R2, BUF
        ADD  R2, R2, R4
        SW   R1, 0(R2)
        ADDI R4, R4, 1
        CALL putc               ; écho
        J    rl_lp
rl_bs:  TST  R4
        BEQ  rl_lp              ; rien à effacer
        ADDI R4, R4, -1
        CALL putc               ; R1 = 8 : recule et efface
        J    rl_lp
rl_end: LI   R2, BUF
        ADD  R2, R2, R4
        SW   R0, 0(R2)          ; 0 final
        LI   R2, VARS
        SW   R4, 1(R2)          ; LONGUEUR
        ADDI R1, R0, 13
        CALL putc
        MOV  R1, R4
        POP  R4
        POP  R7
        RET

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
        CALL puts

main:   LI   R6, 0x8000         ; pile remise à neuf (un programme G a pu la déranger)
        LI   R1, msg_prompt
        CALL puts
        CALL readline
        LI   R4, BUF
m_sp:   LW   R1, 0(R4)          ; saute les espaces de tête
        LLI  R2, 0x20
        CMP  R1, R2
        BNE  m_cmd
        ADDI R4, R4, 1
        J    m_sp
m_cmd:  TST  R1
        BEQ  main               ; ligne vide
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
err:    LI   R1, msg_err        ; commande inconnue ou nombre invalide
        CALL puts
        J    main

; H : aide
cmd_h:  LI   R1, msg_help
        CALL puts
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
        CALL puts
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
        CALL puts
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

; -----------------------------------------------------------------------------
; Messages (1 caractère Latin-1 par mot)
; -----------------------------------------------------------------------------
msg_banner: .string "IM-1 Moniteur v0.1 - référence\r"
msg_prompt: .string "> "
msg_colon:  .string ": "
msg_err:    .string "?\r"
msg_help:   .string "R aaaa       lire un mot\rW aaaa vvvv  écrire un mot\rD aaaa       afficher 64 mots\rE aaaa       saisir des mots (ligne vide = fin)\rG aaaa       exécuter (retour par RET)\rC            effacer l'écran\rK            codes clavier bruts (Échap = fin)\rH            aide\r"

; =============================================================================
; Tables HID → caractère pour clavier AZERTY français (Latin-1). 0 = pas de caractère.
; Généré par outils/gen_tables.py. Flèches, F1-F12, Suppr… : 0 (ignorées en v0.1).
; =============================================================================
; ---- sans Maj ----
.org 0x0E00
        .word 0x00          ; HID 0x00 → -
        .word 0x00          ; HID 0x01 → -
        .word 0x00          ; HID 0x02 → -
        .word 0x00          ; HID 0x03 → -
        .word 0x71          ; HID 0x04 → 'q'
        .word 0x62          ; HID 0x05 → 'b'
        .word 0x63          ; HID 0x06 → 'c'
        .word 0x64          ; HID 0x07 → 'd'
        .word 0x65          ; HID 0x08 → 'e'
        .word 0x66          ; HID 0x09 → 'f'
        .word 0x67          ; HID 0x0A → 'g'
        .word 0x68          ; HID 0x0B → 'h'
        .word 0x69          ; HID 0x0C → 'i'
        .word 0x6A          ; HID 0x0D → 'j'
        .word 0x6B          ; HID 0x0E → 'k'
        .word 0x6C          ; HID 0x0F → 'l'
        .word 0x2C          ; HID 0x10 → ','
        .word 0x6E          ; HID 0x11 → 'n'
        .word 0x6F          ; HID 0x12 → 'o'
        .word 0x70          ; HID 0x13 → 'p'
        .word 0x61          ; HID 0x14 → 'a'
        .word 0x72          ; HID 0x15 → 'r'
        .word 0x73          ; HID 0x16 → 's'
        .word 0x74          ; HID 0x17 → 't'
        .word 0x75          ; HID 0x18 → 'u'
        .word 0x76          ; HID 0x19 → 'v'
        .word 0x7A          ; HID 0x1A → 'z'
        .word 0x78          ; HID 0x1B → 'x'
        .word 0x79          ; HID 0x1C → 'y'
        .word 0x77          ; HID 0x1D → 'w'
        .word 0x26          ; HID 0x1E → '&'
        .word 0xE9          ; HID 0x1F → 'é'
        .word 0x22          ; HID 0x20 → '"'
        .word 0x27          ; HID 0x21 → '''
        .word 0x28          ; HID 0x22 → '('
        .word 0x2D          ; HID 0x23 → '-'
        .word 0xE8          ; HID 0x24 → 'è'
        .word 0x5F          ; HID 0x25 → '_'
        .word 0xE7          ; HID 0x26 → 'ç'
        .word 0xE0          ; HID 0x27 → 'à'
        .word 0x0D          ; HID 0x28 → Entree
        .word 0x1B          ; HID 0x29 → Echap
        .word 0x08          ; HID 0x2A → Retour arriere
        .word 0x09          ; HID 0x2B → Tab
        .word 0x20          ; HID 0x2C → Espace
        .word 0x29          ; HID 0x2D → ')'
        .word 0x3D          ; HID 0x2E → '='
        .word 0x5E          ; HID 0x2F → '^'
        .word 0x24          ; HID 0x30 → '$'
        .word 0x2A          ; HID 0x31 → '*'
        .word 0x2A          ; HID 0x32 → '*'
        .word 0x6D          ; HID 0x33 → 'm'
        .word 0xF9          ; HID 0x34 → 'ù'
        .word 0xB2          ; HID 0x35 → '²'
        .word 0x3B          ; HID 0x36 → ';'
        .word 0x3A          ; HID 0x37 → ':'
        .word 0x21          ; HID 0x38 → '!'
        .word 0x00          ; HID 0x39 → -
        .word 0x00          ; HID 0x3A → -
        .word 0x00          ; HID 0x3B → -
        .word 0x00          ; HID 0x3C → -
        .word 0x00          ; HID 0x3D → -
        .word 0x00          ; HID 0x3E → -
        .word 0x00          ; HID 0x3F → -
        .word 0x00          ; HID 0x40 → -
        .word 0x00          ; HID 0x41 → -
        .word 0x00          ; HID 0x42 → -
        .word 0x00          ; HID 0x43 → -
        .word 0x00          ; HID 0x44 → -
        .word 0x00          ; HID 0x45 → -
        .word 0x00          ; HID 0x46 → -
        .word 0x00          ; HID 0x47 → -
        .word 0x00          ; HID 0x48 → -
        .word 0x00          ; HID 0x49 → -
        .word 0x00          ; HID 0x4A → -
        .word 0x00          ; HID 0x4B → -
        .word 0x00          ; HID 0x4C → -
        .word 0x00          ; HID 0x4D → -
        .word 0x00          ; HID 0x4E → -
        .word 0x00          ; HID 0x4F → -
        .word 0x00          ; HID 0x50 → -
        .word 0x00          ; HID 0x51 → -
        .word 0x00          ; HID 0x52 → -
        .word 0x00          ; HID 0x53 → -
        .word 0x2F          ; HID 0x54 → '/'
        .word 0x2A          ; HID 0x55 → '*'
        .word 0x2D          ; HID 0x56 → '-'
        .word 0x2B          ; HID 0x57 → '+'
        .word 0x0D          ; HID 0x58 → Entree
        .word 0x31          ; HID 0x59 → '1'
        .word 0x32          ; HID 0x5A → '2'
        .word 0x33          ; HID 0x5B → '3'
        .word 0x34          ; HID 0x5C → '4'
        .word 0x35          ; HID 0x5D → '5'
        .word 0x36          ; HID 0x5E → '6'
        .word 0x37          ; HID 0x5F → '7'
        .word 0x38          ; HID 0x60 → '8'
        .word 0x39          ; HID 0x61 → '9'
        .word 0x30          ; HID 0x62 → '0'
        .word 0x2E          ; HID 0x63 → '.'
        .word 0x3C          ; HID 0x64 → '<'
        .word 0x00          ; HID 0x65 → -
        .word 0x00          ; HID 0x66 → -
        .word 0x00          ; HID 0x67 → -
        .word 0x00          ; HID 0x68 → -
        .word 0x00          ; HID 0x69 → -
        .word 0x00          ; HID 0x6A → -
        .word 0x00          ; HID 0x6B → -
        .word 0x00          ; HID 0x6C → -
        .word 0x00          ; HID 0x6D → -
        .word 0x00          ; HID 0x6E → -
        .word 0x00          ; HID 0x6F → -
        .word 0x00          ; HID 0x70 → -
        .word 0x00          ; HID 0x71 → -
        .word 0x00          ; HID 0x72 → -
        .word 0x00          ; HID 0x73 → -
        .word 0x00          ; HID 0x74 → -
        .word 0x00          ; HID 0x75 → -
        .word 0x00          ; HID 0x76 → -
        .word 0x00          ; HID 0x77 → -
        .word 0x00          ; HID 0x78 → -
        .word 0x00          ; HID 0x79 → -
        .word 0x00          ; HID 0x7A → -
        .word 0x00          ; HID 0x7B → -
        .word 0x00          ; HID 0x7C → -
        .word 0x00          ; HID 0x7D → -
        .word 0x00          ; HID 0x7E → -
        .word 0x00          ; HID 0x7F → -
; ---- avec Maj ----
.org 0x0E80
        .word 0x00          ; HID 0x00 → -
        .word 0x00          ; HID 0x01 → -
        .word 0x00          ; HID 0x02 → -
        .word 0x00          ; HID 0x03 → -
        .word 0x51          ; HID 0x04 → 'Q'
        .word 0x42          ; HID 0x05 → 'B'
        .word 0x43          ; HID 0x06 → 'C'
        .word 0x44          ; HID 0x07 → 'D'
        .word 0x45          ; HID 0x08 → 'E'
        .word 0x46          ; HID 0x09 → 'F'
        .word 0x47          ; HID 0x0A → 'G'
        .word 0x48          ; HID 0x0B → 'H'
        .word 0x49          ; HID 0x0C → 'I'
        .word 0x4A          ; HID 0x0D → 'J'
        .word 0x4B          ; HID 0x0E → 'K'
        .word 0x4C          ; HID 0x0F → 'L'
        .word 0x3F          ; HID 0x10 → '?'
        .word 0x4E          ; HID 0x11 → 'N'
        .word 0x4F          ; HID 0x12 → 'O'
        .word 0x50          ; HID 0x13 → 'P'
        .word 0x41          ; HID 0x14 → 'A'
        .word 0x52          ; HID 0x15 → 'R'
        .word 0x53          ; HID 0x16 → 'S'
        .word 0x54          ; HID 0x17 → 'T'
        .word 0x55          ; HID 0x18 → 'U'
        .word 0x56          ; HID 0x19 → 'V'
        .word 0x5A          ; HID 0x1A → 'Z'
        .word 0x58          ; HID 0x1B → 'X'
        .word 0x59          ; HID 0x1C → 'Y'
        .word 0x57          ; HID 0x1D → 'W'
        .word 0x31          ; HID 0x1E → '1'
        .word 0x32          ; HID 0x1F → '2'
        .word 0x33          ; HID 0x20 → '3'
        .word 0x34          ; HID 0x21 → '4'
        .word 0x35          ; HID 0x22 → '5'
        .word 0x36          ; HID 0x23 → '6'
        .word 0x37          ; HID 0x24 → '7'
        .word 0x38          ; HID 0x25 → '8'
        .word 0x39          ; HID 0x26 → '9'
        .word 0x30          ; HID 0x27 → '0'
        .word 0x0D          ; HID 0x28 → Entree
        .word 0x1B          ; HID 0x29 → Echap
        .word 0x08          ; HID 0x2A → Retour arriere
        .word 0x09          ; HID 0x2B → Tab
        .word 0x20          ; HID 0x2C → Espace
        .word 0xB0          ; HID 0x2D → '°'
        .word 0x2B          ; HID 0x2E → '+'
        .word 0xA8          ; HID 0x2F → '¨'
        .word 0xA3          ; HID 0x30 → '£'
        .word 0xB5          ; HID 0x31 → 'µ'
        .word 0xB5          ; HID 0x32 → 'µ'
        .word 0x4D          ; HID 0x33 → 'M'
        .word 0x25          ; HID 0x34 → '%'
        .word 0x00          ; HID 0x35 → -
        .word 0x2E          ; HID 0x36 → '.'
        .word 0x2F          ; HID 0x37 → '/'
        .word 0xA7          ; HID 0x38 → '§'
        .word 0x00          ; HID 0x39 → -
        .word 0x00          ; HID 0x3A → -
        .word 0x00          ; HID 0x3B → -
        .word 0x00          ; HID 0x3C → -
        .word 0x00          ; HID 0x3D → -
        .word 0x00          ; HID 0x3E → -
        .word 0x00          ; HID 0x3F → -
        .word 0x00          ; HID 0x40 → -
        .word 0x00          ; HID 0x41 → -
        .word 0x00          ; HID 0x42 → -
        .word 0x00          ; HID 0x43 → -
        .word 0x00          ; HID 0x44 → -
        .word 0x00          ; HID 0x45 → -
        .word 0x00          ; HID 0x46 → -
        .word 0x00          ; HID 0x47 → -
        .word 0x00          ; HID 0x48 → -
        .word 0x00          ; HID 0x49 → -
        .word 0x00          ; HID 0x4A → -
        .word 0x00          ; HID 0x4B → -
        .word 0x00          ; HID 0x4C → -
        .word 0x00          ; HID 0x4D → -
        .word 0x00          ; HID 0x4E → -
        .word 0x00          ; HID 0x4F → -
        .word 0x00          ; HID 0x50 → -
        .word 0x00          ; HID 0x51 → -
        .word 0x00          ; HID 0x52 → -
        .word 0x00          ; HID 0x53 → -
        .word 0x2F          ; HID 0x54 → '/'
        .word 0x2A          ; HID 0x55 → '*'
        .word 0x2D          ; HID 0x56 → '-'
        .word 0x2B          ; HID 0x57 → '+'
        .word 0x0D          ; HID 0x58 → Entree
        .word 0x31          ; HID 0x59 → '1'
        .word 0x32          ; HID 0x5A → '2'
        .word 0x33          ; HID 0x5B → '3'
        .word 0x34          ; HID 0x5C → '4'
        .word 0x35          ; HID 0x5D → '5'
        .word 0x36          ; HID 0x5E → '6'
        .word 0x37          ; HID 0x5F → '7'
        .word 0x38          ; HID 0x60 → '8'
        .word 0x39          ; HID 0x61 → '9'
        .word 0x30          ; HID 0x62 → '0'
        .word 0x2E          ; HID 0x63 → '.'
        .word 0x3E          ; HID 0x64 → '>'
        .word 0x00          ; HID 0x65 → -
        .word 0x00          ; HID 0x66 → -
        .word 0x00          ; HID 0x67 → -
        .word 0x00          ; HID 0x68 → -
        .word 0x00          ; HID 0x69 → -
        .word 0x00          ; HID 0x6A → -
        .word 0x00          ; HID 0x6B → -
        .word 0x00          ; HID 0x6C → -
        .word 0x00          ; HID 0x6D → -
        .word 0x00          ; HID 0x6E → -
        .word 0x00          ; HID 0x6F → -
        .word 0x00          ; HID 0x70 → -
        .word 0x00          ; HID 0x71 → -
        .word 0x00          ; HID 0x72 → -
        .word 0x00          ; HID 0x73 → -
        .word 0x00          ; HID 0x74 → -
        .word 0x00          ; HID 0x75 → -
        .word 0x00          ; HID 0x76 → -
        .word 0x00          ; HID 0x77 → -
        .word 0x00          ; HID 0x78 → -
        .word 0x00          ; HID 0x79 → -
        .word 0x00          ; HID 0x7A → -
        .word 0x00          ; HID 0x7B → -
        .word 0x00          ; HID 0x7C → -
        .word 0x00          ; HID 0x7D → -
        .word 0x00          ; HID 0x7E → -
        .word 0x00          ; HID 0x7F → -

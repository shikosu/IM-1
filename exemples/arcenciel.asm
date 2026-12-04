; arcenciel.asm : "Hello, World!" au milieu de l'écran, chaque lettre d'une couleur d'arc-en-ciel,
;                 et les couleurs DÉFILENT d'une lettre à chaque image. Une touche (clavier USB ou terminal) = fin.
;
; Ce programme n'appelle PAS le moniteur : il écrit directement dans la mémoire d'écran (VRAM).
; Une case de la VRAM = 1 mot de 16 bits :   [15:12] couleur du fond | [11:8] couleur du texte | [7:0] caractère
;
.org 0x1100
.equ POS,     0x8481        ; case de la 1re lettre : VRAM 0x8000 + ligne 14 x 80 + colonne 33 (centré)
.equ NLET,    13            ; nombre de lettres de "Hello, World!"
.equ DELAI,   120           ; durée d'une image en millisecondes
.equ TIMER,   0xF020        ; compteur de millisecondes (se lit seulement)
.equ KBD_ST,  0xF000        ; état du clavier USB : bit 0 = une touche attend
.equ UART_ST, 0xF040        ; état de l'UART      : bit 0 = un octet attend  (+1 = la donnée reçue)

        MOV  R4, R0             ; R4 = « phase » : de combien on a décalé les couleurs (0 à 6)

; ---- dessine les 13 lettres avec les couleurs décalées de « phase » ----
image:  MOV  R1, R0             ; R1 = i : numéro de la lettre (0 à 12)
lettre: ADD  R2, R1, R4         ; R2 = i + phase
mod7:   ADDI R3, R0, 7
        CMP  R2, R3
        BLTU ok7                ; R2 < 7 : on a le reste de la division par 7
        ADDI R2, R2, -7         ; sinon on enlève 7 et on recommence
        J    mod7
ok7:    LI   R3, couleurs
        ADD  R3, R3, R2
        LW   R2, 0(R3)          ; R2 = couleurs[(i + phase) mod 7]  (un numéro de couleur de 0 à F)
        LLI  R3, 8
        SLL  R2, R2, R3         ; on la range dans les bits [11:8] = couleur du texte (fond = 0 = noir)
        LI   R3, texte
        ADD  R3, R3, R1
        LW   R3, 0(R3)          ; R3 = code de la lettre i
        OR   R2, R2, R3         ; R2 = case VRAM complète : couleur + lettre
        LI   R3, POS
        ADD  R3, R3, R1
        SW   R2, 0(R3)          ; écrit dans la VRAM : la lettre apparaît à l'écran, colorée
        ADDI R1, R1, 1
        ADDI R3, R0, NLET
        CMP  R1, R3
        BNE  lettre             ; encore des lettres ?

; ---- attend DELAI millisecondes (horloge TIMER) ----
        LI   R3, TIMER
        LW   R5, 0(R3)          ; R5 = heure de départ
attend: LW   R2, 0(R3)
        SUB  R2, R2, R5         ; R2 = temps écoulé depuis le départ
        LLI  R1, DELAI
        CMP  R2, R1
        BLTU attend             ; pas encore assez de temps : on attend

; ---- une touche a-t-elle été pressée ? ----
        ADDI R1, R0, 1          ; masque : bit 0
        LI   R3, KBD_ST
        LW   R2, 0(R3)
        AND  R2, R2, R1
        BNE  fin                ; touche du clavier USB
        LI   R3, UART_ST
        LW   R2, 0(R3)
        AND  R2, R2, R1
        BNE  fin                ; octet reçu par l'UART (touche tapée dans le terminal)

; ---- phase suivante (0 → 1 → ... → 6 → 0) et on redessine ----
        ADDI R4, R4, 1
        ADDI R2, R0, 7
        CMP  R4, R2
        BNE  image
        MOV  R4, R0
        J    image

fin:    LW   R2, 1(R3)          ; lit la touche (ça la retire) pour qu'elle ne parte pas dans le moniteur
        RET                     ; retour au moniteur

; Les 7 couleurs de l'arc-en-ciel (palette de 16 couleurs) : rouge, orange, jaune, vert, cyan, bleu, violet
couleurs: .word 0xC, 0x6, 0xE, 0xA, 0xB, 0x9, 0xD
texte:    .string "Hello, World!"

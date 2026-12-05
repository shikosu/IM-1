; =============================================================================
;  tone.asm : note pure pour tester la SORTIE SON de l'IM-1 (rapport 09)
;
;  Joue en boucle un sinus de 492 Hz (32 échantillons par période, 15 750 / 32 = 492 Hz).
;  Une touche = arrêt. Rien d'autre n'est utilisé : ni carte SD, ni vidéo, ni fichier.
;
;  À quoi ça sert : séparer « la carte et les broches sont bonnes » de « le film est mal lu ».
;    - note propre, douce, sans craquement      -> broches, format I2S et ampli sont bons
;    - note sale, grésillante, ou fausse         -> problème dans la sortie audio elle-même
;
;  Lancer :  python3 outils/im1send.py exemples/tone.asm          (par le câble USB)
;       ou   python3 outils/mkimx.py exemples/tone.asm  puis copier TONE.IMX sur la SD, « run tone.imx »
;  Volume : change VOLC. 0x03 = plein volume, 0x13 = ÷2, 0x23 = ÷4, 0x33 = ÷8 (bits 6:4 = atténuation).
; =============================================================================
.org 0x1100
.equ VOLC, 0x13               ; AUD_CTRL pendant le jeu : PLAY (bit 0) + AMP (bit 1) + volume (bits 6:4)

        PUSH R7                 ; adresse de retour vers le moniteur
        LI   R1, texte
        LLI  R5, 0x12           ; puts du moniteur
        JALR R7, R5, 0
        LI   R4, 0xF070         ; R4 = registres du son
        LLI  R1, 0x80
        SW   R1, 0(R4)          ; AUD_CTRL = 0x80 : vide la FIFO, son éteint
        MOV  R3, R0             ; R3 = position dans la table (0..15)
        LLI  R7, 15             ; masque de la position
main:   LW   R1, 2(R4)          ; AUD_STAT
        LI   R2, 0x07FF
        AND  R1, R1, R2         ; R1 = nombre de mots dans la FIFO
        LI   R2, 800
        CMP  R1, R2
        BGEU nopush             ; assez plein : on n'ajoute rien
        LI   R2, table
        ADD  R2, R2, R3
        LW   R2, 0(R2)          ; mot suivant de la table = 2 échantillons
        SW   R2, 1(R4)          ; AUD_DATA
        ADDI R3, R3, 1
        AND  R3, R3, R7         ; la table tourne
nopush: LI   R2, 512
        CMP  R1, R2
        BLTU key                ; pas encore 512 mots : on attend avant de jouer
        LI   R2, VOLC
        SW   R2, 0(R4)          ; PLAY + AMP + volume (réécrit à chaque tour, sans effet ensuite)
key:    LI   R2, 0xF000
        LW   R1, 0(R2)          ; KBD_STATUS
        ADDI R5, R0, 1
        AND  R1, R1, R5
        BEQ  main               ; pas de touche : on continue
        LW   R1, 1(R2)          ; consomme la touche
        LLI  R1, 0x80
        SW   R1, 0(R4)          ; son éteint, FIFO vidée
        POP  R7
        RET
texte:  .string "Note pure 492 Hz - une touche = arret\r"
table:
        .word 0x8094, 0xA6B8, 0xC7D3, 0xDCE2
        .word 0xE4E2, 0xDCD3, 0xC7B8, 0xA694
        .word 0x806C, 0x5A48, 0x392D, 0x241E
        .word 0x1C1E, 0x242D, 0x3948, 0x5A6C

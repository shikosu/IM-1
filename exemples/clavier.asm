; =============================================================================
;  clavier.asm : TEST DU CLAVIER USB RÉEL (rapports 03 et 05)
;
;  Affiche chaque événement du clavier tel que le matériel le donne : 4 chiffres hexadécimaux
;      MMCC   MM = modificateurs (bit 1 = Maj gauche, bit 0 = Ctrl gauche, bit 2 = Alt gauche, bit 5 = Maj droite…)
;             CC = code HID de la touche (A = 04, B = 05 … Z = 1D, 1 = 1E … 0 = 27, Entrée = 28, Echap = 29,
;                  Retour arrière = 2A, Tab = 2B, Espace = 2C, flèches : droite 4F, gauche 50, bas 51, haut 52)
;  La première ligne dit si le clavier est « énuméré » (le matériel a fini de le reconnaître).
;  Echap = fin du test.
;
;  A faire : taper quelques lettres, un chiffre, Maj + une lettre, Entrée, une flèche. Noter ce qui s'affiche.
;  Lancer : « run clavier.imx » (carte FAT32)  ou  python3 outils/im1send.py exemples/clavier.asm
; =============================================================================
.org 0x1100
.equ KBD, 0xF000            ; +0 KBD_STATUS ([0] événement en attente, [1] clavier énuméré), +1 KBD_DATA

        PUSH R7
        LI   R1, m_titre
        CALL ps
        LI   R2, KBD
        LW   R1, 0(R2)
        ADDI R3, R0, 2
        AND  R1, R1, R3
        BNE  enum_ok
        LI   R1, m_non
        CALL ps
        B    boucle
enum_ok: LI  R1, m_oui
        CALL ps
boucle: LI   R2, KBD
        LW   R1, 0(R2)
        ADDI R3, R0, 1
        AND  R1, R1, R3
        BEQ  boucle               ; rien à lire : on attend
        LW   R1, 1(R2)            ; l'événement (la lecture le retire de la file)
        MOV  R4, R1               ; R4 est conservé par les routines du moniteur
        LI   R1, m_touche
        CALL ps
        MOV  R1, R4
        CALL ph
        LLI  R1, 13
        CALL pc
        LLI  R1, 0xFF
        AND  R1, R4, R1           ; code HID seul
        LLI  R2, 0x29             ; Echap
        CMP  R1, R2
        BNE  boucle
        LI   R1, m_fin
        CALL ps
        POP  R7
        RET

; appels du moniteur : putc 0x10, puts 0x12, print_hex16 0x13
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

m_titre: .string "Test du clavier USB : tape des touches, Echap = fin\r"
m_oui:   .string "clavier enumere : oui\r---\r"
m_non:   .string "clavier enumere : NON (rien ne sera lu si le clavier n'est pas reconnu)\r---\r"
m_touche: .string "evenement MMCC = "
m_fin:   .string "fin du test clavier\r"

; hello.asm : affiche "Hello, World!" avec puts (routine du moniteur), à 0x1100
.org 0x1100
        PUSH R7                 ; sauve l'adresse de retour vers le moniteur
        LI   R1, texte          ; R1 = adresse de la chaîne (LI = 2 mots, valeur sur 16 bits)
        LLI  R5, 0x12           ; R5 = 0x0012 = puts dans la table de saut du moniteur
        JALR R7, R5, 0          ; appelle puts(R1) : affiche jusqu'au mot 0
        POP  R7                 ; récupère l'adresse de retour
        RET                     ; retour au moniteur
texte:  .string "Hello, World!\r"   ; 1 caractère par mot, puis un mot 0 final ; \r = retour à la ligne

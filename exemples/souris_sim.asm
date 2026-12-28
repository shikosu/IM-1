; =============================================================================
;  souris_sim.asm : programme des bancs tb_souris_* (rapport 01 d'Irchystem : souris et etat des touches)
;  Place en 0x0000 A LA PLACE du moniteur. Il tourne sans fin et recopie en RAM les registres de la carte E/S :
;
;    0x0F80  USB_PORTS (0xF080)         octet bas = port 1, octet haut = port 2
;    0x0F81  KBD_STATUS (0xF000)
;    0x0F82  adresse du prochain evenement clavier a ranger (0x0FA0 au depart : evenements = 0x0F82 - 0x0FA0)
;    0x0F83  derniere valeur de USB_PORTS vue (sert au journal)
;    0x0F84  SOU_X (0xF004)      0x0F85  SOU_Y (0xF005)      0x0F86  SOU_Z (0xF006)      0x0F87  SOU_RAP (0xF007)
;    0x0F88 .. 0x0F8F  TOUCHES (0xF008 .. 0xF00F)           (recopie permanente : RAM[0x0F80 + k] = registre 0xF000 + k, k = 4 .. 15)
;
;  SOU_ETAT (0xF003) n'est PAS lu en permanence (sa lecture remet a 0 les appuis [6:4]) : le banc le fait lire a la demande.
;    0x0F90  numero de demande (ecrit par le banc)        0x0F91  derniere demande servie (ecrit par le programme)
;    quand 0x0F90 != 0x0F91 : le programme lit SOU_ETAT DEUX FOIS de suite, range les deux lectures en 0x0F92 puis 0x0F93,
;    puis recopie 0x0F90 en 0x0F91.
;
;  Mode « rafale » (le banc ecrit 1 en 0x0F94) : le programme ne fait plus que lire SOU_ETAT en boucle serree et compte
;  les lectures dont le bit [4] / [5] / [6] vaut 1 (en 0x0F98 / 0x0F99 / 0x0F9A) : si chaque appui n'est vu qu'une fois,
;  ces compteurs egalent le nombre d'appuis. 0x0F94 = 0 : retour au fonctionnement normal.
;
;  Journal de USB_PORTS : chaque changement de valeur est range a 0x0F00 + n (n = 0 .. 63, le pointeur boucle ; le pointeur
;  est en 0x0F97). Le journal est tenu a jour plusieurs fois par tour, de sorte que l'etat transitoire d'une
;  souris en cours de configuration (0x2D / 0x2F) est vu.
;
;  0x0FA0 ..  evenements clavier {modificateurs, code}, dans l'ordre (chaque lecture de KBD_DATA retire un evenement).
;
;  Registres : R2 = 0x0F80, R3 = 0xF000, R4 = 0xF080, R5 = prochain evenement, R1 / R6 = travail, R7 = adresse de retour.
;  Fabriquer : python3 outils/im1asm.py exemples/souris_sim.asm build/souris_prog.hex
; =============================================================================
.org 0x0000

        LI   R2, 0x0F80           ; zone des resultats
        LI   R3, 0xF000           ; KBD_STATUS ; +1 = KBD_DATA, +3 = SOU_ETAT, +4 = SOU_X ... +15 = TOUCHES (mot 7)
        LI   R4, 0xF080           ; USB_PORTS
        LI   R5, 0x0FA0           ; prochain emplacement d'evenement
        SW   R5, 2(R2)            ; 0x0F82 = 0x0FA0 : aucun evenement
        LI   R1, 0xFFFF
        SW   R1, 3(R2)            ; 0x0F83 : « derniere valeur vue » impossible, la premiere lecture sera journalisee
        LI   R1, 0x0F00
        SW   R1, 23(R2)           ; 0x0F97 : pointeur du journal
        SW   R0, 16(R2)           ; 0x0F90 : demande = 0
        SW   R0, 17(R2)           ; 0x0F91 : servie = 0
        SW   R0, 20(R2)           ; 0x0F94 : mode normal
        SW   R0, 24(R2)           ; 0x0F98 .. 0x0F9A : compteurs de la rafale
        SW   R0, 25(R2)
        SW   R0, 26(R2)

loop:   LW   R1, 20(R2)           ; mode ?
        CMP  R1, R0
        BNE  rafale
        CALL plog                 ; R1 = USB_PORTS
        SW   R1, 0(R2)            ; 0x0F80
        LW   R1, 16(R2)           ; une lecture de SOU_ETAT est-elle demandee ?
        LW   R6, 17(R2)
        CMP  R1, R6
        BEQ  norq
        LW   R6, 3(R3)            ; SOU_ETAT, 1re lecture
        SW   R6, 18(R2)           ; 0x0F92
        LW   R6, 3(R3)            ; SOU_ETAT, 2e lecture (juste apres)
        SW   R6, 19(R2)           ; 0x0F93
        SW   R1, 17(R2)           ; servie
norq:   LW   R1, 4(R3)            ; SOU_X
        SW   R1, 4(R2)
        LW   R1, 5(R3)            ; SOU_Y
        SW   R1, 5(R2)
        CALL plog
        LW   R1, 6(R3)            ; SOU_Z (molette)
        SW   R1, 6(R2)
        LW   R1, 7(R3)            ; SOU_RAP (dernier rapport)
        SW   R1, 7(R2)
        LW   R1, 8(R3)            ; TOUCHES
        SW   R1, 8(R2)
        CALL plog
        LW   R1, 9(R3)
        SW   R1, 9(R2)
        LW   R1, 10(R3)
        SW   R1, 10(R2)
        LW   R1, 11(R3)
        SW   R1, 11(R2)
        CALL plog
        LW   R1, 12(R3)
        SW   R1, 12(R2)
        LW   R1, 13(R3)
        SW   R1, 13(R2)
        LW   R1, 14(R3)
        SW   R1, 14(R2)
        CALL plog
        LW   R1, 15(R3)           ; TOUCHES : modificateurs
        SW   R1, 15(R2)
        LW   R1, 0(R3)            ; KBD_STATUS
        SW   R1, 1(R2)
        LLI  R6, 1
        AND  R1, R1, R6
        BEQ  loop                 ; pas de touche en attente
        LW   R1, 1(R3)            ; KBD_DATA : retire un evenement
        SW   R1, 0(R5)
        INC  R5
        SW   R5, 2(R2)
        B    loop

; ---- mode rafale : lire SOU_ETAT sans arret et compter les appuis vus ----
rafale: LW   R1, 3(R3)            ; SOU_ETAT
        LLI  R6, 0x10
        AND  R6, R1, R6
        BEQ  rf1
        LW   R6, 24(R2)
        INC  R6
        SW   R6, 24(R2)
rf1:    LLI  R6, 0x20
        AND  R6, R1, R6
        BEQ  rf2
        LW   R6, 25(R2)
        INC  R6
        SW   R6, 25(R2)
rf2:    LLI  R6, 0x40
        AND  R6, R1, R6
        BEQ  loop
        LW   R6, 26(R2)
        INC  R6
        SW   R6, 26(R2)
        B    loop

; ---- journal de USB_PORTS : lit le registre, le range en 0x0F80 + journal s'il a change ; rend R1 = valeur lue ----
plog:   LW   R1, 0(R4)
        LW   R6, 3(R2)
        CMP  R1, R6
        BEQ  plret
        SW   R1, 3(R2)            ; nouvelle valeur vue
        LW   R6, 23(R2)           ; pointeur du journal
        SW   R1, 0(R6)
        INC  R6
        LLI  R1, 0x3F             ; boucle sur 64 entrees : 0x0F00 .. 0x0F3F
        LUI  R1, 0x0F
        AND  R6, R6, R1
        SW   R6, 23(R2)
        LW   R1, 0(R4)            ; (R1 a ete detruit : on relit ; si la valeur a encore change, le prochain appel la journalisera)
plret:  RET

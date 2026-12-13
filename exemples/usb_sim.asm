; =============================================================================
;  usb_sim.asm : programme des bancs tb_usb5_* (rapport 15, etape 5)
;  Place en 0x0000 A LA PLACE du moniteur. Il tourne sans fin et recopie en RAM, a chaque tour :
;    0x0F80  USB_PORTS (0xF080)       octet bas = port 1, octet haut = port 2
;    0x0F81  KBD_STATUS (0xF000)
;    0x0F82  adresse du prochain evenement clavier a ranger (0x0FA0 au depart : evenements = 0x0F82 - 0x0FA0)
;    0x0FA0.. les evenements clavier {modificateurs, code}, dans l'ordre (chaque lecture de KBD_DATA retire un evenement)
;  Le banc joue les appareils USB (faux clavier / fausse cle / faux appareil, low-speed ou full-speed) et relit la RAM.
;  Fabriquer : python3 outils/im1asm.py exemples/usb_sim.asm build/usb_prog.hex
; =============================================================================
.org 0x0000

        LI   R2, 0x0F80           ; zone des resultats
        LI   R3, 0xF080           ; USB_PORTS
        LI   R4, 0xF000           ; KBD_STATUS ; +1 = KBD_DATA
        LI   R5, 0x0FA0           ; prochain emplacement d'evenement
        LLI  R7, 1
        SW   R5, 2(R2)            ; 0x0F82 = 0x0FA0 : aucun evenement
loop:   LW   R1, 0(R3)
        SW   R1, 0(R2)            ; 0x0F80 = USB_PORTS
        LW   R1, 0(R4)
        SW   R1, 1(R2)            ; 0x0F81 = KBD_STATUS
        AND  R1, R1, R7
        BEQ  loop                 ; pas de touche en attente
        LW   R1, 1(R4)            ; KBD_DATA : retire un evenement
        SW   R1, 0(R5)
        INC  R5
        SW   R5, 2(R2)
        B    loop

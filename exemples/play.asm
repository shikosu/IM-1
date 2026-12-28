; =============================================================================
;  play.asm — lecteur vidéo + son de l'IM-1 (rapport 09)
;
;  Lit un fichier .IMV (fabriqué sur le Mac par outils/mkimv.py) sur la carte microSD FAT32 et le joue :
;    image : mode graphique 256 × 192, 1 bit par pixel (VID_MODE = 1, la VRAM devient l'image), ou en couleur par case de 8 × 8
;            (rapport 11), ou 256 × 144 en 16 couleurs PAR PIXEL dans la SDRAM (rapport 12) avec, au choix du fichier :
;              - une palette programmable : les 16 couleurs de l'en-tête (mots 16-31) vont dans PAL_DATA (0xF017), VID_MODE bit 3 ;
;              - un double tampon : 2 images en SDRAM, on dessine dans celle qu'on ne voit pas, puis FB_SHOW (0xF015) bascule
;    son   : FIFO de l'ampli I2S (AUD_DATA), 15 750 Hz, 8 bits
;  Lancement :  run play.imx badapple.imv      (une touche = arrêt ; à la fin, un bilan s'affiche)
;  Fabriquer PLAY.IMX :  python3 outils/mkimx.py exemples/play.asm exemples/PLAY.IMX
;
;  Comment ça tient le temps réel (30 images/s = 840 000 cycles par image) :
;    - le fichier n'est PAS lu par l'API du moniteur (elle charge un fichier entier en RAM) : le programme
;      demande seulement au moniteur où commence le fichier (1er cluster), parcourt lui-même la FAT pour
;      trouver les morceaux contigus du fichier (« extents »), puis lit chaque morceau d'un seul trait avec
;      CMD18 (lecture de plusieurs secteurs) : pas de commande ni d'attente entre deux secteurs ;
;    - le flux est lu par MOTS avec SD_WORD (0xF053) : lire un mot lance tout seul l'échange des 2 octets
;      suivants, le CPU range le mot pendant que le suivant arrive (≈ 70 cycles par mot, au lieu de ≈ 135
;      avec 2 × SD_DATA) ; la pire image de Bad Apple (4,6 Ko) + son ≈ 220 000 cycles sur 840 000 ;
;    - la cadence vient de VID_FRAME (+1 à chaque balayage, 60 par seconde) : à 30 img/s, une image tous les
;      2 balayages. On dessine juste après le début du blanking, en « course » avec le balayage, mais plus vite
;      que lui : pas de déchirure ;
;    - double tampon (drapeau bit 4 du .IMV) : plus de course avec le balayage. L'image k est lue sur la carte et dessinée
;      dans l'image cachée (BANK0/BANK1 = 504 + 2 × DBH), puis le lecteur attend le balayage prévu (VID_FRAME), écrit FB_SHOW
;      et attend que le matériel ait basculé (début du balayage suivant, ≤ 4,4 ms). Le budget par image passe de 2 800 à
;      5 500 mots (pire cas mesuré : 20 ms de lecture + dessin sur les 28,9 ms disponibles) ;
;    - le son de l'image k+1 est déjà dans la FIFO quand l'image k s'affiche (mkimv.py décale le son d'une
;      image) : la FIFO ne se vide jamais. Son et image viennent du même quartz : pas de dérive.
;
;  Registres : R4 = VB (variables, jamais modifié), R5 = 0xF050 (carte SD, jamais modifié), R6 = pile.
;  Après un appel au moniteur (API 0x15, putc, puts…), R4 et R5 sont rechargés.
;
;  Mémoire :  0x1000-…  ce programme        0x6000  variables (48 mots, R4 = 0x6010)
;             0x6100    tampon d'un secteur de FAT     0x6200  en-tête du .IMV (256 mots)
;             0x6300    table des morceaux (4 mots chacun : secteur bas, haut, nombre bas, haut ; 0 = fin)
;             0x6400    nom du fichier (1 caractère par mot)
;  Le moniteur garde 0x7C00-0x7FFF (tampons, variables du système de fichiers, pile).
; =============================================================================
.org 0x1000

.equ VB,      0x6010          ; R4 : les variables vont de VB-16 (0x6000) à VB+31 (les décalages d'une instruction vont de -32 à 31)
.equ FATBUF,  0x6100
.equ HDR,     0x6200
.equ EXT,     0x6300
.equ EXTEND,  0x63F8          ; 62 morceaux au plus (+ la marque de fin)
.equ NAME,    0x6400
.equ BUF,     0x0F10          ; ligne tapée au moniteur : « run play.imx nom »
.equ VARS,    0x0F00          ; curseur d'écran du moniteur
.equ VRAM,    0x8000
.equ IMG,     0xA000          ; image 4 bits par pixel EN SDRAM (rapport 12) : BANK0 = 504, BANK1 = 505 -> 9 216 mots linéaires 0xA000-0xC3FF
.equ BANKR,   0xF060          ; +0 BANK0, +1 BANK1
.equ FBBANK,  504             ; 1re banque de l'image 0 (FB_BANK0 du cœur)
.equ ATTR,    0x8C00          ; 384 mots d'attributs : une paire {fond, encre} par case de 8 × 8 (rapport 11)
.equ IO,      0xF000          ; +0x00 KBD_STATUS, +0x12 VID_MODE, +0x13 VID_COLORS, +0x14 VID_FRAME
.equ UART_ST, 0xF040
.equ LINKST,  0xF0F0          ; LINK_STAT (local) : [2] = carte graphique présente (rapport 16 §5.5)
.equ GFXST,   0xF0A1          ; GFX_STAT de la carte graphique : [7] = image 4 bits affichée par ELLE = image demandée (rapport 16 §6.2)
.equ SDB,     0xF050          ; +0 SD_CTRL, +1 SD_DATA, +2 SD_STATUS
.equ PVOL,    0x03          ; AUD_CTRL pendant le jeu : bit 0 PLAY, bit 1 AMP, bits 6:4 = atténuation (0x03 = plein volume, 0x13 = ÷2, 0x23 = ÷4)
.equ AUD,     0xF070          ; +0 AUD_CTRL, +1 AUD_DATA, +2 AUD_STAT
.equ CURPOS,  0xF010
; variables du système de fichiers du moniteur (outils/fs_fragment.asm), valables après l'appel « taille »
.equ FS_SH,   0x7EA1          ; log2 (secteurs par cluster)
.equ FS_FAT,  0x7EA3          ; (2) 1er secteur de la FAT
.equ FS_DAT,  0x7EA7          ; (2) secteur du cluster 2
.equ FS_CL,   0x7EC8          ; (2) 1er cluster du fichier trouvé

; ---- variables : décalages par rapport à R4 ----
.equ WLEFT,  0                ; mots restant à lire dans le secteur en cours
.equ ACTIVE, 1                ; 1 = une lecture CMD18 est en cours
.equ EN,     2                ; (2) secteurs du morceau en cours pas encore commencés
.equ EXTP,   4                ; adresse du prochain morceau dans la table
.equ ERR,    5                ; code d'erreur (0 = aucune)
.equ TGT,    6                ; valeur de VID_FRAME à attendre pour la prochaine image
.equ ACC,    7                ; accumulateur 60 / fps
.equ FPS,    8
.equ NFR,    9                ; (2) images restantes
.equ LATE,   11               ; images dessinées en retard
.equ UDF,    12               ; coupures du son (FIFO vide)
.equ SHOWN,  13               ; images affichées
.equ FC,     15               ; (2) secteur de FAT présent dans FATBUF
.equ CL,     17               ; (2) cluster courant
.equ SC,     19               ; (2) 1er cluster du morceau en cours de construction
.equ NCL,    21               ; clusters du morceau en cours de construction
.equ T0,     22               ; (2) temporaires
.equ HASAUD, 24               ; 1 = le fichier a du son
.equ FIRST,  25               ; 1 = première image (lancer le son)
.equ STOPK,  26               ; 1 = arrêté par une touche
.equ GUARD,  27               ; garde-fou du parcours de la FAT
.equ HASATT, 28               ; 2 = couleur par case de 8 × 8 (drapeau bit 1 de l'en-tête), 0 sinon : s'ajoute à VID_MODE
.equ HASFB,  30               ; 4 = image 4 bits par pixel 256 × 144 (drapeau bit 2 de l'en-tête), 0 sinon : s'ajoute à VID_MODE
.equ HASPAL, 31               ; 8 = palette programmable (drapeau bit 3 de l'en-tête : 16 couleurs aux mots 16-31), 0 sinon : s'ajoute à VID_MODE
.equ HASDB,  -1               ; 16 = double tampon (drapeau bit 4 : 2 images en SDRAM, on dessine dans la cachée puis on bascule), 0 sinon
.equ DBH,    -2               ; image cachée (0 ou 1) : celle où l'image suivante sera dessinée
.equ LIM,    29               ; fin permise du dessin en cours (adresse du dernier mot + 1), pour contrôler les jetons

; ---- codes d'erreur (affichés en hexadécimal) ----
.equ E_C17,  0x2001           ; CMD17 refusée (lecture de la FAT)
.equ E_TOK,  0x2002           ; jeton de données absent
.equ E_C18,  0x2003           ; CMD18 refusée
.equ E_FRAG, 0x2004           ; fichier en plus de 62 morceaux
.equ E_FAT,  0x2005           ; chaîne de clusters incohérente
.equ E_HDR,  0x2006           ; ce n'est pas un .IMV 256 × 192
.equ E_DATA, 0x2007           ; données d'image incohérentes

start:  PUSH R7
        LI   R4, VB
        LI   R5, SDB
        ADDI R1, R4, -16          ; variables à 0 : de VB-16 à VB+31
        LLI  R2, 47               ; 48 variables
st_z:   SW   R0, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, -1
        BGE  st_z
        ; ---- nom du fichier : 3e mot de la ligne « run play.imx nom » ----
        LI   R3, BUF
        ADDI R2, R0, 2            ; mots à sauter
nm_sk:  LW   R1, 0(R3)
        BNEI R1, 32, R7, nm_c
        ADDI R3, R3, 1
        J    nm_sk
nm_c:   TST  R1
        BEQ  go_use
        TST  R2
        BEQ  nm_cp
nm_tk:  LW   R1, 0(R3)
        TST  R1
        BEQ  go_use
        BEQI R1, 32, R7, nm_en
        ADDI R3, R3, 1
        J    nm_tk
nm_en:  ADDI R2, R2, -1
        J    nm_sk
go_use: JAL  usage                ; (sauts trop longs pour un branchement : JAL, R7 est déjà sauvé)
go_api: JAL  e_api
go_hex: JAL  e_hex
go_hdr: JAL  e_hdr
nm_cp:  LI   R2, NAME
nm_lp:  LW   R1, 0(R3)
        BEQI R1, 32, R7, nm_end
        TST  R1
        BEQ  nm_end
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        J    nm_lp
nm_end: SW   R0, 0(R2)
        ; ---- le moniteur trouve le fichier : monter, nom, taille ----
        MOV  R1, R0
        CALL api
        TST  R1
        BNE  go_api
        ADDI R1, R0, 1
        LI   R2, NAME
        CALL api
        TST  R1
        BNE  go_api
        ADDI R1, R0, 2
        CALL api
        TST  R1
        BNE  go_api
        ; ---- la carte : CS bas, vitesse rapide ; puis la liste des morceaux du fichier ----
        ADDI R1, R0, 3
        SW   R1, 0(R5)
        CALL rdb
        CALL build
        LW   R1, ERR(R4)
        TST  R1
        BNE  go_hex
        LI   R1, EXT
        SW   R1, EXTP(R4)
        ; ---- en-tête (1er secteur du fichier) ----
        LI   R3, HDR
        LI   R7, HDR+256
hd_lp:  CALL getw
        SW   R1, 0(R3)
        ADDI R3, R3, 1
        LI   R7, HDR+256          ; (R7 est détruit par CALL)
        CMP  R3, R7
        BNE  hd_lp
        LW   R1, ERR(R4)
        TST  R1
        BNE  go_hex
        LI   R3, HDR
        LW   R1, 0(R3)
        LI   R2, 0x494D           ; 'IM'
        CMP  R1, R2
        BNE  go_hdr
        LW   R1, 1(R3)
        LI   R2, 0x5631           ; 'V1'
        CMP  R1, R2
        BNE  go_hdr
        LW   R1, 3(R3)
        LI   R2, 256
        CMP  R1, R2
        BNE  go_hdr
        LW   R1, 4(R3)            ; hauteur : 192, ou 144 avec le drapeau « 4 bits par pixel »
        LLI  R2, 192
        CMP  R1, R2
        BEQ  hd_h
        LLI  R2, 144
        CMP  R1, R2
        BNE  go_hdr
        LW   R1, 9(R3)
        LLI  R2, 4
        AND  R1, R1, R2
        BEQ  go_hdr
hd_h:
        LW   R1, 5(R3)            ; fps : 1 à 60
        TST  R1
        BEQ  go_hdr
        LLI  R2, 61
        CMP  R1, R2
        BGEU go_hdr
        SW   R1, FPS(R4)
        LW   R1, 7(R3)
        SW   R1, NFR(R4)
        LW   R1, 8(R3)
        SW   R1, NFR+1(R4)
        LW   R1, 9(R3)
        LLI  R2, 1
        AND  R2, R1, R2
        SW   R2, HASAUD(R4)
        LLI  R2, 2
        AND  R2, R1, R2           ; drapeau « couleur par case » : 0 ou 2
        SW   R2, HASATT(R4)
        LLI  R2, 4
        AND  R2, R1, R2           ; drapeau « 4 bits par pixel » : 0 ou 4
        SW   R2, HASFB(R4)
        LLI  R2, 8
        AND  R2, R1, R2           ; drapeau « palette programmable » : 0 ou 8
        SW   R2, HASPAL(R4)
        LLI  R2, 16
        AND  R1, R1, R2           ; drapeau « double tampon » : 0 ou 16 (n'a de sens qu'avec les 4 bits par pixel)
        SW   R1, HASDB(R4)
        TST  R1
        BEQ  hd_db
        LW   R1, HASFB(R4)
        TST  R1
        BEQ  go_hdr
hd_db:        ; ---- écran graphique effacé, son prêt (FIFO vidée, ampli allumé, pas encore PLAY) ----
        LI   R2, AUD
        LLI  R1, 0x82
        SW   R1, 0(R2)
        LI   R1, VRAM
        LI   R2, VRAM+3072
cl_g:   SW   R0, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  cl_g
        LI   R1, ATTR             ; attributs à 0 : rien de périmé d'un film précédent
        LI   R2, ATTR+384
cl_a:   SW   R0, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  cl_a
        LI   R2, IO
        LW   R1, HASFB(R4)
        TST  R1
        BEQ  cl_nb
        SW   R0, 0x15(R2)         ; image 4 bits : FB_SHOW = 0 (on dessine sur place, comme pour 1 bit par pixel)
        LI   R2, BANKR
        LI   R1, FBBANK
        SW   R1, 0(R2)            ; BANK0 = 504 ; BANK1 = 505 : l'image est linéaire de IMG à IMG + 9 215
        ADDI R1, R1, 1
        SW   R1, 1(R2)
        CALL clpg                 ; la SDRAM contient n'importe quoi à la mise sous tension : on efface les 9 216 mots
        LW   R1, HASDB(R4)
        TST  R1
        BEQ  cl_n2
        LI   R2, BANKR            ; double tampon : la 2e image (banques 506-507) aussi ; la 1re image sera dessinée dans elle
        LI   R1, FBBANK+2
        SW   R1, 0(R2)
        ADDI R1, R1, 1
        SW   R1, 1(R2)
        CALL clpg
        ADDI R1, R0, 1
        SW   R1, DBH(R4)          ; image cachée = 1 (on voit l'image 0, vide)
cl_n2:  LI   R2, IO
cl_nb:  LW   R1, 10(R3)           ; couleurs de l'en-tête (avec la couleur par case ou 4 bits : seulement la bordure)
        SW   R1, 0x13(R2)
        LW   R1, HASPAL(R4)
        TST  R1
        BEQ  cl_np
        SW   R0, 0x16(R2)         ; PAL_ADDR = 0 : les 16 mots 16 à 31 de l'en-tête vont dans la palette (PAL_ADDR avance tout seul)
        LI   R3, HDR+16
        LLI  R7, 16
cl_pp:  LW   R1, 0(R3)
        SW   R1, 0x17(R2)
        ADDI R3, R3, 1
        ADDI R7, R7, -1
        BNE  cl_pp
cl_np:  LW   R1, HASATT(R4)
        LW   R7, HASFB(R4)
        OR   R1, R1, R7
        LW   R7, HASPAL(R4)
        OR   R1, R1, R7
        ADDI R1, R1, 1
        SW   R1, 0x12(R2)         ; VID_MODE = graphique (+ 2 : couleur par case, + 4 : 4 bits par pixel, + 8 : palette programmable)
        LW   R1, 1(R2)            ; vide ce qui attend au clavier (la fin de « run … »)
        LI   R2, UART_ST
        LW   R1, 1(R2)
        LI   R2, IO
        LW   R1, HASDB(R4)
        TST  R1
        BEQ  cl_nd
        LW   R1, 0x14(R2)         ; double tampon : on laisse passer 2 balayages, le temps que le matériel affiche
        ADDI R3, R1, 2            ; vraiment l'image 0 (FB_SHOW = 0 est pris en compte au début d'un balayage)
cl_dw:  LW   R1, 0x14(R2)
        SUB  R1, R1, R3
        BLT  cl_dw
cl_nd:  LW   R1, 0x14(R2)
        ADDI R1, R1, 1
        SW   R1, TGT(R4)          ; 1re image : au prochain blanking
        ADDI R1, R0, 1
        SW   R1, FIRST(R4)

; ============================================================ une image
frame:  CALL getw                 ; n = mots de son
        LI   R2, 0xC000
        CMP  R1, R2
        BEQ  done                 ; fin du fichier (ou erreur de lecture)
        TST  R1
        BEQ  fr_dd                ; pas de son dans cet enregistrement
        PUSH R1
fr_a:   CALL getw
        LI   R2, AUD
        SW   R1, 1(R2)            ; AUD_DATA : 2 échantillons
        LW   R1, 0(R6)
        ADDI R1, R1, -1
        SW   R1, 0(R6)
        BNE  fr_a
        ADDI R6, R6, 1
fr_dd:  LW   R1, HASDB(R4)
        TST  R1
        BEQ  fr_w
        CALL dbdraw               ; double tampon : on dessine D'ABORD (dans l'image cachée), le balayage n'est plus un souci
        TST  R1
        BNE  done
        ; ---- attendre le balayage prévu pour cette image ----
fr_w:   LI   R2, IO
        LW   R3, TGT(R4)
        LW   R1, 0x14(R2)
        SUB  R1, R1, R3
        BLT  fr_wl
        BEQ  fr_go
        LW   R1, LATE(R4)         ; le moment est déjà passé : image en retard
        ADDI R1, R1, 1
        SW   R1, LATE(R4)
        J    fr_go
fr_wl:  LW   R1, 0x14(R2)
        SUB  R1, R1, R3
        BLT  fr_wl
fr_go:  LI   R2, AUD
        LW   R1, FIRST(R4)
        TST  R1
        BEQ  fr_st
        SW   R0, FIRST(R4)        ; 1re image : le son démarre maintenant
        LW   R1, HASAUD(R4)
        TST  R1
        BEQ  fr_d
        LLI  R1, PVOL             ; PLAY + AMP + volume
        SW   R1, 0(R2)
        J    fr_d
fr_st:  LW   R1, 2(R2)            ; AUD_STAT : la FIFO s'est-elle vidée depuis la dernière image ?
        TST  R1
        BGE  fr_d
        LW   R1, UDF(R4)
        ADDI R1, R1, 1
        SW   R1, UDF(R4)
fr_d:   LW   R1, HASDB(R4)
        TST  R1
        BEQ  fr_d1
        J    fr_flip              ; double tampon : déjà dessinée, il ne reste qu'à la montrer
fr_d1:  LW   R1, HASATT(R4)
        TST  R1
        BEQ  fr_b
        CALL dvat                 ; couleurs par case d'abord : elles sont en place avant que le balayage n'arrive
        TST  R1
        BNE  done
fr_b:   CALL dvid                 ; dessine l'image (page 0 si 4 bits par pixel : les 3 072 premiers mots de l'image en SDRAM)
        TST  R1
        BNE  done
        LW   R1, HASFB(R4)
        TST  R1
        BEQ  fr_x
        CALL dvp1                 ; image 4 bits : pages 1 et 2 (mots 3 072 … 9 215 de l'image en SDRAM)
        TST  R1
        BNE  done
        CALL dvp2
        TST  R1
        BNE  done
fr_x:   LW   R1, SHOWN(R4)
        ADDI R1, R1, 1
        SW   R1, SHOWN(R4)
        LW   R1, NFR(R4)          ; images restantes (32 bits)
        LW   R2, NFR+1(R4)
        TST  R1
        BNE  fr_n
        ADDI R2, R2, -1
fr_n:   ADDI R1, R1, -1
        SW   R1, NFR(R4)
        SW   R2, NFR+1(R4)
        OR   R1, R1, R2
        BEQ  done
        ; ---- image suivante : TGT += 60 / fps ----
        LW   R1, ACC(R4)
        LLI  R2, 60
        ADD  R1, R1, R2
        LW   R2, FPS(R4)
        LW   R3, TGT(R4)
fr_ac:  CMP  R1, R2
        BLTU fr_ad
        SUB  R1, R1, R2
        ADDI R3, R3, 1
        J    fr_ac
fr_ad:  SW   R1, ACC(R4)
        SW   R3, TGT(R4)
        ; ---- une touche = arrêt ----
        LI   R2, IO
        LW   R1, 0(R2)
        LI   R2, UART_ST
        LW   R2, 0(R2)
        OR   R1, R1, R2
        LLI  R2, 1
        AND  R1, R1, R2
        BEQ  frame
        SW   R1, STOPK(R4)
        LI   R2, IO
        LW   R1, 1(R2)            ; la touche est consommée
        LI   R2, UART_ST
        LW   R1, 1(R2)

        J    done                 ; (la touche d'arrêt tombait dans « fin » : il faut la sauter)
; ---- double tampon : montrer l'image qu'on vient de dessiner (FB_SHOW), attendre que le matériel ait basculé ----
fr_flip: LI  R2, IO
        LW   R1, DBH(R4)
        SW   R1, 0x15(R2)         ; FB_SHOW = l'image dessinée : visible dès le début du balayage suivant
        ADD  R3, R1, R1
        ADD  R3, R3, R1           ; 3 × DBH : « demandée » (bit 0) ET « affichée » (bit 1) quand l'image est 1 ; 0 quand c'est l'image 0
fr_fw:  LW   R1, 0x15(R2)
        CMP  R1, R3
        BNE  fr_fw
        ; ---- carte graphique (rapport 16 §5.4) : son balayage n'est pas calé sur le nôtre : on attend AUSSI qu'elle montre l'image demandée ----
        LI   R3, LINKST           ; (LINK_STAT est local : cette lecture n'attend jamais)
        LW   R1, 0(R3)
        LLI  R3, 4
        AND  R1, R1, R3           ; bit 2 : carte graphique présente ?
        BEQ  fr_fe                ; non : rien de plus qu'avant
        LW   R1, 0x14(R2)         ; oui : GFX_STAT[7] = 1, mais au plus 3 balayages (si la carte meurt, on continue)
        ADDI R3, R1, 3
fr_gw:  LI   R2, GFXST
        LW   R1, 0(R2)
        LLI  R2, 0x80
        AND  R1, R1, R2
        BNE  fr_fe
        LI   R2, IO
        LW   R1, 0x14(R2)
        SUB  R1, R1, R3
        BLT  fr_gw
fr_fe:  LW   R1, DBH(R4)
        LLI  R2, 1
        XOR  R1, R1, R2
        SW   R1, DBH(R4)          ; l'autre image devient la cachée
        J    fr_x

; dbdraw : double tampon, dessine l'image suivante dans l'image cachée (fenêtres SDRAM sur elle) → R1 = 0 ou 1 (fin)
dbdraw: PUSH R7
        LI   R2, BANKR
        LW   R1, DBH(R4)
        ADD  R1, R1, R1           ; 2 × DBH
        LI   R3, FBBANK
        ADD  R1, R1, R3
        SW   R1, 0(R2)            ; BANK0 = 504 + 2 DBH ; BANK1 = BANK0 + 1 : l'image est linéaire de IMG à IMG + 9 215
        ADDI R1, R1, 1
        SW   R1, 1(R2)
        CALL dvid
        TST  R1
        BNE  db_x
        CALL dvp1
        TST  R1
        BNE  db_x
        CALL dvp2
db_x:   POP  R7
        RET

; ============================================================ fin
done:   LW   R1, STOPK(R4)
        TST  R1
        BNE  dn_s
        LW   R1, ERR(R4)
        TST  R1
        BNE  dn_s
        LI   R2, SS_TMS           ; fin normale : on laisse finir le son, tant que la FIFO n'est pas vide
        LW   R3, 0(R2)            ; R3 = heure du début ; garde-fou 300 ms (TIMER_MS) : une FIFO pleine (2 048 mots) dure 260 ms
dn_w:   LI   R2, AUD
        LW   R1, 2(R2)
        LI   R2, 0x07FF
        AND  R1, R1, R2
        BEQ  dn_last
        LI   R2, SS_TMS
        LW   R2, 0(R2)
        SUB  R2, R2, R3
        LI   R1, 300
        CMP  R2, R1
        BLTU dn_w
dn_last:
        LI   R3, 180              ; le dernier mot sorti de la FIFO a encore 2 échantillons à jouer (3 200 cycles) : on attend
dn_l2:  DIVU R2, R3, R3           ; 180 tours de 26 cycles (ancien cœur : 4 680) ou de 20 (nouveau : 3 600) ; la division
        ADDI R3, R3, -1           ; (16 étapes) dure presque autant sur les deux cœurs, la boucle aussi ; elle ne touche
        BNE  dn_l2                ; pas aux drapeaux
dn_s:   LW   R1, ACTIVE(R4)
        TST  R1
        BEQ  dn_c
        CALL stop12
dn_c:   ADDI R1, R0, 2            ; CS relâché, vitesse rapide, 8 coups d'horloge
        SW   R1, 0(R5)
        CALL rdb
        LI   R2, AUD
        LLI  R1, 0x80             ; son arrêté, FIFO vidée, ampli éteint
        SW   R1, 0(R2)
        LI   R2, BANKR            ; fenêtres SDRAM remises comme au reset : BANK0 = 0, BANK1 = 1
        SW   R0, 0(R2)
        ADDI R1, R0, 1
        SW   R1, 1(R2)
        CALL textscr
        LI   R1, NAME             ; bilan : « NOM : n images, r en retard, c coupures du son »
        CALL puts
        LI   R1, m_res1
        CALL puts
        LW   R1, SHOWN(R4)
        CALL pdec
        LI   R1, m_res2
        CALL puts
        LW   R1, LATE(R4)
        CALL pdec
        LI   R1, m_res3
        CALL puts
        LW   R1, UDF(R4)
        CALL pdec
        LI   R1, m_res4
        CALL puts
        LW   R1, STOPK(R4)
        TST  R1
        BEQ  dn_e
        LI   R1, m_stop
        CALL puts
dn_e:   LW   R1, ERR(R4)
        TST  R1
        BEQ  dn_nl
        LI   R1, m_err
        CALL puts
        LW   R1, ERR(R4)
        CALL phex
dn_nl:  LLI  R1, 13
        CALL putc
        POP  R7
        RET

; ---- sorties d'erreur avant la lecture ----
usage:  LI   R1, m_use
        CALL puts
        POP  R7
        RET
e_api:  PUSH R1                   ; erreur du système de fichiers (le moniteur affiche 1002 = introuvable…)
        LI   R1, m_fs
        CALL puts
        POP  R1
        CALL phex
        LLI  R1, 13
        CALL putc
        POP  R7
        RET
e_hdr:  LI   R1, E_HDR
        SW   R1, ERR(R4)
e_hex:  J    dn_s

; ============================================================ dessin d'une image
; dvid : lit les jetons et écrit la VRAM → R1 = 0 (fin d'image), 1 (fin de fichier / erreur).
; R3 = adresse dans la VRAM ; R7 sert de registre de travail (il est sauvé à l'entrée).
dvid:   PUSH R7
        LI   R3, VRAM
        LI   R7, VRAM+3073        ; un jeton ne peut pas viser plus loin que le dernier mot (3 072)
        LW   R1, HASFB(R4)
        TST  R1
        BEQ  dv_v
        LI   R3, IMG              ; 4 bits par pixel : la page 0 est le début de l'image en SDRAM
        LI   R7, IMG+3073
dv_v:   SW   R7, LIM(R4)
        J    dv_tok
; dvp1 / dvp2 : pages 1 et 2 de l'image 4 bits (mots 3 072 et 6 144 de l'image en SDRAM), mêmes jetons
dvp1:   PUSH R7
        LI   R3, IMG+3072
        LI   R7, IMG+6145
        J    dp_go
dvp2:   PUSH R7
        LI   R3, IMG+6144
        LI   R7, IMG+9217
dp_go:  SW   R7, LIM(R4)
        J    dv_tok
; clpg : efface l'image 4 bits en SDRAM (9 216 mots) ; détruit R1, R2
clpg:   LI   R1, IMG
        LI   R2, IMG+9216
cp_lp:  SW   R0, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  cp_lp
        RET
; dvat : idem pour les attributs de couleur (384 mots à partir de ATTR), même jetons
dvat:   PUSH R7
        LI   R3, ATTR
        LI   R7, ATTR+385
        SW   R7, LIM(R4)
dv_tok: CALL getw
        TST  R1
        BEQ  dv_end               ; 0x0000 : fin de l'image
        BLT  dv_hi                ; bit 15 = 1 : REMPLIT (10) ou fin du fichier (11)
        LI   R2, 0x4000
        AND  R2, R1, R2
        BNE  dv_cp
        ADD  R3, R3, R1           ; 00 : SAUTE n mots
        LW   R7, LIM(R4)
        CMP  R3, R7
        BGEU dv_bad
        J    dv_tok
dv_cp:  XOR  R1, R1, R2           ; 01 : COPIE n mots
        ADD  R2, R3, R1
        LW   R7, LIM(R4)
        CMP  R2, R7
        BGEU dv_bad
        ; R1 = n mots à copier. Par paquets de m = min(n, mots restant dans le secteur) : boucle rapide
        ; qui lit SD_WORD directement (≈ 70 cycles par mot, limitée par le SPI) ; au bord d'un secteur,
        ; un seul mot passe par getw (qui change de secteur).
dv_ch:  LW   R2, WLEFT(R4)
        TST  R2
        BEQ  dv_one
        CMP  R1, R2
        BGEU dv_m                 ; n >= restant : m = restant
        MOV  R2, R1               ; sinon m = n
dv_m:   SUB  R1, R1, R2           ; n -= m
        LW   R7, WLEFT(R4)
        SUB  R7, R7, R2
        SW   R7, WLEFT(R4)        ; restant -= m
        MOV  R7, R2               ; R7 = m (≥ 1)
        PUSH R1
dv_cl:  LW   R2, 2(R5)            ; attend le mot
        TST  R2
        BNE  dv_cl
        LW   R1, 3(R5)            ; SD_WORD (le suivant part)
        SW   R1, 0(R3)
        ADDI R3, R3, 1
        ADDI R7, R7, -1
        BNE  dv_cl
        POP  R1
        TST  R1
        BNE  dv_ch
        J    dv_tok
dv_one: PUSH R1
        CALL getw                 ; change de secteur (R3 préservé)
        SW   R1, 0(R3)
        ADDI R3, R3, 1
        POP  R1
        ADDI R1, R1, -1
        BNE  dv_ch
        J    dv_tok
dv_hi:  LI   R2, 0x4000
        AND  R2, R1, R2
        BNE  dv_eof
        LI   R2, 0x8000           ; 10 : REMPLIT n mots avec le mot suivant
        XOR  R1, R1, R2
        ADD  R2, R3, R1
        LW   R7, LIM(R4)
        CMP  R2, R7
        BGEU dv_bad
        PUSH R1
        CALL getw
        POP  R2
dv_fl:  SW   R1, 0(R3)
        ADDI R3, R3, 1
        ADDI R2, R2, -1
        BNE  dv_fl
        J    dv_tok
dv_bad: LI   R1, E_DATA
        SW   R1, ERR(R4)
dv_eof: ADDI R1, R0, 1
        POP  R7
        RET
dv_end: POP  R7
        RET                       ; R1 = 0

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

; ---- messages (ASCII : ils passent aussi par le terminal série) ----
m_use:  .string "usage : run play.imx fichier.imv\r"
m_fs:   .string "fichier : erreur "
m_res1: .string " : "
m_res2: .string " images, "
m_res3: .string " en retard, "
m_res4: .string " coupure(s) du son"
m_stop: .string " (arrete)"
m_err:  .string " - erreur "

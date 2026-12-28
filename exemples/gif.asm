; =============================================================================
;  gif.asm — lecteur de GIF animé de l'IM-1 (rapport 14)
;
;  Lit un fichier .IMA (fabriqué sur le Mac par outils/mkgif.py à partir d'un .gif) sur la carte microSD FAT32 :
;  les N images (256 × 144, 16 couleurs par pixel, palette programmable) sont d'abord chargées UNE FOIS dans la SDRAM,
;  puis jouées EN BOUCLE sans plus toucher à la carte, jusqu'à une touche.
;
;  Deux sortes de .IMA : 16 couleurs (décrit ici, sans carte graphique) et 65 536 couleurs jusqu'à 1280 × 720 pour la carte graphique
;  (« IMA2 » : outils/anim.asm, inclus à la fin ; la suite de cet en-tête ne parle que des 16 couleurs).
;
;  Lancement :  gif femme.ima   ou   run gif.imx femme.ima        (une touche = arrêt ; à la fin, un bilan s'affiche)
;  Un nombre après le nom (« gif femme.ima 128 ») : la 1re banque de SDRAM des images, si elle est plus grande que celle de irch_b
;  (32 avec le moniteur). Trop d'images pour les banques jusqu'à 503 : refusé, erreur 200A.
;  Sous Irchystem (son rapport 09 §10), le noyau reconnaît ce programme à irch_m, et écrit dans irch_b et irch_p, avant de le lancer,
;  ce qu'il ne faut pas écraser : ses banques, et ce que ses fenêtres occupent dans la mémoire de la carte graphique.
;  La commande « gif » du moniteur (extension 0x9000) lance simplement « run gif.imx » : GIF.IMX doit être sur la carte.
;  Fabriquer GIF.IMX :  python3 outils/mkimx.py exemples/gif.asm exemples/GIF.IMX
;
;  Comment ça marche :
;    1. Chargement : le fichier est lu en flux (CMD18, par mots avec SD_WORD) comme PLAY.IMX, ≈ 80 cycles par mot,
;       et rangé directement dans la SDRAM : l'image k occupe les banques GB + 2k (8 192 mots) et GB + 2k + 1 (1 024 mots),
;       vues par la fenêtre 0 (0xA000, registre BANK0). Pour 24 images : environ 0,7 s.
;    2. Affichage : le matériel montre l'une de 2 images en SDRAM (banques 504-505 ou 506-507, FB_SHOW). Pour passer à
;       l'image k, le programme la COPIE (SDRAM → SDRAM, fenêtres 0xA000 et 0xC000, ≈ 8 ms) dans l'image qu'on ne voit
;       pas, attend le balayage prévu (VID_FRAME, 60 par seconde), écrit FB_SHOW, et attend que le matériel ait basculé.
;       Aucune déchirure possible : on n'écrit jamais dans l'image affichée.
;    3. Durées : chaque image a sa durée en balayages (2 ou 3 pour un GIF à 24 images/s), lue dans l'en-tête du fichier.
;       Le moment de chaque image est calculé par rapport au début (TGT += durée), pas depuis le dernier affichage : pas de dérive.
;
;  Registres : R4 = VB (variables, jamais modifié), R5 = 0xF050 (carte SD, jamais modifié), R6 = pile.
;  Après un appel au moniteur (api, putc, puts, phex), R4 et R5 sont rechargés par ces routines.
;
;  Mémoire :  0x1000-…  ce programme        0x6000  variables (64 mots de 0x5FF0 à 0x602F, R4 = 0x6010)
;             0x6100    tampon d'un secteur de FAT     0x6200  en-tête du .IMA (256 mots)
;             0x6300    table des morceaux (4 mots chacun)      0x6400  nom du fichier (1 caractère par mot)
;  SDRAM : banques GB à GB + 2N - 1 (images du GIF), 504 à 507 (les 2 images affichables) ; BANK0 / BANK1 remises à 0 / 1 à la fin.
; =============================================================================
.org 0x1000

.equ VB,      0x6010          ; R4
.equ FATBUF,  0x6100
.equ HDR,     0x6200
.equ EXT,     0x6300
.equ EXTEND,  0x63F8
.equ NAME,    0x6400
.equ BUF,     0x0F10          ; ligne tapée au moniteur : « run gif.imx nom »
; mots de la ligne avant le nom du fichier : 1 pour « gif nom », 2 pour « run gif.imx nom » (voir start)
.equ VARS,    0x0F00          ; curseur d'écran du moniteur
.equ VRAM,    0x8000
.equ WIN0,    0xA000          ; fenêtre SDRAM 0 (BANK0)
.equ WIN1,    0xC000          ; fenêtre SDRAM 1 (BANK1)
.equ BANKR,   0xF060          ; +0 BANK0, +1 BANK1
.equ FBBANK,  504             ; 1re banque de l'image affichable 0 (FB_BANK0 du cœur) ; l'image 1 est en 506
.equ GB,      32              ; 1re banque des images du GIF (sauf si la ligne en donne une autre : GBV)
.equ IO,      0xF000          ; +0x00 KBD_STATUS, +0x01 KBD_DATA, +0x12 VID_MODE, +0x13 VID_COLORS, +0x14 VID_FRAME, +0x15 FB_SHOW, +0x16/0x17 palette
.equ UART_ST, 0xF040
.equ LINKST,  0xF0F0          ; LINK_STAT (local) : [2] = carte graphique présente (rapport 16 §5.5)
.equ GFXST,   0xF0A1          ; GFX_STAT de la carte graphique : [7] = image 4 bits affichée par ELLE = image demandée (rapport 16 §6.2)
.equ SDB,     0xF050
.equ CURPOS,  0xF010
.equ FS_SH,   0x7EA1          ; variables du système de fichiers du moniteur, valables après l'appel « taille »
.equ FS_FAT,  0x7EA3
.equ FS_DAT,  0x7EA7
.equ FS_CL,   0x7EC8
.equ MAXN,    224

; ---- variables : décalages par rapport à R4 (de -32 à 31 ; les négatifs sont à anim.asm) ----
.equ WLEFT,  0                ; (flux) mots restant à lire dans le secteur en cours
.equ ACTIVE, 1                ; (flux) 1 = une lecture CMD18 est en cours
.equ EN,     2                ; (flux) (2) secteurs du morceau en cours pas encore commencés
.equ EXTP,   4                ; (flux) adresse du prochain morceau dans la table
.equ ERR,    5                ; code d'erreur (0 = aucune)
.equ NF,     6                ; nombre d'images du GIF
.equ TGT,    7                ; valeur de VID_FRAME à laquelle l'image suivante doit paraître
.equ CURF,   8                ; numéro de la prochaine image à montrer
.equ DBH,    9                ; image cachée (0 ou 1) : celle où l'image suivante est copiée
.equ SHOWN,  10               ; images montrées
.equ LATE,   11               ; images montrées en retard
.equ LOOPS,  12               ; tours de boucle complets
.equ STOPK,  13               ; 1 = arrêté par une touche
.equ CSRC,   14               ; copie : banque source
.equ FC,     15               ; (flux) (2) secteur de FAT présent dans FATBUF
.equ CL,     17               ; (flux) (2) cluster courant
.equ SC,     19               ; (flux) (2) 1er cluster du morceau en cours de construction
.equ NCL,    21               ; (flux) clusters du morceau en cours de construction
.equ T0,     22               ; (flux) (2) temporaires
.equ CDST,   24               ; copie : banque destination
.equ CPH,    25               ; copie : 0 = les 8 192 premiers mots, 1 = les 1 024 derniers
.equ SEGE,   26               ; chargement : adresse de fin du segment
.equ GUARD,  27               ; (flux) garde-fou du parcours de la FAT
.equ LDF,    28               ; chargement : numéro de l'image en cours
.equ SZL,    29               ; taille du fichier en octets, poids faible
.equ SZH,    30               ; taille du fichier en octets, poids fort
.equ GBV,    31               ; 1re banque des images (ou des listes) : irch_b, ou le nombre donné après le nom s'il est plus grand

; ---- codes d'erreur (affichés en hexadécimal) ----
.equ E_C17,  0x2001           ; CMD17 refusée (lecture de la FAT)
.equ E_TOK,  0x2002           ; jeton de données absent
.equ E_C18,  0x2003           ; CMD18 refusée
.equ E_FRAG, 0x2004           ; fichier en plus de 62 morceaux
.equ E_FAT,  0x2005           ; chaîne de clusters incohérente
.equ E_HDR,  0x2006           ; ce n'est pas un .IMA 256 × 144
.equ E_BIG,  0x200A           ; plus d'images que de banques libres (65 536 couleurs : listes et mémoire à garder)
.equ E_SIZE, 0x2008           ; fichier plus court que ce que dit l'en-tête

; ---- l'accord avec Irchystem (son rapport 09 §10.1) : ces 5 mots restent à ces adresses ----
        J    start                ; 0x1000
irch_m: .word 0x4952, 1           ; 0x1001 : « IR », ce programme sait respecter Irchystem ; version de l'accord
irch_b: .word GB                  ; 0x1003 : 1re banque de SDRAM du CPU permise
irch_p: .word 0                   ; 0x1004 : 1re page de la carte graphique au-dessus de laquelle rien n'est à garder ; 0 : rien à garder du tout

start:  PUSH R7
        LI   R4, VB
        LI   R5, SDB
        ADDI R1, R4, -32          ; variables à 0 : de VB-32 à VB+31
        LLI  R2, 63               ; 64 variables
st_z:   SW   R0, 0(R1)
        ADDI R1, R1, 1
        ADDI R2, R2, -1
        BGE  st_z
        ; ---- nom du fichier : le mot n° SKIP de la ligne « run gif.imx nom » ----
        LI   R3, BUF
        ADDI R2, R0, 1            ; « gif nom » : 1 mot avant le nom
        LW   R1, 0(R3)
        BEQI R1, 0x72, R7, nm_run ; « run gif.imx nom » (r ou R) : 2 mots avant le nom
        BNEI R1, 0x52, R7, nm_sk
nm_run: ADDI R2, R0, 2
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
        ; ---- 1re banque : la plus grande de irch_b et du nombre écrit après le nom ----
nb_sp:  LW   R1, 0(R3)
        BNEI R1, 32, R7, nb_c
        ADDI R3, R3, 1
        J    nb_sp
nb_c:   MOV  R2, R0
nb_lp:  LW   R1, 0(R3)
        LLI  R7, 48
        SUB  R1, R1, R7
        LLI  R7, 10
        CMP  R1, R7
        BGEU nb_f
        MUL  R2, R2, R7
        ADD  R2, R2, R1
        LI   R1, FBBANK           ; au-delà de 503, tout nombre est aussi mauvais (et le calcul ne déborde pas)
        CMP  R2, R1
        BLTU nb_n
        MOV  R2, R1
nb_n:   ADDI R3, R3, 1
        J    nb_lp
nb_f:   LI   R1, irch_b
        LW   R1, 0(R1)
        CMP  R2, R1
        BGEU nb_ok
        MOV  R2, R1
nb_ok:  SW   R2, GBV(R4)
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
        CALL api                  ; R2 = taille (bas), R3 = taille (haut)
        TST  R1
        BNE  go_api
        SW   R2, SZL(R4)
        SW   R3, SZH(R4)
        LI   R1, NAME             ; « NOM : chargement »
        CALL puts
        LI   R1, m_load
        CALL puts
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
        BEQI R1, 0x4132, R2, hd_n ; 'A2' : 65 536 couleurs
        LI   R2, 0x4131           ; 'A1'
        CMP  R1, R2
        BNE  go_hdr2
        LW   R1, 3(R3)
        LI   R2, 256
        CMP  R1, R2
        BNE  go_hdr2
        LW   R1, 4(R3)
        LLI  R2, 144
        CMP  R1, R2
        BNE  go_hdr2
hd_n:   LW   R1, 5(R3)            ; nombre d'images : 1 à MAXN
        TST  R1
        BEQ  go_hdr2
        LI   R2, MAXN+1
        CMP  R1, R2
        BGEU go_hdr
        SW   R1, NF(R4)
        LW   R2, 1(R3)
        BEQI R2, 0x4132, R7, big_ok   ; 'A2' : anim.asm fera ce compte
        ADD  R2, R1, R1           ; les 2 N banques doivent finir avant l'image affichable (FBBANK)
        LW   R3, GBV(R4)
        ADD  R2, R2, R3
        LI   R3, FBBANK+1
        CMP  R2, R3
        BLTU big_ok
        LI   R1, E_BIG
        SW   R1, ERR(R4)
        J    done
big_ok:
        ; ---- chaque durée : 1 à 255 balayages ----
        LI   R2, HDR+32
        ADD  R7, R2, R1           ; fin = HDR + 32 + N (R1 = N)
du_lp:  LW   R1, 0(R2)
        TST  R1
        BEQ  go_hdr2
        LI   R3, 256
        CMP  R1, R3
        BGEU go_hdr
        ADDI R2, R2, 1
        CMP  R2, R7
        BNE  du_lp
        LI   R3, HDR
        LW   R1, 1(R3)
        BNEI R1, 0x4132, R2, sz_1
        JAL  a2                   ; 65 536 couleurs : la suite est dans anim.asm
go_hdr2: JAL e_hdr
        ; ---- le fichier est-il assez long ? taille ≥ 512 + N × 18 432 octets ----
sz_1:   LW   R1, NF(R4)
        LI   R2, 18432
        MUL  R3, R1, R2           ; produit, mot bas
        MULHU R1, R1, R2          ; produit, mot haut
        LI   R2, 512
        ADD  R3, R3, R2
        CMP  R3, R2
        BGEU sz_nc
        ADDI R1, R1, 1            ; retenue
sz_nc:  LW   R2, SZH(R4)          ; attendu = R1:R3 ; fichier = R2:SZL
        CMP  R2, R1
        BLTU go_sz
        BNE  sz_ok
        LW   R2, SZL(R4)
        CMP  R2, R3
        BGEU sz_ok
go_sz:  LI   R1, E_SIZE
        SW   R1, ERR(R4)
        J    go_hex
sz_ok:

; ============================================================ 1. chargement : tout le fichier dans la SDRAM
        SW   R0, LDF(R4)          ; image n° 0
ld_f:   LW   R1, LDF(R4)
        ADD  R1, R1, R1
        LW   R2, GBV(R4)
        ADD  R1, R1, R2           ; banque = GB + 2 × image
        PUSH R1
        LI   R2, 8192
        CALL ldseg                ; les 8 192 premiers mots de l'image (9 216 en tout)
        POP  R1
        ADDI R1, R1, 1
        LI   R2, 1024
        CALL ldseg                ; les 1 024 derniers
        LW   R1, LDF(R4)
        ADDI R1, R1, 1
        SW   R1, LDF(R4)
        LW   R2, NF(R4)
        CMP  R1, R2
        BNE  ld_f
        LW   R1, ERR(R4)
        TST  R1
        BNE  go_hex3
        CALL sdoff                ; plus besoin de la carte : CMD12, CS relâché
        J    show
go_hex3: JAL go_hex

; ============================================================ 2. affichage en boucle
show:   LI   R2, IO
        SW   R0, 0x15(R2)         ; FB_SHOW = 0 : l'image 0 sera la première affichée
        MOV  R1, R0
        MOV  R2, R0
        CALL cpf                  ; image 0 ← image n° 0 du GIF (avant d'allumer l'écran graphique : rien de périmé à l'écran)
        LI   R2, IO
        LI   R3, HDR
        LW   R1, 7(R3)            ; bordure de l'écran = la couleur de fond du GIF
        SW   R1, 0x13(R2)
        SW   R0, 0x16(R2)         ; PAL_ADDR = 0 : les 16 mots 16 à 31 de l'en-tête vont dans la palette (PAL_ADDR avance tout seul)
        ADDI R3, R3, 16
        LLI  R7, 16
pl_lp:  LW   R1, 0(R3)
        SW   R1, 0x17(R2)
        ADDI R3, R3, 1
        ADDI R7, R7, -1
        BNE  pl_lp
        LLI  R1, 13               ; 1 + 4 + 8 : graphique + 4 bits par pixel + palette programmable
        SW   R1, 0x12(R2)         ; VID_MODE
        LW   R1, 1(R2)            ; vide ce qui attend au clavier (la fin de « run … »)
        LI   R3, UART_ST
        LW   R1, 1(R3)
        LW   R1, 0x14(R2)         ; on laisse passer 2 balayages, le temps que le matériel affiche vraiment l'image 0
        ADDI R3, R1, 2
pl_w:   LW   R1, 0x14(R2)
        SUB  R1, R1, R3
        BLT  pl_w
        LW   R1, 0x14(R2)         ; l'image 0 est visible : début de la boucle
        LI   R3, HDR+32
        LW   R3, 0(R3)            ; durée de l'image 0
        ADD  R1, R1, R3
        SW   R1, TGT(R4)          ; l'image 1 doit paraître à ce balayage
        ADDI R1, R0, 1
        SW   R1, DBH(R4)          ; image cachée = 1
        LW   R2, NF(R4)
        CMP  R1, R2
        BNE  sh_c
        MOV  R1, R0               ; une seule image : on recopie toujours la n° 0
sh_c:   SW   R1, CURF(R4)

loop:   LW   R1, CURF(R4)         ; ---- copie de l'image CURF dans l'image cachée ----
        LW   R2, DBH(R4)
        CALL cpf
        ; ---- attendre le balayage prévu ----
lp_w:   LI   R2, IO
        LW   R3, TGT(R4)
        LW   R1, 0x14(R2)
        SUB  R1, R1, R3
        BLT  lp_wl
        BEQ  lp_go
        LW   R1, LATE(R4)         ; le moment est déjà passé : image en retard
        ADDI R1, R1, 1
        SW   R1, LATE(R4)
        J    lp_go
lp_wl:  LW   R1, 0x14(R2)
        SUB  R1, R1, R3
        BLT  lp_wl
lp_go:  LW   R1, DBH(R4)          ; ---- montrer l'image : FB_SHOW, puis attendre que le matériel ait basculé ----
        SW   R1, 0x15(R2)
        ADD  R3, R1, R1
        ADD  R3, R3, R1           ; 3 × DBH : « demandée » (bit 0) ET « affichée » (bit 1) quand c'est l'image 1 ; 0 pour l'image 0
lp_fw:  LW   R1, 0x15(R2)
        CMP  R1, R3
        BNE  lp_fw
        ; ---- carte graphique (rapport 16 §5.4) : son balayage n'est pas calé sur le nôtre : on attend AUSSI qu'elle montre l'image demandée ----
        LI   R3, LINKST           ; (LINK_STAT est local : cette lecture n'attend jamais)
        LW   R1, 0(R3)
        LLI  R3, 4
        AND  R1, R1, R3           ; bit 2 : carte graphique présente ?
        BEQ  lp_sh                ; non : rien de plus qu'avant
        LW   R1, 0x14(R2)         ; oui : GFX_STAT[7] = 1, mais au plus 3 balayages (si la carte meurt, on continue)
        ADDI R3, R1, 3
lp_gw:  LI   R2, GFXST
        LW   R1, 0(R2)
        LLI  R2, 0x80
        AND  R1, R1, R2
        BNE  lp_sh
        LI   R2, IO
        LW   R1, 0x14(R2)
        SUB  R1, R1, R3
        BLT  lp_gw
lp_sh:  LW   R1, DBH(R4)          ; (l'image est affichée : repère pour les tests)
        LLI  R2, 1
        XOR  R1, R1, R2
        SW   R1, DBH(R4)          ; l'autre image devient la cachée
        ; ---- TGT += durée de l'image qu'on vient de montrer ----
        LW   R1, CURF(R4)
        LI   R2, HDR+32
        ADD  R2, R2, R1
        LW   R2, 0(R2)
        LW   R3, TGT(R4)
        ADD  R3, R3, R2
        SW   R3, TGT(R4)
        ; ---- image suivante, tour de boucle ----
        LW   R2, SHOWN(R4)
        ADDI R2, R2, 1
        SW   R2, SHOWN(R4)
        ADDI R1, R1, 1
        LW   R2, NF(R4)
        CMP  R1, R2
        BNE  lp_nw
        MOV  R1, R0
        LW   R2, LOOPS(R4)
        ADDI R2, R2, 1
        SW   R2, LOOPS(R4)
lp_nw:  SW   R1, CURF(R4)
        ; ---- une touche = arrêt ----
        LI   R2, IO
        LW   R1, 0(R2)
        LI   R3, UART_ST
        LW   R3, 0(R3)
        OR   R1, R1, R3
        LLI  R3, 1
        AND  R1, R1, R3
        BEQ  loop
        SW   R1, STOPK(R4)
        LW   R1, 1(R2)            ; la touche est consommée
        LI   R2, UART_ST
        LW   R1, 1(R2)

; ============================================================ fin
done:   CALL sdoff                ; (au cas où : erreur pendant le chargement)
        CALL a_rend               ; ce que l'animation a recouvert dans la carte graphique (anim.asm)
        LI   R2, BANKR            ; fenêtres SDRAM remises comme au reset : BANK0 = 0, BANK1 = 1
        SW   R0, 0(R2)
        ADDI R1, R0, 1
        SW   R1, 1(R2)
        LI   R2, IO
        LLI  R1, 0x0F             ; bordure remise à la valeur du reset (blanc sur noir)
        SW   R1, 0x13(R2)
        CALL textscr
        LI   R1, NAME             ; bilan : « NOM : n images, t tour(s), r en retard »
        CALL puts
        LI   R1, m_res1
        CALL puts
        LW   R1, SHOWN(R4)
        CALL pdec
        LI   R1, m_res2
        CALL puts
        LW   R1, LOOPS(R4)
        CALL pdec
        LI   R1, m_res3
        CALL puts
        LW   R1, LATE(R4)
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
        LW   R1, ERR(R4)
        LI   R2, E_BIG
        CMP  R1, R2
        BNE  dn_nl
        LI   R1, m_big
        CALL puts
dn_nl:  LLI  R1, 13
        CALL putc
        POP  R7
        RET

; ---- sorties d'erreur avant le chargement ----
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
e_hex:  J    done

; ============================================================ routines propres au GIF
; sdoff : arrête la lecture CMD18 si elle tourne, relâche la carte. Détruit R1-R3.
sdoff:  PUSH R7
        LW   R1, ACTIVE(R4)
        TST  R1
        BEQ  so_c
        CALL stop12
so_c:   ADDI R1, R0, 2            ; CS relâché, vitesse rapide, 8 coups d'horloge
        SW   R1, 0(R5)
        CALL rdb
        POP  R7
        RET

; ldseg : lit R2 mots du flux vers la SDRAM : BANK0 = R1, adresses WIN0 … WIN0 + R2 - 1. Détruit R1-R3.
ldseg:  PUSH R7
        LI   R3, BANKR
        SW   R1, 0(R3)            ; BANK0 = banque de destination
        LI   R3, WIN0
        ADD  R1, R3, R2
        SW   R1, SEGE(R4)         ; adresse de fin
ls_lp:  CALL getw                 ; R1 = mot (R2 détruit, R3 préservé)
        SW   R1, 0(R3)
        ADDI R3, R3, 1
        LW   R1, SEGE(R4)
        CMP  R3, R1
        BNE  ls_lp
        POP  R7
        RET

; cpf : copie l'image n° R1 du GIF (SDRAM, banques GB + 2 R1 et +1) dans l'image affichable n° R2 (banques FBBANK + 2 R2 et +1).
;   Les 9 216 mots se copient en 2 temps (8 192 puis 1 024), chacun avec BANK0 = destination (fenêtre 0xA000) et BANK1 = source (0xC000).
;   Boucle déroulée 16 fois : 16 LW + 16 SW ≈ 330 cycles pour 16 mots, soit ≈ 8 ms l'image. Détruit R1-R3 (R7 est sauvé).
cpf:    PUSH R7
        ADD  R1, R1, R1
        LW   R3, GBV(R4)
        ADD  R1, R1, R3
        SW   R1, CSRC(R4)         ; banque source
        ADD  R2, R2, R2
        LI   R3, FBBANK
        ADD  R2, R2, R3
        SW   R2, CDST(R4)         ; banque destination
        SW   R0, CPH(R4)
cp_ph:  LW   R1, CSRC(R4)
        LW   R2, CDST(R4)
        LI   R3, BANKR
        SW   R2, 0(R3)            ; BANK0 = destination
        SW   R1, 1(R3)            ; BANK1 = source
        LI   R2, WIN1
        LI   R3, WIN0
        LI   R7, WIN1+8192        ; fin de la source : 1er temps = 8 192 mots
        LW   R1, CPH(R4)
        TST  R1
        BEQ  cp_lp
        LI   R7, WIN1+1024        ; 2e temps : les 1 024 derniers mots
cp_lp:  LW   R1, 0(R2)
        SW   R1, 0(R3)
        LW   R1, 1(R2)
        SW   R1, 1(R3)
        LW   R1, 2(R2)
        SW   R1, 2(R3)
        LW   R1, 3(R2)
        SW   R1, 3(R3)
        LW   R1, 4(R2)
        SW   R1, 4(R3)
        LW   R1, 5(R2)
        SW   R1, 5(R3)
        LW   R1, 6(R2)
        SW   R1, 6(R3)
        LW   R1, 7(R2)
        SW   R1, 7(R3)
        LW   R1, 8(R2)
        SW   R1, 8(R3)
        LW   R1, 9(R2)
        SW   R1, 9(R3)
        LW   R1, 10(R2)
        SW   R1, 10(R3)
        LW   R1, 11(R2)
        SW   R1, 11(R3)
        LW   R1, 12(R2)
        SW   R1, 12(R3)
        LW   R1, 13(R2)
        SW   R1, 13(R3)
        LW   R1, 14(R2)
        SW   R1, 14(R3)
        LW   R1, 15(R2)
        SW   R1, 15(R3)
        ADDI R2, R2, 16
        ADDI R3, R3, 16
        CMP  R2, R7
        BNE  cp_lp
        LW   R1, CPH(R4)
        TST  R1
        BNE  cp_end
        ADDI R1, R0, 1
        SW   R1, CPH(R4)          ; 2e temps : banques voisines
        LW   R1, CSRC(R4)
        ADDI R1, R1, 1
        SW   R1, CSRC(R4)
        LW   R1, CDST(R4)
        ADDI R1, R1, 1
        SW   R1, CDST(R4)
        J    cp_ph
cp_end: POP  R7
        RET

; ============================================================ lecture du flux, appels au moniteur
.include "../outils/anim.asm"
.include "../outils/sdstream.asm"

; ---- messages (ASCII : ils passent aussi par le terminal série) ----
m_use:  .string "usage : gif fichier.ima\r"
m_fs:   .string "fichier : erreur "
m_load: .string " : chargement\r"
m_res1: .string " : "
m_res2: .string " images, "
m_res3: .string " tour(s), "
m_res4: .string " en retard"
m_stop: .string " (arrete)"
m_err:  .string " - erreur "
m_big:  .string " : trop d'images"

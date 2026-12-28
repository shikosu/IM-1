#!/usr/bin/env python3
"""gfx_card.py : la carte graphique d'IM-1 (3e Tang Nano 20K, rapport 16) telle que le CPU la voit, pour l'émulateur
(outils/im1emu.py). Ce n'est PAS la référence : le RTL de la carte et ses bancs restent juges.

Étape 1 (la liaison) : registres du §6.2, compteurs de la liaison, défauts injectables.
Étape 2 (la vidéo) : l'ÉCRAN de la carte (720p par défaut, 480p en option), rendu par outils/gfx_model.py à partir de la
VRAM miroir et des registres vidéo reçus par le miroir ; GFX_VFRAME et GFX_STAT[6] au rythme des trames de la carte.
Étape 3 (la SDRAM) : 4 M mots de 16 bits (adresses A16, §7.1), fenêtre 0xE000-0xEFFF (GWIN_BANK × 4 096 + A − 0xE000,
GFX_WIN = 1 par défaut), auto-test au reset LOCAL et par GFX_SDCAL[15] (GFX_STAT[4, 8, 9], LED 3), réglage de capture
GFX_SDCAL, défauts injectables (fil DQ collé, ligne d'adresse coupée = banques repliées, mauvais réglage de capture).
  Contenu de la SDRAM après un auto-test = le MOTIF de l'auto-test de gfx/sdram_gfx.v (im1gfx_sdtest) : mot de 32 bits
  a = A16 >> 1, motif(a) = {a[20:5] ^ 0x5A3C, a[15:0] ^ 0xC3A5}, inversé à chaque relance (pas au 1er auto-test après le
  reset local). Simplification : le contenu passe au motif dès la relance, une écriture du CPU pendant l'auto-test reste ;
  un programme attend GFX_STAT[8] avant de se servir de la fenêtre.
Étape 4 (images F16, §6.2, §7.2, §8.2, §8.4) : GFX_DISP, DISP_BASE_H/L, DISP_W, DISP_H ont leur effet ; la couche F16 lit la SDRAM
(sdram_read) et le modèle gfx_model.f16_layer la montre ×1 ou ×2, centrée, avec le texte par-dessus (GFX_DISP[3]). Les registres
d'AFFICHAGE (GFX_DISP, DISP_BASE, DISP_W, DISP_H, registres vidéo hérités, palette) sont recopiés au DÉBUT DU BLANKING VERTICAL
(§4.2, §8.4) : screen(t) montre l'état pris au dernier blanking ≤ t (double tampon : « DISP_BASE écrit » ne change l'image qu'à
l'image suivante). GFX_STAT[3] = 1 de l'écriture de DISP_BASE_H ou DISP_BASE_L jusqu'au blanking vertical suivant (échange en
attente) [À VÉRIFIER avec le RTL : le rapport ne dit pas si une écriture directe lève [3]]. Depuis l'étape 4 seulement : avant,
screen(t) lit les registres tels quels (comme avant).
Étape 5 (FIFO de commandes + moteur 2D, §10, étape par défaut) : les mots écrits dans GFX_CMD entrent dans une FIFO de 1 024 mots
(FIFO pleine : mot PERDU, GFX_LOST + 1, GFX_STAT[10]) ; le MOTEUR (outils/gfx_model.py, classe Moteur) exécute les commandes une à
une sur la SDRAM émulée, avec un TEMPS : une commande démarre quand tous ses mots sont arrivés ET que la précédente est finie, ses
mots quittent la FIFO à ce moment (GFX_FREE), son effet sur la SDRAM est appliqué au démarrage (un programme attend GFX_STAT[1] = 0
avant de relire, §10.1 ; on ne voit jamais une commande « à moitié faite »). GFX_STAT[1] (moteur occupé = commande en cours ou FIFO
non vide), [2] (FIFO vide), [3] (échange en attente), GFX_FREE, GFX_LOST, GFX_CERR, GFX_PIX (÷ 256, remis à 0 à la lecture) suivent
ce temps. SWAP p[0] = 1 et WAIT_VBL arrêtent le moteur jusqu'au PROCHAIN début de blanking vertical (strictement après le
décodage) ; SWAP change DISP_BASE_H/L (lus par le CPU) et la nouvelle base est prise au blanking (comme une écriture directe).
  Coût estimé d'une commande, en cycles de clk_core (74,25 MHz ; le CPU est à 25,2 MHz : 1 cycle de clk_core = 0,339 cycle CPU) :
    3 + 1 par mot de la commande (décodage), plus 8 par rafale de SDRAM (128 pixels au plus, sans sortir de sa page) et 0,5 par
    mot de pixel transféré en rafale (CLEAR, FILL_RECT : écriture ; BLIT : 1 lecture + 1 écriture) ; LINE : 4,39 par pas de
    Bresenham (tous les pas, même hors de la cible) + 1,68 par pixel écrit. Cela redonne les débits mesurés sur le RTL : CLEAR et
    FILL_RECT grands 0,54 cycle par pixel, FILL_RECT 8×8 1,5, BLIT 1,10, LINE 6,07 (4,39 hors cible). Seuls GFX_STAT[1], GFX_FREE
    et le moment des SWAP en dépendent.
  Reset du bus : FIFO vidée, moteur remis à l'état du §6.2, compteurs à 0 (la SDRAM reste). Option `moteur=False` : la FIFO se
  remplit sans que personne ne la vide (pour tester GFX_LOST).
Étape 6 (3D en coordonnées d'écran, GfxCard(etape=6)) : le moteur exécute aussi TRI_2D (0x10, 13 mots ; gfx_model.Moteur(tri_2d=True),
règles du §11 et R11-R20 de la docstring de Moteur) ; GFX_REJ (0xF0B0) compte les triangles rejetés (D = 0, face arrière : §11.2) et
est remis à 0 à la lecture ; GFX_PIX compte aussi les pixels des triangles (couleur + Z écrit). Les codes 0x11-0x14 (étape 7) restent sautés.
  Coût estimé d'un TRI_2D, en cycles de clk_core : 3 + 13 (décodage et lecture des mots, comme les autres commandes) ; triangle rejeté
    ou de boîte vide : + 8 (calcul de D et de la boîte) ; sinon + 40 de « setup » (D, 3 × (A, B), 4 divisions de gradients par un
    diviseur séquentiel ≈ 4 × 8 = 32 cycles + origines) puis 2,2 cycles par pixel TESTÉ de la boîte englobante découpée (chiffre du
    §7.3 : une travée de 30 pixels coûte 66 cycles, Z lu + Z écrit + couleur écrite + 3 mises en route de rafale). [À VÉRIFIER avec
    le RTL de l'étape 6 : ces deux chiffres (40 et 2,2) sont des estimations ; seuls GFX_STAT[1], GFX_FREE et le moment des SWAP en dépendent.]
Étape 7 (géométrie, GfxCard(etape=7)) : le moteur exécute aussi SET_MATRIX (0x11), SET_VIEW (0x12), VERTEX (0x13) et TRI (0x14) :
gfx_model.Moteur(geo=True), règles du §11.1-§11.2 et R21-R31 de la docstring de Moteur ; GFX_REJ compte aussi les TRI rejetés par le cache
(sommet derrière le plan proche, hors format S12.4, jamais envoyé). Avant l'étape 7 (etape < 7) ces 4 codes restent sautés avec leur longueur.
  Coût estimé, en cycles de clk_core (74,25 MHz ; chiffres du fichier outils/gfx_model.py, méthode de division : div_sequentielle) :
    L'interpréteur du moteur passe chaque mot d'une commande 0x11-0x14 à la géométrie en 3 cycles (au lieu de 1) : 3 + 3 par mot.
    SET_MATRIX : 3 + 13 × 3 = 42 (mesuré 41,5) ; SET_VIEW : 3 + 6 × 3 = 21 (mesuré 20).
    VERTEX projeté : 3 + 5 × 3 + 94 = 112 (mesuré 111) : 9 produits MULT18X18, 3 sommes sat16, test NEAR, xe·f et ye·f, TROIS divisions
      séquentielles à un bit de quotient par cycle sur un seul diviseur partagé (29 + 29 + 16 pas), test « hors format », écriture du cache ;
      78 de calcul seulement si K ≥ ze (mesuré 95 : le modèle compte le pire cas). VERTEX « derrière » (ze ≤ NEAR) : 3 + 15 + 14 = 32 (mesuré 31).
    TRI : 3 + 2 × 3 = 9 ; rejeté par le cache : + 4 (mesuré 12) ; accepté : + 17 (lecture du cache, émission des 13 mots du TRI_2D) puis le
      triangle comme TRI_2D (88 de setup, mesuré à l'étape 6, + 2,2 par pixel testé de la boîte, ou + 8 si rejeté par D ou boîte vide ; mesuré 34 pour un D = 0).
  Ordre de grandeur : les 8 VERTEX d'un cube coûtent 8 × 112 = 900 cycles de clk_core (≈ 12 µs), sans compter les triangles.
  Débit mesuré d'une image de la démo (CLEAR 640 × 360 couleur + Z, 2 cubes, 24 TRI) : ≈ 487 000 cycles de clk_core (6,6 ms) dont ≈ 237 000 pour
  les deux cubes ; la géométrie (VERTEX, TRI) en occupe 2 300 : c'est le remplissage qui limite, pas la géométrie.
  [À VÉRIFIER : 2,2 cycles par pixel de la boîte est un majorant (≈ 1,4 mesuré sur les cubes de l'étape 7) ; seuls GFX_STAT[1], GFX_FREE et
  le moment des SWAP en dépendent.]
Étape 8 (modes graphiques hérités, GfxCard(etape=8) ; rapport 16 §5.3, §5.4, §6.2, §8.2) :
  - le MIROIR est complet : GFX_MIRROR = 3'b111 par défaut ([0] VRAM + registres vidéo, [1] attributs 0x8C00-0x8D7F, [2] BANK0/BANK1
    0xF060-0xF061 + fenêtres 0xA000-0xDFFF SEULEMENT quand la banque de la fenêtre (celle du CPU : cpu.bank[(a >> 14) & 1]) est une des 4
    banques FB_BANK0 … +3 de l'image 4 bits) ; la carte garde ses copies de BANK0 / BANK1 (0 et 1 au reset du bus) et écrit le mot dans SA
    SDRAM à A16 = banque × 8 192 + (a & 0x1FFF), refaisant le même test de banque que le CPU. Les lectures de ces adresses restent LOCALES
    (la carte rend 0). Les écritures miroir coûtent comme toutes les écritures postées (FIFO de 8, 12 cycles de bus chacune) ;
  - l'ÉCRAN en mode graphique hérité (VID_MODE[0] = 1, GFX_DISP[1:0] = 0) : image 1 bit, couleur par case, image 4 bits, palettes CGA et
    programmable, 480p et 720p (gfx_model.legacy_graphics). Les attributs et la VRAM sont lus EN DIRECT, les registres (VID_MODE,
    VID_COLORS, FB_SHOW, palette) sont ceux pris au dernier blanking (comme le texte), l'image 4 bits est lue dans la SDRAM au moment
    où l'on demande l'écran (image n° FB_SHOW de ce blanking : banques FB_BANK0 + 2 × FB_SHOW) ;
  - GFX_STAT[7] = « image 4 bits affichée = image demandée » : 1 quand FB_SHOW pris au dernier blanking vertical DE LA CARTE (la « photo »
    de im1gfx_fetch4 : show_l, prise à CHAQUE blanking, même hors mode image 4 bits) est égal à FB_SHOW reçu par le miroir. Il vaut 1 au
    reset ; après un changement de FB_SHOW il retombe à 0 jusqu'au prochain blanking de la carte (au plus une trame) ; la lecture de
    GFX_STAT vient après toutes les écritures postées (le pont les vide d'abord). Le balayage de la carte n'est pas calé sur celui du CPU
    (autre quartz) : le DÉCALAGE est le paramètre `vf_phase` (cycles du CPU, de 0 à 419 999 ; la carte est en avance de vf_phase) ; en 720p
    le blanking de la carte (ligne 720 sur 750) vient de toute façon 19 200 cycles après celui du CPU (ligne 480 sur 525).
Étape 9 (GfxCard(etape=9) ; rapport 16 §15) : gfx_model.Moteur(tex=True) : tramage de Bayer (SET_STATE[4], 9a) et textures (LOAD_TEX 0x15,
TRI_TEX 0x16, 9b), règles R32-R42 de la docstring de Moteur. La mémoire de texture (4 096 mots) survit au reset du bus (elle n'est pas
vidée, §15.2), W et H reviennent à 8. Avant l'étape 9, 0x15 et 0x16 restent des codes inconnus (en-tête seul sauté, GFX_CERR + 1) et le
bit 4 de SET_STATE est sans effet. [À VÉRIFIER avec le RTL de l'étape 9 : les coûts ci-dessous sont des ESTIMATIONS ; seuls GFX_STAT[1],
GFX_FREE et le moment des SWAP en dépendent.]
  Coût estimé, en cycles de clk_core : LOAD_TEX : 3 + 3 (décodage et mots) + 8 (mise en route) + W × H / 2 (un texel de 16 bits par demi-cycle,
    comme une lecture en rafale ; 64 × 64 : ≈ 2 060 cycles soit ≈ 28 µs) ; TRI_TEX : comme un TRI_2D (3 + 19 mots, setup COST_TRI_SETUP, 2,2 par
    pixel de la boîte, 8 si rejeté) PLUS 30 cycles de setup pour les gradients de u et de v (COST_TEX_SETUP : 2 divisions de plus
    sur 8 diviseurs en parallèle, donc ≈ 30 cycles ; le tramage ne coûte rien : il est calculé à la volée).
  9e (transparence 50 %, §15.3 ; GfxCard(etape=9) l'inclut : 9e fait partie de l'étape 9, l'étape 10 est la synthèse finale) :
    gfx_model.Moteur(transp=True) : SET_STATE[5] pour les triangles, BLIT p[1] ; règles R43-R46. Avant l'étape 9 le bit 5 et p[1] sont sans effet.
    Coût MESURÉ sur gfx/tri_gfx.v et gfx/moteur_gfx.v (banc gfx/verif/transp_misepoint/tb_perf.v, triangles rectangles de jambe 10, 30 et 100
    pixels, 4 859 pixels au plus, et BLIT 99 × 60) : triangle transparent : +COST_TRANSP_TRAV = 7 cycles par travée et +COST_TRANSP_BOX = 0,6 par
    pixel de la boîte (la lecture de la couleur de la cible est une rafale de plus par travée : 1 mot de 32 bits par cycle plus la latence) ; BLIT
    p[1] : une rafale de plus par segment de ligne (lecture de la destination), COST_BLIT_TRANSP_BURST = 25 cycles par rafale de destination EN PLUS
    de COST_BURST et des mots (R46). Les chiffres sont dans les commentaires des constantes. Écart connu, qui ne vient pas de la 9e : le BLIT p[1] = 0
    du modèle reste sous les cycles mesurés (voir COST_BLIT_TRANSP_BURST).
Étape 10 (GfxCard(etape=10) ; Irchystem rapport 04 §2) : gfx_model.Moteur(ligne_v=True) : la commande LINE_V (0x1F, 2 mots : lignes entre sommets du cache,
  rejet par ligne dans GFX_REJ). ANNONCE : GFX_STAT[12] = 1 (masque 0x1000 ; les bits 15-12 lisaient 0 jusqu'ici ; le bit 11 est late_flag de la vraie carte (gfx_ref.v, rapport 16) : LINE_V n'y touche pas ; GFX_ID reste 0x6F01 : les programmes existants le comparent
  exactement). Sur une carte plus ancienne le bit lit 0 et 0x1F est un code inconnu (en-tête seul sauté). Temps : MESURÉ sur le RTL (rapport 16 §29.2,
  gfx/verif/lv_misepoint/lvcyc.py) : COST_CMD + 2 mots + COST_LV_CMD, plus le trait de LINE (COST_LINE_STEP, COST_LINE_WRITE) + COST_LV_LINE par ligne
  tracée, COST_LV_REJ par ligne rejetée, et COST_LV_REJ1 si la ligne 1 est rejetée alors qu'une ligne 2 suit.
Le paramètre `etape` dit jusqu'où le RTL est arrivé : ce qui n'existe pas encore sur la vraie carte lit 0 (§6.2, §12.2). Défaut : 5
(l'étape 6 est demandée par GfxCard(etape=6) : avant, les codes 3D sont sautés et GFX_REJ lit 0 ; l'étape 7 par GfxCard(etape=7)).

Trois parties, comme le matériel :
  1. le PONT de la carte CPU (im1r_gbridge, §5.2, §5.5, §12.1) : quelles écritures du CPU partent vers la carte
     (registres 0xF0A0-0xF0BF = GFX_MASK ; miroir = GFX_MIRROR[0] : VRAM 0x8000-0x8BFF + registres vidéo 0xF010-0xF017 ;
     fenêtre 0xE000-0xEFFF = GFX_WIN, option `win`), écritures POSTÉES dans une FIFO de 8, lectures bloquantes et ordonnées,
     délai maximum GTIMEOUT = 1 023 cycles (au-delà : écriture perdue, lecture 0x0000, LINK_STAT[3] = 1 et la FIFO des
     écritures postées est VIDÉE), carte absente, et le COÛT en cycles du CPU ;
  2. les FILS du bus (8 bits multiplexés, 2 octets d'adresse) : défauts injectables ;
  3. la CARTE : décodage des adresses (§5.3), registres (§6.2), VRAM et registres vidéo miroir (§6.1), balayage et écran (§8),
     fenêtre sur sa SDRAM de 4 M mots (§7.1, étape 3), FIFO de commandes (§10), moteur 2D (étape 5), TRI_2D (étape 6) et géométrie (étape 7).

Coût en cycles du CPU (§5.2) : une LECTURE vers la carte coûte 5 + 12 cycles (le LW de l'émulateur en compte déjà 5 :
on ajoute `rd_wait` = 12), après la sortie de toutes les écritures déjà postées ; une lecture de la FENÊTRE attend en plus
la SDRAM : `win_rd_wait` = 7 cycles du CPU ≈ 20 cycles de clk_core à 74,25 MHz en moyenne (rafale d'un mot ≈ 6 cycles,
capture, passage d'horloge, parfois derrière une rafale du balayage ou un rafraîchissement) [À VÉRIFIER : mesure au banc] ; une ÉCRITURE coûte 3 cycles (le SW de
l'émulateur) tant que la FIFO de 8 du pont n'est pas pleine ; chaque écriture occupe le bus `bus_wr` = 12 cycles.
Le partage du bus avec la carte E/S n'est pas compté (l'émulateur ne compte pas non plus les accès à la carte E/S).

Temps de la carte : son balayage n'est pas calé sur celui du CPU (autre quartz). Ici, la trame de la carte dure 420 000
cycles du CPU (1/60 s, en 720p comme en 480p) et commence au cycle -vf_phase (défaut 0 : les deux cartes démarrent
ensemble, le balayage 480p de la carte graphique est alors exactement celui de la carte CPU).

Utilisation :
    from gfx_card import GfxCard
    cpu.gfx = GfxCard()                     # carte présente, bitstream 720p
    cpu.gfx = GfxCard(p720=False)           # bitstream 480p
    cpu.gfx = GfxCard(present=False)        # carte absente (RDY_N_GFX = 1) : tout lit 0, écritures jetées
    cpu.gfx = GfxCard(ad_stuck={5: 1})      # défaut : fil AD[5] collé à 1 (touche les bits 5 et 13, adresses ET données)
    cpu.gfx = GfxCard(bad_every=50)         # défaut : un paquet sur 50 arrive mal formé (GFX_ERR + 1, pas d'ACK)
    cpu.gfx = GfxCard(mute=True)            # défaut : carte prête mais qui ne répond jamais (fil ACK coupé)
    cpu.gfx = GfxCard(etape=3)              # SDRAM, fenêtre 0xE000, auto-test ; défaut : étape 2
    cpu.gfx = GfxCard(etape=3, sdcal_init=0b011)   # défaut : la carte démarre avec un mauvais réglage de capture
    cpu.gfx = GfxCard(etape=3, sdcal_bon=0b100, sdcal_larg=1)   # un seul réglage lit juste : 0b100 (défaut : 0b000 et 0b100)
    cpu.gfx = GfxCard(etape=3, sd_dq_stuck={21: 0})  # défaut : fil DQ21 de la SDRAM collé à 0 (bit 5 des mots impairs)
    cpu.gfx = GfxCard(etape=3, sd_alias=1 << 13)     # défaut : ligne d'adresse coupée : la banque b+2 tombe sur b (b[1] perdu)
    cpu.gfx = GfxCard(etape=4)              # images F16 : DISP_*, double tampon au blanking vertical, GFX_STAT[3]
    cpu.gfx = GfxCard(etape=5)              # FIFO de commandes + moteur 2D (GFX_FREE, GFX_LOST, GFX_STAT[1], [2] et [10], GFX_PIX…), défaut
    cpu.gfx = GfxCard(etape=6)              # + TRI_2D (3D en coordonnées d'écran) et GFX_REJ
    cpu.gfx = GfxCard(etape=7)              # + SET_MATRIX, SET_VIEW, VERTEX, TRI (géométrie : transformation, projection, cache de 256 sommets)
    cpu.gfx = GfxCard(etape=8)              # + modes graphiques hérités, miroir complet (attributs, BANK0/1, fenêtres 504-507), GFX_STAT[7]
    cpu.gfx = GfxCard(etape=2)              # comme avant l'étape 3 (pas de SDRAM, pas d'images, pas de commandes)
    cpu.gfx.settle()                        # (tests) finit toutes les commandes en attente avant de relire la SDRAM
    img = cpu.gfx.screen(cpu.cycles)        # image active de la carte (liste de lignes de pixels RVB 24 bits)
"""
import os
import sys
from array import array
from collections import deque

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gfx_model
from gfx_model import CGA12, FRAME_CYCLES, LONGUEURS, LONGUEURS_LV, LONGUEURS_TEX, Moteur

MASK = 0xFFFF
GFX_ID = 0x6F01                 # « 6F » ≈ GF, version 01 (§6.2)
SDRAM_WORDS = 1 << 22           # 4 M mots de 16 bits (§7.1)
WIN_WORDS = 0x1000              # fenêtre 0xE000-0xEFFF : 4 096 mots, page GWIN_BANK
CMD_DEPTH = 1024                # FIFO de commandes (§10.1)
CPU_HZ = 25_200_000
SELFTEST_MS = 58.0              # auto-test de toute la SDRAM : ≈ 4,3 M cycles de clk_core ≈ 58 ms (gfx/sdram_gfx.v)
WIN_RD_WAIT = 7                 # attente SDRAM d'une lecture de fenêtre, en cycles du CPU (≈ 20 cycles de clk_core)
CORE_HZ = 74_250_000            # clk_core (§4.2) : le moteur
CORE_PER_CPU = CORE_HZ / CPU_HZ   # cycles de clk_core par cycle du CPU (≈ 2,946)
# coût du moteur (étape 5), en cycles de clk_core, d'après les débits MESURÉS sur le RTL (gfx/moteur_gfx.v) : CLEAR et FILL_RECT
# grands ≈ 0,54 cycle par pixel (FILL_RECT 8×8 : 1,50), BLIT ≈ 1,10, LINE ≈ 6,07 (4,39 hors de la cible)
COST_CMD = 3                    # décodage d'une commande (+ 1 par mot lu dans la FIFO)
COST_BURST = 8                  # mise en route d'une rafale de SDRAM (64 mots de 32 bits = 128 pixels au plus)
COST_PIXEL = 0.5                # un mot de 16 bits en rafale (2 pixels par cycle) ; BLIT : lecture + écriture = 1 cycle par pixel
COST_LINE_STEP = 4.39           # LINE : un pas de Bresenham (tous, même hors de la cible)
COST_LINE_WRITE = 1.68          # LINE : en plus, un pixel écrit dans la cible (4,39 + 1,68 = 6,07)
# coût de TRI_2D (étape 6, ESTIMATION d'après §7.3, à vérifier avec le RTL), en cycles de clk_core
COST_TRI_SETUP = 88             # setup d'un triangle dessiné, mesuré sur gfx/tri_gfx.v (étape 6) : 79 cycles en plat, 88 en Gouraud ; on garde le pire
COST_TRI_PIXEL = 2.2            # par pixel testé de la boîte englobante découpée (§7.3 : 66 cycles pour une travée de 30 pixels)
COST_TRI_REJ = 8                # triangle rejeté ou de boîte vide : seulement D et la boîte
# coût des textures (étape 9b), ESTIMÉ [À VÉRIFIER quand l'agent RTL aura mesuré gfx/tri_gfx.v et gfx/moteur_gfx.v de l'étape 9] :
COST_TEX_LOAD = 8               # LOAD_TEX : mise en route de la lecture SDRAM (en plus de 3 + 3 mots) ; puis COST_TEX_TEXEL par texel copié
COST_TEX_TEXEL = 0.55           # LOAD_TEX : mesuré sur le RTL (étape 9) : 64×64 en 2 227-2 397 cycles, 32×32 en 559 ≈ 0,55 par texel
COST_TEX_SETUP = 8              # TRI_TEX : setup en plus de COST_TRI_SETUP, mesuré sur le RTL : 92 / 96 cycles (plat / Gouraud) contre 81 / 90 pour TRI_2D
# 9e (transparence 50 %), MESURÉ sur le RTL (gfx/verif/transp_misepoint/tb_perf.v, cycles de clk_core, du début du triangle à la fin de la dernière
# écriture) : triangle plat sans Z 11 026 → 15 562 (4 859 pixels, 86 travées), plat avec Z 20 141 → 25 572, Gouraud avec Z 19 184 → 26 349,
# TRI_TEX Gouraud tramé avec Z 20 399 → 26 340 (jambes de 30 pixels : 1 585 → 2 601, 3 302 → 4 367, 3 391 → 3 149, 3 384 → 4 504 ; de 10 pixels :
# 263 → 405, 653 → 635, 502 → 724, 759 → 980 : le bruit de mesure (rafraîchissement de la SDRAM, balayage) est de l'ordre de ± 250 cycles). Les
# 12 différences (transparent - opaque) sont ajustées par moindres carrés sur (travées, pixels de la boîte) : 7,2 cycles par travée et 0,60 par pixel de la
# boîte (résidus au plus 1 400 cycles sur 26 000, soit 5 %).
COST_TRANSP_TRAV = 7            # 9e : triangle transparent : par travée (ligne de la boîte avec au moins un pixel dedans), la lecture de la couleur de la cible
COST_TRANSP_BOX = 0.6           # 9e : triangle transparent : par pixel de la boîte (un mot de 32 bits lu par cycle, deux pixels, et le mot écrit est calculé après)
# BLIT p[1] : 99 × 60 (sx, dx de parités variées, deux surfaces) : p = 0 / 1 : 11 205-12 600 cycles (moyenne 11 757), p = 2 / 3 : 17 536-18 515 (moyenne
# 17 759) ; 100 × 60 dans la MÊME surface (décalage 3, 2) : p = 0 11 402, p = 2 18 304. Le modèle compte 105 rafales de destination en plus (R46) et déjà
# COST_BURST + 0,5 par pixel pour chacune : 3 810 cycles de plus pour 99 × 60, 3 840 pour 100 × 60, alors que le RTL en ajoute 6 002 et 6 902 : il manque 2 192 et
# 3 062 cycles, soit 21 et 29 par rafale de destination : on garde 25. [À VÉRIFIER : le BLIT p[1] = 0 du modèle (7 630 cycles pour 99 × 60) est lui-même sous
# les 11 757 mesurés ; ce défaut vient de COST_BURST = 8 sur les rafales du BLIT (le RTL y perd ≈ 40 cycles par rafale) et n'est pas corrigé ici.]
COST_BLIT_TRANSP_BURST = 25     # 9e : BLIT p[1] : par rafale de lecture de la destination, en plus de COST_BURST et des mots
# coût de la géométrie (étape 7), en cycles de clk_core, MESURÉ sur le RTL (gfx/geo_gfx.v branchée dans gfx/moteur_gfx.v ; banc de mise
# au point gfx/verif/geo_misepoint/tb_g7.v, 50 ou 100 commandes identiques d'affilée). Un mot d'une commande 3D coûte 3 cycles à l'interpréteur
# du moteur (lecture de la FIFO, présentation à la géométrie : 2 + 3 par mot, soit COST_CMD + 3 par mot à 1 cycle près), puis la géométrie calcule :
# LINE_V (étape 10), MESURÉ sur le RTL (gfx/verif/lv_misepoint/tb_lvcyc.v, rapport 16 §29.2 : de l'en-tête lu à l'en-tête suivant) : LINE_V d'une ligne
# = LINE du même trait + 4 (251 → 255, 47 → 51, 41 → 45, trait découpé 481 → 485) ; la ligne 2 = son LINE − 7 ; une ligne rejetée seule : 11 cycles ;
# deux rejets : 14 ; ligne 1 rejetée puis trait : + 3 ; ligne 2 rejetée après un trait : + 0 (caché par le trait). Dans ce modèle (COST_CMD + 2 mots ;
# LINE = COST_CMD + 6 mots + trait) : + 6 par commande, + 2 par ligne tracée, 0 par ligne rejetée, + 3 si la ligne 1 est rejetée et qu'une ligne 2 suit.
COST_LV_CMD = 6                 # LINE_V : par commande (deux mots présentés à la géométrie, drapeaux, retour au moteur)
COST_LV_LINE = 2                # LINE_V : par ligne tracée, en plus du trait de LINE (flux de 6 mots de la géométrie, état S_LVW)
COST_LV_REJ = 0                 # LINE_V : par ligne rejetée (drapeau d'une entrée du cache ≠ OK) : rien de plus
COST_LV_REJ1 = 3                # LINE_V : la ligne 1 est rejetée ET une ligne 2 suit (i2 ≠ i1) : relecture des drapeaux de la ligne 2
COST_GEO_WORD = 3               # par mot d'une commande 0x11-0x14 (au lieu de 1 pour les autres)
COST_VTX = 94                   # VERTEX projeté, calcul après le dernier mot : 9 produits, 3 sommes, 29 + 29 + 16 pas de division, cache
#                                 (78 si K ≥ ze : pas de division de zs, R28 ; le modèle ne distingue pas ce cas : on garde le pire)
COST_VTX_NEAR = 14              # VERTEX derrière le plan proche : transformation seulement, pas de division
COST_TRI_CACHE = 4              # TRI rejeté par le cache : lecture du mot 3 des 3 entrées
COST_TRI_EMIT = 17              # TRI accepté : lecture du cache + émission des 13 mots du TRI_2D (avant le setup du triangle)


def motif16(a22, inv=0):
    """Motif de l'auto-test (gfx/sdram_gfx.v, im1gfx_sdtest) pour le mot de 16 bits A16 = a22 : mot de 32 bits a = A16 >> 1,
    {a[20:5] ^ 0x5A3C, a[15:0] ^ 0xC3A5} ; moitié haute (bits 31-16) = A16 impair. inv = 1 : inversé."""
    a = (a22 >> 1) & 0x1FFFFF
    v = ((a >> 5) ^ 0x5A3C) if a22 & 1 else ((a & 0xFFFF) ^ 0xC3A5)
    return (v ^ (0xFFFF if inv else 0)) & MASK

# Registres de la carte (§6.2) : numéro = adresse - 0xF0A0
R_ID, R_STAT, R_FREE, R_CMD, R_VFRAME, R_TEST, R_CNT, R_ERR = range(8)
R_GWIN, R_DISP, R_BASE_H, R_BASE_L, R_W, R_H, R_SDCAL, R_LEDS = range(8, 16)
R_REJ, R_PIX, R_CERR, R_LOST = 16, 17, 18, 19

# Registres vidéo hérités reçus par le miroir (§6.1) : 0xF010 + n, masque des bits gardés
VREG_MASK = [0x0FFF, 0x0003, 0x000F, 0x00FF, 0x0000, 0x0001, 0x000F, 0x0FFF]   # 0xF014 (VID_FRAME) : lecture seule


class SdramVue:
    """La SDRAM de la carte vue comme un tableau de 4 M mots (pour gfx_model.Moteur) : mem[i], mem[a:b] (lecture), mem[i] = v,
    mem[a:b] = liste. Les écritures passent par les défauts injectés de la carte (fil DQ collé, ligne d'adresse coupée)."""

    def __init__(self, card):
        self.c = card

    def __getitem__(self, k):
        if isinstance(k, slice):
            return self.c.sdram_read(k.start, k.stop - k.start)
        return self.c.sdram_get(k)

    def __setitem__(self, k, v):
        c = self.c
        if not isinstance(k, slice):
            c.win_write(k, v)
            return
        a = k.start
        if c.sd_dq_stuck or c.sd_alias:                   # chemin lent : mot par mot
            for i, w in enumerate(v):
                c.win_write(a + i, w)
            return
        i, n = 0, len(v)
        while i < n:
            off = (a + i) & (WIN_WORDS - 1)
            m = min(n - i, WIN_WORDS - off)
            c._page((a + i) >> 12)[off:off + m] = array('H', v[i:i + m])
            i += m


def longueurs_etape(etape):
    """Table des longueurs de commande (en-tête compris) de la carte à cette étape : 0x15 et 0x16 depuis l'étape 9, 0x1F (LINE_V) depuis l'étape 10."""
    return LONGUEURS_LV if etape >= 10 else LONGUEURS_TEX if etape >= 9 else LONGUEURS


class GfxCard:
    def __init__(self, present=True, p720=True, win=None, mirror=None, ad_stuck=None, bad_every=0, mute=False,
                 rd_wait=12, bus_wr=12, fifo_d=8, gtimeout=1023, rd_absent=1, sdcal_init=0b100, sdcal_bon=0b000,
                 sdcal_larg=2, sd_dq_stuck=None, sd_alias=0, selftest_ms=SELFTEST_MS, win_rd_wait=WIN_RD_WAIT,
                 vf_phase=0, log=False, etape=5, font=None, moteur=True, fb_bank0=504):
        # ---- paramètres ----
        self.etape = etape              # étape du plan (§14) atteinte par le RTL : ce qui n'existe pas encore lit 0
        self.present = present          # False = carte absente (RDY_N_GFX = 1, tirage vers le haut)
        self.p720 = p720                # bitstream 720p (True) ou 480p (False) : GFX_STAT[5], DISP_H au reset, écran
        self.fmt = '720' if p720 else '480'
        self.win = (etape >= 3) if win is None else win   # GFX_WIN : 0xE000-0xEFFF va vers la carte (1 à partir de l'étape 3)
        self.mirror = (7 if etape >= 8 else 1) if mirror is None else mirror   # GFX_MIRROR : [0] VRAM + 0xF010-0xF017 ; [1] attributs ; [2] BANK0/BANK1 + fenêtres (étape 8 : 3'b111)
        self.legacy = etape >= 8        # modes graphiques hérités (1 bit, couleur par case, image 4 bits) et GFX_STAT[7] : étape 8
        self.fb_bank0 = fb_bank0        # image 4 bits : banques fb_bank0 … +3 (paramètre FB_BANK0 de la carte : A16 0x3F0000-0x3F7FFF)
        self.rd_wait = rd_wait          # cycles CPU AJOUTÉS à un LW vers la carte (5 + 12, §5.2)
        self.bus_wr = bus_wr            # cycles de bus d'une écriture (4 octets + ACK + silence, §5.2)
        self.fifo_d = fifo_d            # FIFO des écritures postées du pont (FIFO_D = 8)
        self.gtimeout = gtimeout        # délai maximum d'un paquet (GTIMEOUT = 1 023 cycles = 40 µs, §5.2)
        self.rd_absent = rd_absent      # lecture vers une carte absente : 0x0000 au cycle suivant (§12.1)
        self.win_rd_wait = win_rd_wait  # attente SDRAM d'une lecture de fenêtre (cycles CPU)
        self.selftest_cycles = int(selftest_ms * CPU_HZ / 1000)   # durée d'un auto-test
        self.vf_phase = vf_phase        # avance (en cycles CPU) du balayage de la carte sur celui du CPU
        self.font = font or gfx_model.load_font()
        # ---- défauts injectables (partie 2) ----
        self.ad_stuck = dict(ad_stuck or {})   # {n : 0 ou 1} : fil AD[n] collé (bits n et n+8 de chaque mot, adresses et données)
        self.bad_every = bad_every      # > 0 : un paquet sur bad_every arrive mal formé
        self.sdcal_bon = sdcal_bon      # le 1er réglage de capture qui lit juste sur cette carte (None : tous). Défaut 0b000 (montant,
                                        # rd_extra 0) avec sdcal_larg = 2 : 0b000 et 0b100 (descendant, rd_extra 0) lisent juste, d'après la
                                        # fiche EM638325 (fig. 2 p.21), à 74,25 comme à 54 MHz [À VÉRIFIER sur la carte]
        self.sdcal_larg = sdcal_larg    # combien de réglages CONSÉCUTIFS (dans l'ordre des instants de capture) lisent juste [À VÉRIFIER :
                                        # la donnée de la puce est valable un peu moins d'une période de clk_core, soit 1 ou 2 demi-périodes]
        self.sd_dq_stuck = dict(sd_dq_stuck or {})   # {n : 0 ou 1} : fil DQ[n] (0-31) de la SDRAM collé
        self.sd_alias = sd_alias & (SDRAM_WORDS - 1)  # bits de A16 perdus (ligne d'adresse coupée) : mots repliés
        self.mute = mute                # True : la carte reçoit tout mais ne répond jamais (pas d'ACK)
        self.moteur_actif = moteur      # False : personne ne vide la FIFO de commandes (essai de GFX_LOST)
        self.arrive = 0                 # cycle CPU où le paquet en cours arrive à la carte (fin du paquet sur le bus)
        # ---- pont (partie 1) ----
        self._fifo = deque()            # fins (en cycles CPU) des écritures encore dans la FIFO du pont
        self._dead_until = -1           # une écriture sans réponse : la FIFO sera vidée à ce cycle (délai dépassé)
        self.timeout = 0                # LINK_STAT[3] : délai dépassé, collant, remis à 0 par la lecture
        self.sent = 0                   # paquets envoyés sur le bus par le pont (pour les tests)
        self.flushed = 0                # écritures postées perdues au vidage de la FIFO après un délai dépassé
        self.log = [] if log else None  # (cycle, 'W' ou 'R', adresse, donnée) de chaque paquet, si log=True
        # ---- carte (partie 3) : ce qui ne dépend que du reset LOCAL (mise sous tension, S1 de la carte graphique) ----
        self.sdcal_init = sdcal_init    # paramètre SDCAL_INIT du bitstream
        self.sdcal = sdcal_init         # GFX_SDCAL : SDCAL_INIT à la mise sous tension, gardé au reset du bus (§6.2)
        self.sd_pages = {}              # SDRAM : page de 4 096 mots → array ; page absente = motif de l'auto-test
        self.vram = [0] * 0x0C00        # VRAM miroir (BSRAM : non remise à zéro par le reset du bus)
        self.attr = [0] * 384           # attributs de couleur par case miroir 0x8C00-0x8D7F (étape 8 ; BSRAM aussi)
        self.mire_force = False         # True = bus en reset ou bus_clk arrêtée : la carte montre sa mire (§4.3)
        self.model = None               # le moteur (gfx_model.Moteur, étape 5 et suivantes), refait à chaque reset du bus
        self.cmd_log = []               # mots reçus par GFX_CMD (pour les tests)
        self.selftests = 0              # auto-tests SDRAM demandés par GFX_SDCAL[15] (étape 3)
        self.st_inv = 0                 # motif de l'auto-test inversé (change à chaque relance)
        self.st_start = 0               # début de l'auto-test en cours (cycle CPU)
        self.st_end = self.selftest_cycles   # fin de l'auto-test (cycle CPU) : le 1er part au reset local (cycle 0)
        self.st_err = self._selftest_fails()
        self.now = 0                    # cycle CPU du dernier paquet (registres qui dépendent du temps)
        self.last_act = None            # cycle du dernier paquet reçu (LED 5)
        self.n_mirror = 0               # écritures miroir reçues
        self.hist = []                  # (étape 4) registres d'affichage : [(n° de blanking de l'écriture, état), …] ; -1 = reset
        self.swap_t = None              # (étape 4) cycle de la dernière écriture de DISP_BASE_H/L (GFX_STAT[3])
        self.reset()

    def reset(self, cycles=0):
        """Reset du bus (§4.3, §6.2) : registres et compteurs à leurs valeurs de départ. La VRAM miroir, la SDRAM,
        GFX_SDCAL et le balayage (reset local) continuent. cycles : instant du reset (GFX_VFRAME repart de 0)."""
        self.test = 0
        self.cnt = 0
        self.err = 0
        self.gwin_bank = 0
        self.disp = 0
        self.base_h = 0
        self.base_l = 0
        self.disp_w = 640
        self.disp_h = 360 if self.p720 else 480
        self.leds_reg = 0
        self.rej = self.pix = self.cerr = self.lost = 0
        self.lost_flag = 0              # GFX_STAT[10] : collant jusqu'à la lecture de GFX_LOST
        self.cmds = deque()             # FIFO de commandes (§10.1) : (cycle d'arrivée, mot)
        self._pixfrac = 0               # pixels écrits pas encore comptés dans GFX_PIX (÷ 256)
        self.eng_t = float(cycles)      # cycle CPU où le moteur sera libre
        self.cur_end = float(cycles)    # fin de la commande en cours
        tex = self.etape >= 9                   # étape 9 : tramage et textures ; la mémoire de texture survit au reset du bus (§15.2)
        self.model = (Moteur(SdramVue(self), tri_2d=self.etape >= 6, geo=self.etape >= 7, tex=tex, transp=self.etape >= 9,
                             ligne_v=self.etape >= 10, tex_mem=self.model.tex_mem if tex and self.model is not None else None) if self.etape >= 5 else None)
        self.swap_log = []              # (base, attend, cycle du décodage, cycle où le moteur repart) de chaque SWAP (pour les tests)
        self.fifo_max = 0               # plus grand nombre de mots vus dans la FIFO de commandes (pour les tests)
        self.bank = [0, 1]              # copies de BANK0 / BANK1 (étape 8) : 0 et 1 au reset, comme la carte CPU
        self.vreg = [0, 0, 0, 0x0F, 0, 0, 0, 0]     # 0xF010-0xF017 au reset, comme la carte CPU (VID_COLORS = 0x0F)
        self.pal = list(CGA12)          # palette programmable : 16 entrées de 12 bits ; au départ la palette CGA
        self.pal_addr = 0
        self.vf_base = self._vblanks(cycles)   # GFX_VFRAME = débuts de blanking vertical depuis le reset du bus
        self.swap_t = None
        self._pal_t = tuple(self.pal)
        self.hist.append((-1, self._disp_state()))   # le reset du bus remet les registres d'affichage tout de suite
        # moteur : état 0x0003, KEY = 0 (Moteur.reset) ; matrice identité, cx = cy = 0, f = 256, K = 256, NEAR = 1, cache invalide : étape 7

    # =================================================================================================================
    #  1. Le pont de la carte CPU : appelé par les crochets de IM1 (im1emu.py)
    # =================================================================================================================
    def sends(self, a, bank=None):
        """Vrai si le pont envoie une écriture du CPU à l'adresse a vers la carte graphique (§5.3, §5.5). bank : la banque que le CPU a
        choisie pour la fenêtre de a (BANK0 pour 0xA000-0xBFFF, BANK1 pour 0xC000-0xDFFF), seulement pour ces adresses."""
        if 0xF0A0 <= a <= 0xF0BF:
            return True                                           # GFX_MASK = 0x0C00 : 0xF0Ax, 0xF0Bx
        if self.mirror & 1 and (0x8000 <= a < 0x8C00 or 0xF010 <= a <= 0xF017):
            return True                                           # miroir : VRAM (sans les attributs) et registres vidéo
        if self.mirror & 2 and 0x8C00 <= a < 0x8D80:
            return True                                           # miroir : attributs de couleur par case
        if self.mirror & 4:
            if a in (0xF060, 0xF061):
                return True                                       # miroir : BANK0, BANK1
            if 0xA000 <= a < 0xE000:                              # miroir : fenêtres SDRAM, seulement la banque de l'image 4 bits
                return bank is not None and ((bank - self.fb_bank0) & 0x1FF) < 4
        return self.win and 0xE000 <= a < 0xF000                  # fenêtre sur la SDRAM de la carte

    def write(self, a, v, cpu):
        """Crochet de IM1.write : toute écriture du CPU à partir de 0x8000, APRÈS l'écriture locale (miroir = en plus)."""
        bank = cpu.bank[(a >> 14) & 1] if 0xA000 <= a < 0xE000 else None
        if not self.sends(a, bank) or not self.present:           # carte absente : écriture jetée sans attente
            return
        self._packet(True, a, v, cpu)

    def read(self, a, cpu):
        """Crochet de IM1.read / io_read : lecture du CPU vers la carte (registres 0xF0A0-0xF0BF, fenêtre si win)."""
        if not self.present:
            cpu.cycles += self.rd_absent                          # 0x0000 tout de suite : rien ne se bloque
            return 0
        return self._packet(False, a, 0, cpu)

    def io_read(self, r, cpu):
        """Crochet de IM1.io_read pour 0xF0A0-0xF0BF et LINK_STAT (0xF0F0, registre LOCAL de la carte CPU : aucun paquet)."""
        if r == 0xF0:
            return self.link_stat()
        return self.read(0xF000 | r, cpu)

    def link_stat(self):
        """LINK_STAT (§5.5) : [2] carte graphique prête, [3] délai dépassé côté graphique (remis à 0 par la lecture).
        [0] et [1] (carte E/S) : l'émulateur ne modélise pas la liaison de la carte E/S, ils restent à 0 comme avant."""
        v = (int(self.present) << 2) | (self.timeout << 3)
        self.timeout = 0
        return v

    def _slot(self, cpu):
        """Une place dans la FIFO des écritures postées : le CPU n'attend que si elle est pleine. Rend l'heure (cycles)."""
        q = self._fifo
        t = cpu.cycles
        while q and q[0] <= t:                                    # écritures déjà sorties (ou jetées au vidage)
            q.popleft()
        if len(q) >= self.fifo_d:                                 # FIFO pleine : le CPU attend la sortie de la plus ancienne
            t = cpu.cycles = q.popleft()
        return t

    def _drain(self, cpu):
        """Une lecture part après toutes les écritures déjà dans la FIFO (elle voit leurs effets, §5.2)."""
        if self._fifo and self._fifo[-1] > cpu.cycles:
            cpu.cycles = self._fifo[-1]
        self._fifo.clear()

    def _packet(self, wr, a, v, cpu):
        """Un paquet sur le bus (§5.1) : la carte le reçoit (à travers les fils) ; renvoie la donnée lue, ajoute l'attente du CPU."""
        if wr:
            t = self._slot(cpu)
            if t < self._dead_until:                              # une écriture plus ancienne attend son délai : au vidage
                self._fifo.append(self._dead_until)               # de la FIFO, celle-ci sera perdue sans être envoyée
                self.flushed += 1
                return 0
        else:
            self._drain(cpu)
        self.sent += 1
        if self.log is not None:
            self.log.append((cpu.cycles, 'W' if wr else 'R', a, v))
        a = self._wire(a)
        d = 0
        if self.bad_every and self.sent % self.bad_every == 0:
            self.err = (self.err + 1) & MASK                      # paquet mal formé : compté dans GFX_ERR, sans ACK (§5.1)
            ack = False
        else:
            self.now = self.last_act = cpu.cycles
            self.cnt = (self.cnt + 1) & MASK                      # GFX_CNT compte aussi le paquet qui le lit (§6.2)
            if wr:
                q = self._fifo
                self.arrive = max(t, q[-1] if q else t) + self.bus_wr   # fin du paquet sur le bus : le mot arrive à la carte
                self._engine(self.arrive)                         # le moteur avance jusque-là (ses effets viennent avant ceux de ce paquet)
                self._card_write(a, self._wire(v))
            else:
                self._engine(self.now)                            # le moteur a avancé jusque-là avant qu'on lise
                d = self._card_read(a)
            ack = not self.mute
        if wr:
            q = self._fifo
            done = max(t, q[-1] if q else t) + (self.bus_wr if ack else self.gtimeout)
            q.append(done)                                        # le bus envoie les paquets l'un après l'autre
            if not ack:
                self._dead_until = done                           # délai dépassé : la FIFO est vidée à ce moment (§5.2)
        else:
            win = self.etape >= 3 and 0xE000 <= a < 0xF000
            cpu.cycles += (self.rd_wait + (self.win_rd_wait if win else 0)) if ack else self.gtimeout
        if not ack:
            self.timeout = 1                                      # écriture perdue, lecture = 0x0000 (§5.2)
            return 0
        return self._wire(d)

    # =================================================================================================================
    #  2. Les fils du bus : un fil AD[n] collé touche le bit n des deux octets de chaque mot (adresse et donnée, aller et retour)
    # =================================================================================================================
    def _wire(self, w):
        for n, level in self.ad_stuck.items():
            m = (1 << n) | (1 << (n + 8))
            w = (w | m) if level else (w & ~m)
        return w & MASK

    # =================================================================================================================
    #  3. La carte : décodage des adresses reçues (§5.3)
    # =================================================================================================================
    def _card_write(self, a, v):
        if 0x8000 <= a < 0x8C00 or 0xF010 <= a <= 0xF017:
            self.mirror_write(a, v)
        elif self.legacy and 0x8C00 <= a < 0x8D80:                # étape 8 : attributs de couleur par case
            self.n_mirror += 1
            self.attr[a - 0x8C00] = v
        elif self.legacy and a in (0xF060, 0xF061):               # étape 8 : BANK0, BANK1 (9 bits)
            self.n_mirror += 1
            self.bank[a - 0xF060] = v & 0x1FF
        elif self.legacy and 0xA000 <= a < 0xE000:                # étape 8 : fenêtre SDRAM, seulement si la banque est celle de l'image 4 bits
            bk = self.bank[(a >> 14) & 1]
            if ((bk - self.fb_bank0) & 0x1FF) < 4:
                self.n_mirror += 1
                self.win_write((bk << 13) | (a & 0x1FFF), v)
        elif 0xE000 <= a < 0xF000:
            if self.etape >= 3:
                self.win_write(self.gwin_bank * WIN_WORDS + (a - 0xE000), v)
        elif 0xF0A0 <= a <= 0xF0BF:
            self.reg_write(a - 0xF0A0, v)
        # autres adresses (et, avant l'étape 8, attributs, fenêtres 0xA000-0xDFFF et BANK0/BANK1) : écriture ignorée

    def _card_read(self, a):
        if 0xE000 <= a < 0xF000:
            return self.win_read(self.gwin_bank * WIN_WORDS + (a - 0xE000)) if self.etape >= 3 else 0
        if 0xF0A0 <= a <= 0xF0BF:
            return self.reg_read(a - 0xF0A0)
        return 0                                                  # attributs (étape 11), BANK0/BANK1, fenêtres 0xA000-0xDFFF, autres : lecture 0x0000

    def mirror_write(self, a, v):
        """Écriture miroir reçue (§5.4) : VRAM 0x8000-0x8BFF ou registres vidéo 0xF010-0xF017 (mêmes bits que la carte CPU)."""
        self.n_mirror += 1
        if a < 0x8C00:
            self.vram[a - 0x8000] = v
            return
        n = a - 0xF010
        self.vreg[n] = v & VREG_MASK[n]
        if n == 7:                                                # PAL_DATA : entrée PAL_ADDR, puis PAL_ADDR + 1
            self.pal[self.pal_addr] = v & 0x0FFF
            self.pal_addr = (self.pal_addr + 1) & 15
        elif n == 6:
            self.pal_addr = v & 15
        self.vreg[6] = self.pal_addr
        if n == 7:
            self._pal_t = tuple(self.pal)
        self._note_disp()

    # ---- balayage de la carte (§8.1) ----
    def _t(self, cycles):
        return cycles + self.vf_phase

    def _vblanks(self, cycles):
        """Nombre de débuts de blanking vertical de la carte jusqu'au cycle `cycles` (depuis la mise sous tension)."""
        t = self._t(cycles) - gfx_model.scan_times(self.fmt)[0]
        return t // FRAME_CYCLES + 1 if t >= 0 else 0

    def frame(self, cycles):
        """Compteur d'images de la carte (6 bits, + 1 au début de chaque synchro V) : son bit 5 fait clignoter le curseur."""
        t = self._t(cycles) - gfx_model.scan_times(self.fmt)[1]
        return (t // FRAME_CYCLES + 1) & 63 if t >= 0 else 0

    def in_vblank(self, cycles):
        """GFX_STAT[6] : le balayage est dans le blanking vertical (lignes 720-749 en 720p, 480-524 en 480p)."""
        return self._t(cycles) % FRAME_CYCLES >= gfx_model.scan_times(self.fmt)[0]

    # ---- registres d'affichage : recopiés au début de chaque blanking vertical (étape 4, §4.2, §8.4) ----
    def _disp_state(self):
        return (self.disp, self.base_h, self.base_l, self.disp_w, self.disp_h, tuple(self.vreg), self._pal_t)

    def _note_disp(self, t=None):
        """Un registre d'affichage vient de changer (cycle t, défaut self.now) : on le note, rangé par n° de blanking. Deux écritures
        entre deux blankings : seule la dernière compte, la recopie ne voit que l'état au début du blanking suivant."""
        if self.etape < 4:
            return
        n = self._vblanks(self.now if t is None else t)
        st = self._disp_state()
        if self.hist and self.hist[-1][0] == n:
            self.hist[-1] = (n, st)
        else:
            self.hist.append((n, st))

    def display_state(self, cycles):
        """Registres d'affichage VUS PAR LE BALAYAGE au cycle `cycles` : l'état pris au début du dernier blanking vertical
        (les écritures faites pendant ou après ce blanking ne comptent qu'à l'image suivante). Le reset du bus compte tout de suite."""
        n = self._vblanks(cycles)
        for k, st in reversed(self.hist):
            if k < n:
                return st
        return self.hist[0][1]

    def f16_surface(self, cycles=None):
        """(base A16, largeur, hauteur, ×2) de l'image F16 vue au cycle `cycles` (état du dernier blanking)."""
        t = self.now if cycles is None else cycles
        disp, bh, bl, w, h = self.display_state(t)[:5]
        return (bh << 16) | bl, w, h, (disp >> 2) & 1

    def screen(self, cycles=None):
        """Image active de la carte au cycle `cycles` (défaut : celui du dernier paquet), rendue par gfx_model (liste de lignes
        de pixels RVB 24 bits). Étape 4 : les registres d'affichage sont ceux pris au dernier blanking vertical (double tampon) ;
        avant : pris tels quels (simplification de l'étape 2)."""
        t = self.now if cycles is None else cycles
        self._engine(t)
        if self.etape >= 4:
            disp, bh, bl, w, h, vreg, pal = self.display_state(t)
            img = (self.sdram_read, (bh << 16) | bl, w, h)
            kw = {}
            if self.legacy:                                       # étape 8 : attributs en direct, image 4 bits n° FB_SHOW (du dernier blanking)
                fb4 = None
                if disp & 3 == 0 and vreg[2] & 5 == 5 and not self.mire_force:
                    fb4 = self.sdram_read((self.fb_bank0 + 2 * (vreg[5] & 1)) << 13, 9216)
                kw = dict(attr=list(self.attr), fb4=fb4)
            return gfx_model.screen(self.fmt, disp, list(vreg), self.vram, list(pal), self.frame(t), self.font,
                                    mire_force=self.mire_force, img=img, **kw)
        return gfx_model.screen(self.fmt, self.disp, self.vreg, self.vram, self.pal, self.frame(t), self.font,
                                mire_force=self.mire_force)

    def save_png(self, path, cycles=None):
        """L'écran de la carte dans un fichier PNG (pour le regarder)."""
        gfx_model.write_png(path, self.screen(cycles))

    def next_vblank(self, cycles):
        """Premier cycle ≥ `cycles` où commence un blanking vertical de la carte (pour avancer le temps dans un test)."""
        b = gfx_model.scan_times(self.fmt)[0]
        t = self._t(cycles)
        k = max((t - b + FRAME_CYCLES - 1) // FRAME_CYCLES, 0)
        return k * FRAME_CYCLES + b - self.vf_phase

    # ---- registres de la carte (§6.2) ----
    def stat(self):
        """GFX_STAT : [0] carte prête, [5] 720p, [6] blanking vertical (étape 2), [4] SDRAM prête, [8] auto-test fini,
        [9] erreur d'auto-test (étape 3), [3] échange en attente (étape 4 : écriture de DISP_BASE ; étape 5 : SWAP), [1] moteur occupé,
        [2] FIFO de commandes vide et [10] mot de commande perdu (étape 5). Les autres bits restent à 0 jusqu'aux étapes qui les
        fabriquent, comme sur la vraie carte."""
        self._engine(self.now)
        v = 1 | (int(self.p720) << 5)
        if self.etape >= 2 and self.in_vblank(self.now):
            v |= 1 << 6
        if self.etape >= 3:
            if self.now >= self.st_end:
                v |= (1 << 8) | ((1 << 9) if self.st_err else (1 << 4))
            elif self.st_err and self.now >= (self.st_start + self.st_end) // 2:
                v |= 1 << 9                                       # erreur collante : vue dès la passe de relecture (2e moitié)
        if self.etape >= 4 and self.swap_t is not None and self._vblanks(self.swap_t) == self._vblanks(self.now):
            v |= 1 << 3                                           # échange (DISP_BASE écrit) pas encore pris : attend le blanking
        if self.etape >= 5:
            v |= (int(self.busy()) << 1) | (int(not self.cmds) << 2) | (self.lost_flag << 10)
        if self.etape >= 10:
            v |= 1 << 12                                          # étape 10 : la carte connaît LINE_V (rapport 04 §2) ; 0 sur les cartes plus anciennes (le bit 11 est late_flag : jamais à 1 ici)
        if self.legacy and self.fb_shown() == self.vreg[5] & 1:
            v |= 1 << 7                                           # étape 8 : image 4 bits affichée = demandée
        return v

    def fb_shown(self, cycles=None):
        """Image 4 bits « affichée » par la carte (étape 8) : FB_SHOW pris au dernier blanking vertical de la carte avant `cycles`
        (défaut : le dernier paquet) = la photo `show_l` de im1gfx_fetch4, prise à chaque blanking (même hors mode image 4 bits)."""
        return self.display_state(self.now if cycles is None else cycles)[5][5] & 1

    def free(self):
        """GFX_FREE : places libres dans la FIFO de commandes (0 … 1 024). La FIFO n'arrive qu'à l'étape 5 : avant, 0."""
        self._engine(self.now)
        return CMD_DEPTH - len(self.cmds) if self.etape >= 5 else 0

    def vframe(self):
        """GFX_VFRAME : + 1 au début de chaque blanking vertical de la carte (60 par seconde), compté depuis le reset du bus,
        non calé sur VID_FRAME de la carte CPU. Le balayage arrive à l'étape 2 : avant, 0."""
        if self.etape < 2:
            return 0
        return (self._vblanks(self.now) - self.vf_base) & MASK

    def reg_read(self, r):
        if r == R_ID:
            return GFX_ID
        if r == R_STAT:
            return self.stat()
        if r == R_FREE:
            return self.free()
        if r == R_VFRAME:
            return self.vframe()
        if r == R_TEST:
            return self.test
        if r == R_CNT:
            return self.cnt
        if r == R_ERR:
            return self.err
        if r == R_GWIN:
            return self.gwin_bank
        if r == R_DISP:
            return self.disp
        if r == R_BASE_H:
            return self.base_h
        if r == R_BASE_L:
            return self.base_l
        if r == R_W:
            return self.disp_w
        if r == R_H:
            return self.disp_h
        if r == R_SDCAL:
            return self.sdcal
        if r == R_LEDS:
            return self.leds_reg
        if r in (R_REJ, R_PIX, R_CERR, R_LOST):                   # compteurs remis à 0 par la lecture
            name = {R_REJ: 'rej', R_PIX: 'pix', R_CERR: 'cerr', R_LOST: 'lost'}[r]
            v = getattr(self, name)
            setattr(self, name, 0)
            if r == R_LOST:
                self.lost_flag = 0                                # GFX_STAT[10] retombe à la lecture de GFX_LOST
            return v & MASK
        return 0                                                  # GFX_CMD (écriture seule), réservés 0xF0B4-0xF0BF

    def reg_write(self, r, v):
        if r == R_CMD:
            self.cmd_push(v)
        elif r == R_TEST:
            self.test = v
        elif r == R_GWIN:
            self.gwin_bank = v & 0x3FF
        elif r == R_DISP:
            self.disp = v & 0xF
            self._note_disp()
        elif r == R_BASE_H:
            self.base_h = v & 0x3F
            self.swap_t = self.now
            self._note_disp()
        elif r == R_BASE_L:
            self.base_l = v & 0xFFFE                              # bases paires
            self.swap_t = self.now
            self._note_disp()
        elif r == R_W:
            self.disp_w = v
            self._note_disp()
        elif r == R_H:
            self.disp_h = v
            self._note_disp()
        elif r == R_SDCAL:
            self.sdcal = v & 7
            if v & 0x8000:
                self.selftest()
        elif r == R_LEDS:
            self.leds_reg = v & 0x7F
        # registres en lecture seule et réservés : écriture ignorée

    def leds(self, cycles=None):
        """Les 6 LEDs de la carte (1 = allumée, §8.5) : GFX_LEDS[5:0] si GFX_LEDS[6] = 1, sinon les LEDs d'état."""
        if self.leds_reg & 0x40:
            return self.leds_reg & 0x3F
        t = self.now if cycles is None else cycles
        blink = (t // 12_600_000) & 1                             # quartz vivant : ≈ 1 Hz
        act = self.last_act is not None and t - self.last_act < 1_260_000   # activité allongée à ≈ 50 ms
        st = self.etape >= 3 and t >= self.st_end and not self.st_err
        return blink | 0b10110 | (int(st) << 3) | (int(act) << 5)  # PLL vidéo, PLL du cœur, bus actif ; LED 3 = auto-test réussi

    # ---- FIFO de commandes et moteur (§10, étape 5) ----
    def cmd_push(self, w):
        """Mot écrit dans GFX_CMD (il arrive à la carte au cycle self.arrive). Avant l'étape 5 : accepté et ignoré (gardé dans
        cmd_log pour les tests). À partir de l'étape 5 : FIFO de 1 024 mots ; FIFO pleine → mot PERDU, GFX_LOST + 1,
        GFX_STAT[10] = 1 (§10.1) ; la FIFO ne se vide que par l'exécution des commandes (voir _engine)."""
        self.cmd_log.append(w)
        if self.etape < 5:
            return
        self._engine(self.arrive)
        if len(self.cmds) >= CMD_DEPTH:
            self.lost = (self.lost + 1) & MASK
            self.lost_flag = 1
            return
        self.cmds.append((self.arrive, w & MASK))
        self.fifo_max = max(self.fifo_max, len(self.cmds))
        self._engine(self.arrive)

    def busy(self):
        """GFX_STAT[1] : une commande est en cours (ou des mots attendent dans la FIFO)."""
        return bool(self.cmds) or self.cur_end > self.now

    def _engine(self, now):
        """Fait avancer le moteur jusqu'au cycle CPU `now` : lance, dans l'ordre, chaque commande dont tous les mots sont arrivés
        et qui peut démarrer (moteur libre) avant `now`."""
        if self.etape < 5 or not self.moteur_actif:
            return
        q = self.cmds
        while q:
            n = longueurs_etape(self.etape).get(q[0][1] >> 8, 1)    # code inconnu : en-tête seul (§10.1)
            if len(q) < n:
                break                                             # les mots suivants ne sont pas arrivés
            start = max(self.eng_t, q[n - 1][0])
            if start > now:
                break
            self._run(start, [q.popleft()[1] for _ in range(n)])

    def _run(self, start, words):
        """Exécute UNE commande complète qui démarre au cycle CPU `start` (ses mots quittent la FIFO à cet instant)."""
        m = self.model
        code, p = words[0] >> 8, words[0] & 0xFF
        c0, x0, r0 = m.compteurs['cerr'], m.compteurs['pix'], m.compteurs.get('rej', 0)
        a0 = dict(m.acces)
        cache_ok = True
        if code == 0x14 and self.etape >= 7 and len(words) >= 2:  # TRI : les 3 entrées du cache sont-elles utilisables ? (avant l'exécution)
            cache_ok = all(m.cache[i][4] == 0 for i in (p, words[1] >> 8, words[1] & 0xFF))
        m.execute(words)
        self.cerr = (self.cerr + m.compteurs['cerr'] - c0) & MASK
        self.rej = (self.rej + m.compteurs.get('rej', 0) - r0) & MASK        # GFX_REJ (étape 6)
        tot = self._pixfrac + m.compteurs['pix'] - x0
        self.pix = (self.pix + (tot >> 8)) & MASK                 # GFX_PIX = pixels écrits ÷ 256
        self._pixfrac = tot & 255
        da = {k: m.acces[k] - a0[k] for k in a0}
        core = COST_CMD + len(words) + da['rafales'] * COST_BURST + da['mots'] * COST_PIXEL
        if da['pas']:
            core += da['pas'] * COST_LINE_STEP + (m.compteurs['pix'] - x0) * COST_LINE_WRITE
        if self.etape >= 7:                                       # géométrie (étape 7)
            if 0x11 <= code <= 0x14:
                core += (COST_GEO_WORD - 1) * len(words)          # les mots passent un par un par l'interpréteur
            core += da.get('vtx', 0) * COST_VTX + da.get('vtx_court', 0) * COST_VTX_NEAR
            if code == 0x14:
                core += COST_TRI_EMIT if cache_ok else COST_TRI_CACHE
        if self.etape >= 10:                                      # LINE_V : le trait est celui de LINE (pas et pixels déjà comptés ci-dessus)
            core += da.get('lv', 0) * COST_LV_LINE + da.get('lv_court', 0) * COST_LV_REJ
            if code == gfx_model.C_LINE_V and len(words) >= 2:
                core += COST_LV_CMD
                i1, i2 = words[1] >> 8, words[1] & 0xFF
                if i2 != i1 and (m.cache[p][4] != gfx_model.FLAG_OK or m.cache[i1][4] != gfx_model.FLAG_OK):
                    core += COST_LV_REJ1                          # LINE_V ne change pas le cache : ses drapeaux sont ceux d'avant la commande
        if da.get('tex'):                                         # LOAD_TEX (étape 9) : COST_CMD + 3 mots déjà comptés
            core += COST_TEX_LOAD + da['tex'] * COST_TEX_TEXEL
        core += da.get('tri_tex', 0) * COST_TEX_SETUP             # TRI_TEX dessiné (étape 9) : setup plus long
        if da.get('trav'):                                        # triangle transparent (étape 9e) : lecture de la couleur de la cible
            core += da['trav'] * COST_TRANSP_TRAV + da['boite'] * COST_TRANSP_BOX
        if code == 0x05 and (p & 2) and self.etape >= 9:         # BLIT p[1] (étape 9e) : 1 rafale de destination sur 3 (source, destination, écriture)
            core += da['rafales'] / 3 * COST_BLIT_TRANSP_BURST
        if da.get('tri') or da.get('tri_court'):                  # TRI_2D (étape 6) et TRI (étape 7)
            core += da['tri'] * COST_TRI_SETUP + da['boite'] * COST_TRI_PIXEL
            if cache_ok:                                          # un TRI rejeté par le cache ne passe pas par le triangle
                core += da['tri_court'] * COST_TRI_REJ
        end = start + core / CORE_PER_CPU
        if code == 0x07:                                          # SWAP : DISP_BASE_H/L (prise au blanking vertical)
            base, attend = m.swaps[-1]
            self.base_h, self.base_l = base >> 16, base & 0xFFFF
            self.swap_t = end if self.swap_t is None else max(self.swap_t, end)
            self._note_disp(end)
            t_dec = end
            if attend:
                end = self.next_vblank(int(end) + 1)              # le moteur attend l'échange
            self.swap_log.append((base, attend, t_dec, end))
        elif code == 0x08:                                        # WAIT_VBL
            end = self.next_vblank(int(end) + 1)
        self.eng_t = self.cur_end = end

    def settle(self):
        """(tests) Fait finir toutes les commandes en attente, quel que soit le temps qu'elles prennent ; rend le cycle de la fin."""
        self._engine(float('inf'))
        return self.eng_t

    def selftest(self):
        """GFX_SDCAL[15] : relance l'auto-test (gfx/sdram_gfx.v) : GFX_STAT[8] retombe, le motif (inversé par rapport au
        précédent) remplit la SDRAM ; fini au bout de selftest_cycles ; erreur si le réglage de capture ou la SDRAM est faux."""
        self.selftests += 1
        self.st_inv ^= 1
        self.sd_pages.clear()
        self.st_start = self.now
        self.st_end = self.now + self.selftest_cycles
        self.st_err = self._selftest_fails()

    def local_reset(self, cycles=0):
        """Reset LOCAL (mise sous tension, S1 de la carte graphique, §4.3) : GFX_SDCAL = SDCAL_INIT, auto-test (motif non
        inversé), puis reset du bus."""
        self.sdcal = self.sdcal_init
        self.st_inv = 0
        self.sd_pages.clear()
        self.st_start = cycles
        self.st_end = cycles + self.selftest_cycles
        self.st_err = self._selftest_fails()
        self.reset(cycles)

    # ---- SDRAM de la carte (§7.1) : adresses de mots de 16 bits sur 22 bits (A16) ----
    def _capture_shift(self):
        """Décalage (en mots de 32 bits) d'une lecture avec le réglage de capture actuel. Instants d'échantillonnage dans
        l'ordre : montant/rd_extra 0, descendant/0, montant/1, … (une demi-période de clk_core de l'un au suivant), numéro
        o = 2 × rd_extra + front. Les réglages bon … bon + sdcal_larg − 1 lisent juste ; un réglage plus tôt prend le mot
        précédent (−1 par période d'avance), plus tard le suivant (+1 par période) [À VÉRIFIER : choix du modèle ; sur la
        carte une capture ratée peut aussi rendre des bits mélangés]."""
        if self.sdcal_bon is None:
            return 0
        o = 2 * (self.sdcal & 3) + (self.sdcal >> 2 & 1)
        g = 2 * (self.sdcal_bon & 3) + (self.sdcal_bon >> 2 & 1)
        h = g + max(self.sdcal_larg, 1) - 1
        if o > h:
            return (o - h + 1) // 2
        return -((g - o + 1) // 2) if o < g else 0

    def _selftest_fails(self):
        return self._capture_shift() != 0 or bool(self.sd_dq_stuck) or self.sd_alias != 0

    def _dq(self, a22, v):
        """Fils DQ collés : le mot A16 pair passe par DQ0-15, le mot impair par DQ16-31."""
        for n, level in self.sd_dq_stuck.items():
            if (n >> 4) == (a22 & 1):
                m = 1 << (n & 15)
                v = (v | m) if level else (v & ~m)
        return v & MASK

    def _page(self, pg):
        p = self.sd_pages.get(pg)
        if p is None:                                         # contenu laissé par l'auto-test : dernier mot écrit à
            base = (pg << 12) | self.sd_alias                 # cette place = l'adresse la plus haute qui y tombe
            p = array('H', [self._dq(base | i, motif16(base | i, self.st_inv)) for i in range(WIN_WORDS)])
            self.sd_pages[pg] = p
        return p

    def sdram_get(self, a22):
        """Mot de la puce à l'adresse A16 (après le repliement des adresses ; sans la capture) : pour les tests."""
        a = a22 & (SDRAM_WORDS - 1) & ~self.sd_alias
        return self._page(a >> 12)[a & 0xFFF]

    def sdram_set(self, a22, v):
        a = a22 & (SDRAM_WORDS - 1) & ~self.sd_alias
        self._page(a >> 12)[a & 0xFFF] = v & MASK

    def sdram_read(self, a22, n):
        """n mots consécutifs de la puce à partir de A16 = a22 (le balayage de l'affichage les lit ; retour à 0 après 0x3FFFFF)."""
        out = []
        a = a22 & (SDRAM_WORDS - 1)
        while n > 0:
            ap = a & ~self.sd_alias
            page = self._page(ap >> 12)
            off = ap & 0xFFF
            k = min(n, WIN_WORDS - off, SDRAM_WORDS - a)
            if self.sd_alias:
                out.extend(self.sdram_get(a + i) for i in range(k))
            else:
                out.extend(page[off:off + k])
            a = (a + k) & (SDRAM_WORDS - 1)
            n -= k
        return out

    def win_write(self, a22, v):
        self.sdram_set(a22, self._dq(a22, v))

    def win_read(self, a22):
        a = (a22 + 2 * self._capture_shift()) & (SDRAM_WORDS - 1)
        return self._dq(a, self.sdram_get(a))

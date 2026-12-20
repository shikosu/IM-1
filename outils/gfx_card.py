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
Le paramètre `etape` dit jusqu'où le RTL est arrivé : ce qui n'existe pas encore sur la vraie carte lit 0 (§6.2, §12.2).

Trois parties, comme le matériel :
  1. le PONT de la carte CPU (im1r_gbridge, §5.2, §5.5, §12.1) : quelles écritures du CPU partent vers la carte
     (registres 0xF0A0-0xF0BF = GFX_MASK ; miroir = GFX_MIRROR[0] : VRAM 0x8000-0x8BFF + registres vidéo 0xF010-0xF017 ;
     fenêtre 0xE000-0xEFFF = GFX_WIN, option `win`), écritures POSTÉES dans une FIFO de 8, lectures bloquantes et ordonnées,
     délai maximum GTIMEOUT = 1 023 cycles (au-delà : écriture perdue, lecture 0x0000, LINK_STAT[3] = 1 et la FIFO des
     écritures postées est VIDÉE), carte absente, et le COÛT en cycles du CPU ;
  2. les FILS du bus (8 bits multiplexés, 2 octets d'adresse) : défauts injectables ;
  3. la CARTE : décodage des adresses (§5.3), registres (§6.2), VRAM et registres vidéo miroir (§6.1), balayage et écran (§8),
     fenêtre sur sa SDRAM de 4 M mots (§7.1, étape 3), FIFO de commandes (§10 ; le moteur viendra aux étapes 5-7).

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
    cpu.gfx = GfxCard(etape=5)              # FIFO de commandes (GFX_FREE, GFX_LOST, GFX_STAT[2] et [10])
    img = cpu.gfx.screen(cpu.cycles)        # image active de la carte (liste de lignes de pixels RVB 24 bits)
"""
import os
import sys
from array import array
from collections import deque

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gfx_model
from gfx_model import CGA12, FRAME_CYCLES

MASK = 0xFFFF
GFX_ID = 0x6F01                 # « 6F » ≈ GF, version 01 (§6.2)
SDRAM_WORDS = 1 << 22           # 4 M mots de 16 bits (§7.1)
WIN_WORDS = 0x1000              # fenêtre 0xE000-0xEFFF : 4 096 mots, page GWIN_BANK
CMD_DEPTH = 1024                # FIFO de commandes (§10.1)
CPU_HZ = 25_200_000
SELFTEST_MS = 58.0              # auto-test de toute la SDRAM : ≈ 4,3 M cycles de clk_core ≈ 58 ms (gfx/sdram_gfx.v)
WIN_RD_WAIT = 7                 # attente SDRAM d'une lecture de fenêtre, en cycles du CPU (≈ 20 cycles de clk_core)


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


class GfxCard:
    def __init__(self, present=True, p720=True, win=None, mirror=1, ad_stuck=None, bad_every=0, mute=False,
                 rd_wait=12, bus_wr=12, fifo_d=8, gtimeout=1023, rd_absent=1, sdcal_init=0b100, sdcal_bon=0b000,
                 sdcal_larg=2, sd_dq_stuck=None, sd_alias=0, selftest_ms=SELFTEST_MS, win_rd_wait=WIN_RD_WAIT,
                 vf_phase=0, log=False, etape=2, font=None):
        # ---- paramètres ----
        self.etape = etape              # étape du plan (§14) atteinte par le RTL : ce qui n'existe pas encore lit 0
        self.present = present          # False = carte absente (RDY_N_GFX = 1, tirage vers le haut)
        self.p720 = p720                # bitstream 720p (True) ou 480p (False) : GFX_STAT[5], DISP_H au reset, écran
        self.fmt = '720' if p720 else '480'
        self.win = (etape >= 3) if win is None else win   # GFX_WIN : 0xE000-0xEFFF va vers la carte (1 à partir de l'étape 3)
        self.mirror = mirror            # GFX_MIRROR : [0] VRAM + 0xF010-0xF017 ; [1] attributs et [2] fenêtres SDRAM (étape 8)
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
        self.mire_force = False         # True = bus en reset ou bus_clk arrêtée : la carte montre sa mire (§4.3)
        self.model = None               # moteur 2D/3D (outils/gfx_model.py, étapes 5-7) : None = commandes seulement mémorisées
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
        self.cmds = deque()             # FIFO de commandes (§10.1)
        self.vreg = [0, 0, 0, 0x0F, 0, 0, 0, 0]     # 0xF010-0xF017 au reset, comme la carte CPU (VID_COLORS = 0x0F)
        self.pal = list(CGA12)          # palette programmable : 16 entrées de 12 bits ; au départ la palette CGA
        self.pal_addr = 0
        self.vf_base = self._vblanks(cycles)   # GFX_VFRAME = débuts de blanking vertical depuis le reset du bus
        self.swap_t = None
        self._pal_t = tuple(self.pal)
        self.hist.append((-1, self._disp_state()))   # le reset du bus remet les registres d'affichage tout de suite
        # (étape 5) moteur : état 0x0003, KEY = 0, matrice identité, cx = cy = 0, f = 256, K = 256, NEAR = 1 (§6.2)

    # =================================================================================================================
    #  1. Le pont de la carte CPU : appelé par les crochets de IM1 (im1emu.py)
    # =================================================================================================================
    def sends(self, a):
        """Vrai si le pont envoie une écriture du CPU à l'adresse a vers la carte graphique (§5.3, §5.5)."""
        if 0xF0A0 <= a <= 0xF0BF:
            return True                                           # GFX_MASK = 0x0C00 : 0xF0Ax, 0xF0Bx
        if self.mirror & 1 and (0x8000 <= a < 0x8C00 or 0xF010 <= a <= 0xF017):
            return True                                           # miroir : VRAM (sans les attributs) et registres vidéo
        return self.win and 0xE000 <= a < 0xF000                  # fenêtre sur la SDRAM de la carte

    def write(self, a, v, cpu):
        """Crochet de IM1.write : toute écriture du CPU à partir de 0x8000, APRÈS l'écriture locale (miroir = en plus)."""
        if not self.sends(a) or not self.present:                 # carte absente : écriture jetée sans attente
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
                self._card_write(a, self._wire(v))
            else:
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
        elif 0xE000 <= a < 0xF000:
            if self.etape >= 3:
                self.win_write(self.gwin_bank * WIN_WORDS + (a - 0xE000), v)
        elif 0xF0A0 <= a <= 0xF0BF:
            self.reg_write(a - 0xF0A0, v)
        # attributs 0x8C00-0x8D7F, fenêtres 0xA000-0xDFFF, BANK0/BANK1 (étape 8) ; autres adresses : écriture ignorée

    def _card_read(self, a):
        if 0xE000 <= a < 0xF000:
            return self.win_read(self.gwin_bank * WIN_WORDS + (a - 0xE000)) if self.etape >= 3 else 0
        if 0xF0A0 <= a <= 0xF0BF:
            return self.reg_read(a - 0xF0A0)
        return 0                                                  # attributs (étape 11) ; autres adresses : lecture 0x0000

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

    def _note_disp(self):
        """Un registre d'affichage vient de changer (cycle self.now) : on le note, rangé par n° de blanking. Deux écritures
        entre deux blankings : seule la dernière compte, la recopie ne voit que l'état au début du blanking suivant."""
        if self.etape < 4:
            return
        n = self._vblanks(self.now)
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
        if self.etape >= 4:
            disp, bh, bl, w, h, vreg, pal = self.display_state(t)
            img = (self.sdram_read, (bh << 16) | bl, w, h)
            return gfx_model.screen(self.fmt, disp, list(vreg), self.vram, list(pal), self.frame(t), self.font,
                                    mire_force=self.mire_force, img=img)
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
        [9] erreur d'auto-test (étape 3), [2] FIFO de commandes vide et [10] mot de commande perdu (étape 5). Les autres
        bits restent à 0 jusqu'aux étapes qui les fabriquent, comme sur la vraie carte."""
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
            v |= (int(not self.cmds) << 2) | (self.lost_flag << 10)
        return v

    def free(self):
        """GFX_FREE : places libres dans la FIFO de commandes (0 … 1 024). La FIFO n'arrive qu'à l'étape 5 : avant, 0."""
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

    # ---- FIFO de commandes (§10 ; étapes 5-7) ----
    def cmd_push(self, w):
        """Mot écrit dans GFX_CMD. Avant l'étape 5 : accepté et ignoré (gardé dans cmd_log pour les tests). À partir de
        l'étape 5 : FIFO de 1 024 mots ; FIFO pleine → mot PERDU, GFX_LOST + 1, GFX_STAT[10] = 1 (§10.1). Sans modèle,
        la FIFO est vidée aussitôt."""
        self.cmd_log.append(w)
        if self.etape < 5:
            return
        if len(self.cmds) >= CMD_DEPTH:
            self.lost = (self.lost + 1) & MASK
            self.lost_flag = 1
            return
        self.cmds.append(w)
        if self.model is None:
            self.cmds.clear()
        # (étape 5) self.model consommera self.cmds au rythme du moteur ; GFX_CERR, GFX_REJ, GFX_PIX viendront de lui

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

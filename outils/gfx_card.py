#!/usr/bin/env python3
"""gfx_card.py : la carte graphique d'IM-1 (3e Tang Nano 20K, rapport 16) telle que le CPU la voit, pour l'émulateur
(outils/im1emu.py). Ce n'est PAS la référence : le RTL de la carte et ses bancs restent juges.

Étape 1 (la liaison) : registres du §6.2, compteurs de la liaison, VRAM et registres vidéo reçus par le miroir (mémorisés,
pas encore affichés), défauts injectables. Les étapes suivantes viendront se brancher aux endroits marqués « (étape n) ».

Trois parties, comme le matériel :
  1. le PONT de la carte CPU (im1r_gbridge, §5.2, §5.5, §12.1) : quelles écritures du CPU partent vers la carte
     (registres 0xF0A0-0xF0BF = GFX_MASK ; miroir = GFX_MIRROR[0] : VRAM 0x8000-0x8BFF + registres vidéo 0xF010-0xF017 ;
     fenêtre 0xE000-0xEFFF = GFX_WIN, option `win`), écritures POSTÉES dans une FIFO de 8, lectures bloquantes et ordonnées,
     délai maximum GTIMEOUT, carte absente, LINK_STAT[2] et [3], et le COÛT en cycles du CPU ;
  2. les FILS du bus (8 bits multiplexés, 2 octets d'adresse) : défauts injectables ;
  3. la CARTE : décodage des adresses (§5.3), registres (§6.2), VRAM et registres vidéo miroir (§6.1), fenêtre sur sa SDRAM
     de 4 M mots (§7.1), FIFO de commandes (§10 ; le rendu sera fait par un modèle séparé, outils/gfx_model.py, étapes 5-7).

Coût en cycles du CPU (rapport 16 §5.2) : une LECTURE vers la carte coûte 5 + 12 cycles (le LW de l'émulateur en compte déjà 5 :
on ajoute `rd_wait` = 12), après la sortie de toutes les écritures déjà postées ; une ÉCRITURE coûte 3 cycles (le SW de
l'émulateur) tant que la FIFO de 8 du pont n'est pas pleine ; chaque écriture occupe le bus `bus_wr` = 12 cycles.
Le partage du bus avec la carte E/S n'est pas compté (l'émulateur ne compte pas non plus les accès à la carte E/S).

Utilisation :
    from gfx_card import GfxCard
    cpu.gfx = GfxCard()                     # carte présente, bitstream 720p
    cpu.gfx = GfxCard(present=False)        # carte absente (RDY_N_GFX = 1) : tout lit 0, écritures jetées
    cpu.gfx = GfxCard(ad_stuck={5: 1})      # défaut : fil AD[5] collé à 1 (touche les bits 5 et 13, adresses ET données)
    cpu.gfx = GfxCard(bad_every=50)         # défaut : un paquet sur 50 arrive mal formé (GFX_ERR + 1, pas d'ACK)
    cpu.gfx = GfxCard(mute=True)            # défaut : carte prête mais qui ne répond jamais (fil ACK coupé)
    cpu.gfx = GfxCard(etape=5)              # registres des étapes suivantes (GFX_FREE = 1 024, GFX_VFRAME) ; défaut : étape 1
"""
import os
import sys
from array import array
from collections import deque

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from im1emu import CGA12, FRAME_CYCLES

MASK = 0xFFFF
GFX_ID = 0x6F01                 # « 6F » ≈ GF, version 01 (§6.2)
SDRAM_WORDS = 1 << 22           # 4 M mots de 16 bits (§7.1)
WIN_WORDS = 0x1000              # fenêtre 0xE000-0xEFFF : 4 096 mots, page GWIN_BANK
CMD_DEPTH = 1024                # FIFO de commandes (§10.1)

# Registres de la carte (§6.2) : numéro = adresse - 0xF0A0
R_ID, R_STAT, R_FREE, R_CMD, R_VFRAME, R_TEST, R_CNT, R_ERR = range(8)
R_GWIN, R_DISP, R_BASE_H, R_BASE_L, R_W, R_H, R_SDCAL, R_LEDS = range(8, 16)
R_REJ, R_PIX, R_CERR = 16, 17, 18

# Registres vidéo hérités reçus par le miroir (§6.1) : 0xF010 + n, masque des bits gardés
VREG_MASK = [0x0FFF, 0x0003, 0x000F, 0x00FF, 0x0000, 0x0001, 0x000F, 0x0FFF]   # 0xF014 (VID_FRAME) : lecture seule


class GfxCard:
    def __init__(self, present=True, p720=True, win=False, mirror=1, ad_stuck=None, bad_every=0, mute=False,
                 rd_wait=12, bus_wr=12, fifo_d=8, gtimeout=65535, rd_absent=1, sdcal_init=0b100, sdram_fill=0,
                 vf_phase=0, log=False, etape=1):
        # ---- paramètres ----
        self.etape = etape              # étape du plan (§14) atteinte par le RTL : ce qui n'existe pas encore sur la vraie carte lit 0
        self.present = present          # False = carte absente (RDY_N_GFX = 1, tirage vers le haut)
        self.p720 = p720                # bitstream 720p (True) ou 480p (False) : GFX_STAT[5], DISP_H au reset
        self.win = win                  # GFX_WIN : 0xE000-0xEFFF va vers la carte (à partir de l'étape 3)
        self.mirror = mirror            # GFX_MIRROR : [0] VRAM + 0xF010-0xF017 ; [1] attributs et [2] fenêtres SDRAM (étape 8)
        self.rd_wait = rd_wait          # cycles CPU AJOUTÉS à un LW vers la carte (5 + 12, §5.2)
        self.bus_wr = bus_wr            # cycles de bus d'une écriture (4 octets + ACK + silence, §5.2)
        self.fifo_d = fifo_d            # FIFO des écritures postées du pont (FIFO_D = 8)
        self.gtimeout = gtimeout        # délai maximum d'un paquet (GTIMEOUT = 65 535 cycles = 2,6 ms)
        self.rd_absent = rd_absent      # lecture vers une carte absente : 0x0000 au cycle suivant (§12.1)
        self.sdcal_init = sdcal_init    # SDCAL_INIT : front descendant, rd_extra = 0 (§9)
        self.sdram_fill = sdram_fill & MASK
        self.vf_phase = vf_phase        # décalage (en cycles CPU) du balayage de la carte : il n'est pas calé sur celui du CPU
        # ---- défauts injectables (partie 2) ----
        self.ad_stuck = dict(ad_stuck or {})   # {n : 0 ou 1} : fil AD[n] collé (bits n et n+8 de chaque mot, adresses et données)
        self.bad_every = bad_every      # > 0 : un paquet sur bad_every arrive mal formé
        self.mute = mute                # True : la carte reçoit tout mais ne répond jamais (pas d'ACK)
        # ---- pont (partie 1) ----
        self._fifo = deque()            # fins (en cycles CPU) des écritures encore dans la FIFO du pont
        self.timeout = 0                # LINK_STAT[3] : délai dépassé, collant, remis à 0 par la lecture
        self.sent = 0                   # paquets envoyés par le pont (pour les tests)
        self.log = [] if log else None  # (cycle, 'W' ou 'R', adresse, donnée) de chaque paquet, si log=True
        # ---- carte (partie 3) ----
        self.sdram = None               # SDRAM de la carte, créée au premier besoin (8 Mo)
        self.vram = [0] * 0x0C00        # VRAM miroir (BSRAM : non remise à zéro par le reset du bus)
        self.model = None               # moteur 2D/3D (outils/gfx_model.py, étapes 5-7) : None = commandes seulement mémorisées
        self.cmd_log = []               # mots reçus par GFX_CMD quand il n'y a pas de modèle
        self.selftests = 0              # auto-tests SDRAM demandés par GFX_SDCAL[15] (étape 3)
        self.now = 0                    # cycle CPU du dernier paquet (registres qui dépendent du temps)
        self.last_act = None            # cycle du dernier paquet reçu (LED 5)
        self.n_mirror = 0               # écritures miroir reçues
        self.reset()

    def reset(self):
        """Reset du bus (§4.3) : registres et compteurs de la liaison à leurs valeurs de départ (§6.2). La VRAM miroir et la SDRAM
        gardent leur contenu."""
        self.test = 0
        self.cnt = 0
        self.err = 0
        self.gwin_bank = 0
        self.disp = 0
        self.base_h = 0
        self.base_l = 0
        self.disp_w = 640
        self.disp_h = 360 if self.p720 else 480
        self.sdcal = self.sdcal_init
        self.leds_reg = 0
        self.rej = self.pix = self.cerr = 0
        self.cmds = deque()             # FIFO de commandes (§10.1)
        self.vreg = [0, 0, 0, 0x0F, 0, 0, 0, 0]     # 0xF010-0xF017 au reset, comme la carte CPU (VID_COLORS = 0x0F)
        self.pal = list(CGA12)          # palette programmable : 16 entrées de 12 bits ; au départ la palette CGA
        self.pal_addr = 0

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

    def _post(self, cpu, dur):
        """Écriture postée : une place dans la FIFO du pont ; le CPU n'attend que si elle est pleine."""
        q = self._fifo
        t = cpu.cycles
        while q and q[0] <= t:                                    # écritures déjà sorties sur le bus
            q.popleft()
        if len(q) >= self.fifo_d:                                 # FIFO pleine : le CPU attend la sortie de la plus ancienne
            t = cpu.cycles = q.popleft()
        q.append((q[-1] if q else t) + dur)                       # le bus envoie les paquets l'un après l'autre

    def _drain(self, cpu):
        """Une lecture part après toutes les écritures déjà dans la FIFO (elle voit leurs effets, §5.2)."""
        if self._fifo and self._fifo[-1] > cpu.cycles:
            cpu.cycles = self._fifo[-1]
        self._fifo.clear()

    def _packet(self, wr, a, v, cpu):
        """Un paquet sur le bus (§5.1) : la carte le reçoit (à travers les fils) ; renvoie la donnée lue, ajoute l'attente du CPU."""
        self.sent += 1
        if self.log is not None:
            self.log.append((cpu.cycles, 'W' if wr else 'R', a, v))
        a = self._wire(a)
        ack = True
        d = 0
        if self.bad_every and self.sent % self.bad_every == 0:
            self.err = (self.err + 1) & MASK                      # paquet mal formé : compté dans GFX_ERR, sans ACK (§5.1)
            ack = False
        else:
            self.now = self.last_act = cpu.cycles
            self.cnt = (self.cnt + 1) & MASK                      # GFX_CNT compte aussi le paquet qui le lit (comme LINK_CNT)
            if wr:
                self._card_write(a, self._wire(v))
            else:
                d = self._card_read(a)
            ack = not self.mute
        if wr:
            self._post(cpu, self.bus_wr if ack else self.gtimeout)
        else:
            self._drain(cpu)
            cpu.cycles += self.rd_wait if ack else self.gtimeout
        if not ack:
            self.timeout = 1                                      # délai dépassé : écriture perdue, lecture = 0x0000 (§5.2)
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
            self.sdram_set(self.gwin_bank * WIN_WORDS + (a - 0xE000), v)
        elif 0xF0A0 <= a <= 0xF0BF:
            self.reg_write(a - 0xF0A0, v)
        # attributs 0x8C00-0x8D7F, fenêtres 0xA000-0xDFFF, BANK0/BANK1 (étape 8) ; autres adresses : écriture ignorée

    def _card_read(self, a):
        if 0xE000 <= a < 0xF000:
            return self.sdram_get(self.gwin_bank * WIN_WORDS + (a - 0xE000))
        if 0xF0A0 <= a <= 0xF0BF:
            return self.reg_read(a - 0xF0A0)
        return 0                                                  # attributs (étape 11) ; autres adresses : lecture 0x0000

    def mirror_write(self, a, v):
        """Écriture miroir reçue (§5.4) : VRAM 0x8000-0x8BFF ou registres vidéo 0xF010-0xF017. Pour l'instant elle est
        seulement mémorisée ; l'affichage (texte 80×30 en 480p et 720p) viendra à l'étape 2."""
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

    # ---- registres de la carte (§6.2) ----
    def stat(self):
        """GFX_STAT : [0] carte prête, [5] 720p : 0x0021 en 720p, 0x0001 en 480p. Les autres bits (moteur, FIFO de commandes
        vide [2], SWAP, SDRAM, blanking, image 4 bits, auto-test) restent à 0 jusqu'aux étapes qui les fabriquent (2 à 8),
        comme sur la vraie carte."""
        return 1 | (int(self.p720) << 5)

    def free(self):
        """GFX_FREE : places libres dans la FIFO de commandes (0 … 1 024). La FIFO n'arrive qu'à l'étape 5 : avant, 0."""
        return CMD_DEPTH - len(self.cmds) if self.etape >= 5 else 0

    def vframe(self):
        """GFX_VFRAME : + 1 à chaque début de blanking vertical de la carte (60 par seconde, 420 000 cycles CPU en 720p comme
        en 480p), non calé sur VID_FRAME de la carte CPU. Le balayage arrive à l'étape 2 : avant, 0."""
        if self.etape < 2:
            return 0
        return ((self.now + self.vf_phase) // FRAME_CYCLES) & MASK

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
        if r in (R_REJ, R_PIX, R_CERR):                           # compteurs remis à 0 par la lecture
            name = {R_REJ: 'rej', R_PIX: 'pix', R_CERR: 'cerr'}[r]
            v = getattr(self, name)
            setattr(self, name, 0)
            return v & MASK
        return 0                                                  # GFX_CMD (écriture seule), réservés 0xF0B3-0xF0BF

    def reg_write(self, r, v):
        if r == R_CMD:
            self.cmd_push(v)
        elif r == R_TEST:
            self.test = v
        elif r == R_GWIN:
            self.gwin_bank = v & 0x3FF
        elif r == R_DISP:
            self.disp = v & 0xF
        elif r == R_BASE_H:
            self.base_h = v & 0x3F
        elif r == R_BASE_L:
            self.base_l = v & 0xFFFE                              # bases paires
        elif r == R_W:
            self.disp_w = v
        elif r == R_H:
            self.disp_h = v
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
        return blink | 0b10110 | (int(act) << 5)                  # PLL vidéo, PLL du cœur, bus actif ; LED 3 = auto-test (étape 3)

    # ---- FIFO de commandes (§10 ; étapes 5-7) ----
    def cmd_push(self, w):
        """Mot écrit dans GFX_CMD. Sans modèle, la commande est seulement gardée dans cmd_log (FIFO vidée aussitôt)."""
        self.cmds.append(w)
        if self.model is None:
            self.cmd_log.extend(self.cmds)
            self.cmds.clear()
        # (étape 5) self.model consommera self.cmds au rythme du moteur ; GFX_CERR, GFX_REJ, GFX_PIX viendront de lui

    def selftest(self):
        """GFX_SDCAL[15] : relance l'auto-test de la SDRAM, qui l'efface (étape 3). Pour l'instant : seulement compté."""
        self.selftests += 1

    # ---- SDRAM de la carte (§7.1) : adresses de mots de 16 bits sur 22 bits ----
    def _sd(self):
        if self.sdram is None:
            self.sdram = array('H', [self.sdram_fill]) * SDRAM_WORDS
        return self.sdram

    def sdram_get(self, a22):
        return self.sdram[a22 & (SDRAM_WORDS - 1)] if self.sdram is not None else self.sdram_fill

    def sdram_set(self, a22, v):
        self._sd()[a22 & (SDRAM_WORDS - 1)] = v & MASK

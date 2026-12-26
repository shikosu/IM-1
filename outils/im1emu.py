#!/usr/bin/env python3
"""im1emu.py : émulateur de l'IM-1 (ISA v1.1 : avec MUL/DIV, SDRAM par fenêtres de banques, mode graphique et son du
rapport 09) pour mettre au point le code assembleur SANS la simulation Verilog.

Pourquoi : la simulation Verilog complète avance à environ 30 000 cycles par seconde ; lire un secteur de la
carte microSD y prend plusieurs secondes. Ici, la même lecture prend quelques millisecondes.
Ce n'est PAS la référence : le matériel (im1_ref.v) et ses bancs de test restent juges. L'émulateur sert à
écrire vite ; les derniers essais se font toujours en simulation Verilog.

Contenu :
  IM1       le processeur (7 registres, drapeaux Z N C V, mémoire de 32 K mots, VRAM, entrées-sorties,
            SDRAM de 4 M mots = 8 Mo vue par deux fenêtres de 8 K mots, extension du moniteur 0x9000-0x9FFF)
  SDCard    une carte microSD SDHC en mode SPI (CMD0, 8, 55, ACMD41, 58, 17, 18, 12, 24) sur des secteurs « épars »
            (ou lus à la demande dans un fichier image : SDCard.from_image)
  Vidéo     VID_MODE ([0] graphique, [1] couleur par case, [2] image 4 bits, [3] palette programmable (0xF016 PAL_ADDR, 0xF017 PAL_DATA) ; FB_SHOW 0xF015 ; l'image est en SDRAM, banques FB_BANK0 … +3, rapport 12) / VID_COLORS / VID_FRAME (0xF012-0xF014) ; attributs 0x8C00-0x8D7F (rapport 11) ; VID_FRAME suit l'horloge comme le vrai balayage
  Son       AUD_CTRL / AUD_DATA / AUD_STAT (0xF070-0xF072) : la FIFO se vide à 15 750 Hz, comme le matériel ;
            les échantillons joués sont gardés dans IM1.audio_out (pour les tests)
  Carte     SD_WORD / SD_WLAST (0xF053 / 0xF055) : lecture par mots de 16 bits, la lecture de SD_WORD relance la suivante
  Temps     sd_timing=True : SD_STATUS reste « occupé » le temps réel d'un octet SPI (33 cycles en rapide, 513 en lent ;
            68 pour un mot SD_WORD),
            pour mesurer si un programme tient le temps réel
  Session   pilote le moniteur comme un terminal : taper une ligne, attendre l'invite « > »
  Souris    SOU_ETAT / SOU_X / SOU_Y / SOU_Z / SOU_RAP (0xF003-0xF007) et carte des touches TOUCHES (0xF008-0xF00F), bit 5 de USB_PORTS (rapport
            Irchystem 01 §1 et §3) ; se pilotent par IM1.souris(dx, dy, boutons, dz) et IM1.touche(code, enfoncee)
"""
import re
import sys
import os
from array import array

MASK = 0xFFFF


def muldiv(fn, a, b):
    """MUL/DIV de l'ISA v1.1 (rapport 08 §3.5) sur deux mots de 16 bits. fn : 0 MUL, 1 MULHU, 2 MULH,
    4 DIVU, 5 REMU, 6 DIV, 7 REM. Division par 0 : quotient FFFF, reste = dividende. Arrondi vers 0, reste du
    signe du dividende (comme en C) : Python arrondit vers -infini, donc on divise les valeurs absolues."""
    sa = a - 0x10000 if a & 0x8000 else a
    sb = b - 0x10000 if b & 0x8000 else b
    if fn == 0:
        return (a * b) & MASK
    if fn == 1:
        return ((a * b) >> 16) & MASK
    if fn == 2:
        return ((sa * sb) >> 16) & MASK
    if b == 0:
        return MASK if fn in (4, 6) else a
    if fn == 4:
        return (a // b) & MASK
    if fn == 5:
        return (a % b) & MASK
    q = abs(sa) // abs(sb)
    if (sa < 0) != (sb < 0):
        q = -q
    if fn == 6:
        return q & MASK
    return (sa - q * sb) & MASK                                   # reste = a - q*b (signe du dividende)


# ----------------------------------------------------------------------------------------------
#  La carte microSD
# ----------------------------------------------------------------------------------------------
class SDCard:
    """Carte SDHC en mode SPI. `sectors` : dict {numéro de secteur (32 bits) : bytes(512)} ; absent = zéros."""

    def __init__(self, sectors=None, ready_after=3, image=None, gap=2):
        self.sectors = dict(sectors or {})
        self.image = image             # fichier image ouvert (lecture à la demande des secteurs absents du dict)
        self.gap = gap                 # CMD18 : octets 0xFF avant chaque jeton FE (latence de la carte)
        self.stream = None             # CMD18 en cours : prochain secteur à envoyer
        self.ready_after = ready_after
        self.cs = False
        self.spi = False
        self.idle = True
        self.app = False
        self.acmd = 0
        self.cmdbuf = []
        self.out = []              # octets prêts à partir
        self.wmode = 0             # 0 rien, 1 attend le jeton FE, 2 reçoit 512 octets, 3 reçoit 2 CRC
        self.wbuf = bytearray()
        self.waddr = 0
        self.log = []              # (type, secteur) des lectures / écritures
        self.n_cmd = 0

    @classmethod
    def from_image(cls, path, offset=0, **kw):
        """Carte dont la partition (ou le disque entier si offset = 0) est le fichier image `path`, lu à la demande.
        offset : premier secteur de l'image sur la carte (les secteurs avant valent 0, sauf ceux mis dans `sectors`)."""
        c = cls(**kw)
        c.image = open(path, 'rb')
        c.image_off = offset
        c.image_n = os.path.getsize(path) // 512
        return c

    def sector(self, lba):
        lba &= 0xFFFFFFFF
        if lba in self.sectors:
            return self.sectors[lba]
        if self.image is not None and 0 <= lba - self.image_off < self.image_n:
            self.image.seek((lba - self.image_off) * 512)
            return self.image.read(512)
        return bytes(512)

    def select(self, on):
        if self.cs != on:
            self.cmdbuf = []
        self.cs = on

    def exchange(self, b):
        if not self.cs:
            return 0xFF
        if not self.out and self.stream is not None:            # CMD18 : bloc suivant
            self.out = [0xFF] * self.gap + [0xFE] + list(self.sector(self.stream)) + [0x00, 0x00]
            self.log.append(('r', self.stream))
            self.stream += 1
        r = self.out.pop(0) if self.out else 0xFF
        # réception selon l'état
        if self.wmode == 1:
            if b == 0xFE:
                self.wmode = 2
                self.wbuf = bytearray()
        elif self.wmode == 2:
            self.wbuf.append(b)
            if len(self.wbuf) == 512:
                self.wmode = 3
                self.crc = 0
        elif self.wmode == 3:
            self.crc += 1
            if self.crc == 2:
                self.wmode = 0
                self.sectors[self.waddr] = bytes(self.wbuf)
                self.log.append(('w', self.waddr))
                self.out = [0x05] + [0x00] * 40       # « données acceptées », puis occupée un moment
        else:
            if not self.cmdbuf and (b & 0xC0) != 0x40:
                return r                               # octets de remplissage 0xFF
            self.cmdbuf.append(b)
            if len(self.cmdbuf) == 6:
                self.execute(self.cmdbuf)
                self.cmdbuf = []
        return r

    def execute(self, c):
        cmd = c[0] & 0x3F
        arg = (c[1] << 24) | (c[2] << 16) | (c[3] << 8) | c[4]
        self.n_cmd += 1
        if not self.spi and cmd != 0:
            return
        o = [0xFF]                                     # NCR : un octet de délai avant la réponse
        if cmd == 0:
            self.spi = True
            self.idle = True
            o += [0x01]
        elif cmd == 8:
            o += [0x01, 0x00, 0x00, 0x01, 0xAA]
        elif cmd == 55:
            o += [0x01 if self.idle else 0x00]
        elif cmd == 41:
            if self.app:
                self.acmd += 1
                if self.acmd >= self.ready_after:
                    self.idle = False
                    o += [0x00]
                else:
                    o += [0x01]
            else:
                o += [0x05]
        elif cmd == 58:
            o += [0x00, 0xC0, 0xFF, 0x80, 0x00]
        elif cmd == 17:
            o += [0x00, 0xFF, 0xFF, 0xFE] + list(self.sector(arg)) + [0x00, 0x00]
            self.log.append(('r', arg))
        elif cmd == 18:                                # lecture de plusieurs blocs, jusqu'à CMD12
            o += [0x00]
            self.stream = arg
        elif cmd == 12:                                # arrêt : 1 octet de bourrage, R1, puis occupée un peu
            self.stream = None
            o = [0xFF, 0x00, 0x00, 0x00]
        elif cmd == 24:
            o += [0x00]
            self.wmode = 1
            self.waddr = arg
        else:
            o += [0x04]
        self.app = (cmd == 55)
        self.out = o


# ----------------------------------------------------------------------------------------------
#  Le processeur
# ----------------------------------------------------------------------------------------------
class Halt(Exception):
    pass


# SDRAM (rapport 08 §3.4) : 512 banques de 8 K mots = 4 M mots de 16 bits = 8 Mo. Le CPU en voit 2 à la fois :
#   fenêtre 0 = 0xA000-0xBFFF, banque choisie par BANK0 (0xF060) ; fenêtre 1 = 0xC000-0xDFFF, banque BANK1 (0xF061).
SDRAM_BANKS = 512
SDRAM_BANK_WORDS = 0x2000
SDRAM_WORDS = SDRAM_BANKS * SDRAM_BANK_WORDS

# ----------------------------------------------------------------------------------------------
#  Le « nouveau cœur » (rapport Irchystem 03) : durées, ISA v1.2, exécution depuis la SDRAM, caches
#  Réglé par IM1(timing=…) (ou IM1.regler_coeur) ; avec timing='actuel' (défaut) rien de tout cela n'existe : IM1.step est celui d'avant.
# ----------------------------------------------------------------------------------------------
#  Durées totales en cycles (rapport 03 §1). lw_pre : cycles avant la lecture (c'est là que les registres d'E/S voient `cycles`), lw_post : après. Les
#  attentes de la SDRAM et de la carte graphique s'ajoutent comme avant (7 par LW et 5 par SW dans une fenêtre, 12 par lecture vers la carte graphique…),
#  sauf pour la SDRAM quand les caches sont en service (voir plus bas).
#  sw_mem (correctifs 2 et 3 de la carte CPU, 22/12/2026) : cycles AJOUTÉS à un LW, LWX, SW ou SWX qui suit tout de suite un SW / SWX écrit en
#  BSRAM (RAM 0x0F00-0x7FFF, VRAM et attributs 0x8000-0x8FFF) : la BSRAM écrit un cycle après avoir reçu l'adresse, le cœur attend (im1_ref.v, sw_sw).
#  Rien si l'instruction suivante vient d'une ligne absente du cache d'instructions (le cœur attendait déjà). Peut valoir 0 (ancien cœur, ou sans correctif).
TIMINGS = {
    'actuel': dict(alu=3, lli=3, mul=3, div=20, div0=3, br=3, br_taken=3, jal=3, jalr=3, sw=3, lw_pre=3, lw_post=2, sw_mem=0),
    'nouveau': dict(alu=1, lli=1, mul=1, div=18, div0=1, br=1, br_taken=1, jal=1, jalr=1, sw=1, lw_pre=1, lw_post=2, sw_mem=1),
}
TIMINGS['nouveau_saut2'] = dict(TIMINGS['nouveau'], br_taken=2, jal=2, jalr=2)      # « 2 pour un saut pris si le timing l'impose »
TIMING_CHAMPS = ('alu', 'lli', 'mul', 'div', 'div0', 'br', 'br_taken', 'jal', 'jalr', 'sw', 'lw_pre', 'lw_post', 'sw_mem')
BSRAM_SW = (0x0F00, 0x9000)       # un SW dans [0x0F00, 0x9000) écrit une BSRAM de la carte CPU (RAM, VRAM, attributs) : voir sw_mem

# Caches (rapport 03 §3) : lignes de 8 mots, une seule place par adresse (« direct »), étiquette = adresse RÉELLE en SDRAM (banque comprise : changer
# BANK0/BANK1 ne vide rien). Instructions : 2 048 mots = 256 lignes ; données : 1 024 mots = 128 lignes. Le modèle ne garde que les étiquettes (le
# contenu vient toujours de la SDRAM, qu'aucun autre maître n'écrit) : il ne change que les DURÉES.
LIGNE_MOTS = 8
IC_LIGNES = 256
DC_LIGNES = 128
CACHE_ABSENT = 10                  # cycles de plus quand la ligne est absente (rapport 03 §2 : « une ligne de cache absente en 10 cycles environ »)
SANS_ETIQUETTE = -1                # ligne vide
EXT_BASE, EXT_WORDS = 0x9000, 0x1000        # extension du moniteur (rapport 08 §3.6) : exécutable, protégée en écriture


FRAME_CYCLES = 800 * 525           # une image (balayage complet) : 420 000 cycles = 1/60 s
VFRAME_FIRST = 800 * 480           # VID_FRAME passe à 1 à la fin de la ligne 479
CGA12 = [0x000, 0x00A, 0x0A0, 0x0AA, 0xA00, 0xA0A, 0xA50, 0xAAA, 0x555, 0x55F, 0x5F5, 0x5FF, 0xF55, 0xF5F, 0xFF5, 0xFFF]   # palette CGA en 12 bits
FB_BANK0 = 504                     # image 4 bits par pixel en SDRAM : image 0 = banques 504-505, image 1 = banques 506-507 (rapport 12)
FB_LINE0 = 800 * 94                # début de la récupération de la ligne 0 de l'image 4 bits (le choix de FB_SHOW compte à partir de là)
AUD_PERIOD = 1600                  # 25,2 MHz / 1 600 = 15 750 Hz
SD_WORD_CYCLES = 68                # SD_WORD : durée d'un échange de 16 bits en vitesse rapide (à recaler sur tb_sdword_ref)
AUD_FIRST = 8 * 50                 # le 1er échantillon est choisi ~8 périodes de BCLK après le reset


class DiskKey:
    """Une cle USB telle que la voit le CPU a travers la carte E/S : registres DSK_* 0xF080-0xF08A (rapport 15, etape 6).
    image : bytes (secteurs de 512 octets) ; latency : cycles entre la commande et la fin de la lecture (le programme doit sonder « occupe »).
    Comme la carte reelle : DSK_CMD = 1 lit le secteur DSK_LBA (tampon de 256 mots, mot k = {octet 2k, octet 2k+1}, DSK_DATA avance le pointeur),
    2 = ECRITURE du secteur DSK_LBA depuis le tampon d'emission (etape 8 : DSK_DATA en ECRITURE remplit ce tampon de 256 mots, DSK_PTR avance
    comme en lecture), autre valeur = 0x20, secteur hors de la cle = 0x21, cle absente / pas prete = 0x01. `fail` : dict LBA -> valeur de
    DSK_ERR a rendre pour une LECTURE (ex. {7: 0x0305}) ; `wfail` : idem pour une ECRITURE (ex. {7: 0x0705} = protegee) ; `present` peut etre mis
    a False en cours de route (cle debranchee). `writes` : LBA ecrits, dans l'ordre ; `image` est un bytearray modifie par les ecritures.
    Injection d'erreurs (tests, desactivee par defaut : `winj = None`) : `winj = {'n': k, 'mode': 'refuse' | 'done', 'err': 0x..., 'perm': False,
    'rdead': False}` agit sur la k-ieme commande d'ECRITURE recue (k = 0, 1, ... ; `nw` les compte) : 'refuse' = rien n'est ecrit, DSK_ERR = err ;
    'done' = le secteur EST ecrit sur le support mais l'erreur err est quand meme rendue (delai depasse, CSW perdu...). perm = True : toutes les
    ecritures suivantes (k, k+1, ...) subissent la meme chose ; rdead = True : apres l'injection, toute LECTURE rend 0x0305 (la cle ne se relit plus)."""

    def __init__(self, image, latency=3000):
        self.image = bytearray(image)
        self.size = len(self.image) // 512
        self.latency = latency
        self.present = True
        self.fail = {}
        self.wfail = {}
        self.tx = [0] * 256            # tampon d'emission (DSK_DATA en ecriture)
        self.writes = []               # LBA ecrits
        self.pending_w = False
        self.lba = 0
        self.ptr = 0
        self.err = 0
        self.buf = [0] * 256
        self.busy_until = None
        self.pending = None
        self.reads = []                # LBA lus, dans l'ordre (pour les tests)
        self.winj = None               # injection d'erreurs d'ecriture (voir plus haut)
        self.nw = 0                    # commandes d'ecriture recues
        self.rinj = None               # injection d'erreurs de lecture (voir plus haut)
        self.nr = 0                    # commandes de lecture recues
        self.rdead = False

    def _settle(self, cycles):
        if self.busy_until is not None and cycles >= self.busy_until:
            self.busy_until = None
            lba = self.pending
            if self.pending_w:
                self.pending_w = False
                k = self.nw
                self.nw += 1
                inj = self.winj
                if self.present and inj and (k == inj['n'] or (inj.get('perm') and k > inj['n'])):
                    if inj['mode'] == 'done':
                        sec = bytearray()
                        for w in self.tx:
                            sec += bytes([(w >> 8) & 0xFF, w & 0xFF])
                        self.image[lba * 512:(lba + 1) * 512] = sec
                        self.writes.append(lba)
                    self.err = inj['err']
                    if inj.get('rdead'):
                        self.rdead = True
                    return
                if not self.present:
                    self.err = 0x0002
                elif lba in self.wfail:
                    self.err = self.wfail[lba]
                else:
                    sec = bytearray()
                    for w in self.tx:
                        sec += bytes([(w >> 8) & 0xFF, w & 0xFF])
                    self.image[lba * 512:(lba + 1) * 512] = sec
                    self.writes.append(lba)
                    self.err = 0
                return
            k = self.nr
            self.nr += 1
            ri = self.rinj
            if not self.present:
                self.err = 0x0002
            elif ri and (k == ri['n'] or (ri.get('perm') and k > ri['n'])):
                self.err = ri['err']
            elif lba in self.fail:
                self.err = self.fail[lba]
            elif self.rdead:
                self.err = 0x0305
            else:
                sec = self.image[lba * 512:(lba + 1) * 512]
                self.buf = [(sec[2 * k] << 8) | sec[2 * k + 1] for k in range(256)]
                self.reads.append(lba)
                self.err = 0

    def read(self, r, cycles):
        self._settle(cycles)
        busy = self.busy_until is not None
        if r == 0x80:
            return 0x001B if self.present else 0
        if r == 0x81:
            return (int(self.present) << 3) | (int((self.err & 0xFF) != 0) << 2) | (int(busy) << 1) | int(self.present and not busy)
        if r == 0x83:
            return self.lba & 0xFFFF
        if r == 0x84:
            return (self.lba >> 16) & 0xFFFF
        if r == 0x85:
            v = self.buf[self.ptr]
            self.ptr = (self.ptr + 1) & 0xFF
            return v
        if r == 0x86:
            return self.ptr
        if r == 0x87:
            return self.size & 0xFFFF
        if r == 0x88:
            return (self.size >> 16) & 0xFFFF
        if r == 0x89:
            return self.err
        return 0

    def write(self, r, v, cycles):
        self._settle(cycles)
        if r == 0x82:
            if self.busy_until is not None:
                return
            if v == 2:
                if not self.present:
                    self.err = 0x0001
                elif self.lba >= self.size:
                    self.err = 0x0021
                else:
                    self.err = 0
                    self.pending = self.lba
                    self.pending_w = True
                    self.busy_until = cycles + self.latency
            elif v != 1:
                self.err = 0x0020
            elif v == 1:
                if not self.present:
                    self.err = 0x0001
                elif self.lba >= self.size:
                    self.err = 0x0021
                else:
                    self.err = 0
                    self.pending = self.lba
                    self.busy_until = cycles + self.latency
        elif r == 0x83:
            self.lba = (self.lba & 0xFFFF0000) | (v & 0xFFFF)
        elif r == 0x84:
            self.lba = (self.lba & 0xFFFF) | ((v & 0xFFFF) << 16)
        elif r == 0x85:
            self.tx[self.ptr] = v & 0xFFFF
            self.ptr = (self.ptr + 1) & 0xFF
        elif r == 0x86:
            self.ptr = v & 0xFF


class IM1:
    """sdram_wait : cycles d'attente AJOUTÉS à chaque LW/SW dans une fenêtre SDRAM (0 = aussi rapide que la BSRAM).
    Par défaut (None) : 7 cycles par LW et 5 par SW, soit LW = 12 cycles et SW = 8, MESURÉS en simulation de l'IM-1 complet
    avec le contrôleur (phase M5, rapport 08 : 6 à 8 cycles par lecture avec le réglage de lecture 0 de la simulation, +1 pour le
    réglage 1 de la carte ; 5 à 6 par écriture ; un rafraîchissement en cours peut ajouter quelques cycles, ignorés ici).
    Donner un entier impose la même attente aux deux (les tests s'en servent). Elle ne change jamais les résultats, seulement la durée.
    sdram_fill : valeur dont la SDRAM est remplie au départ. La vraie puce contient n'importe quoi à la mise sous tension :
    un programme qui compte sur des zéros marche ici avec 0 (défaut) mais pas sur la carte ; essaie 0xA5A5 pour le débusquer."""

    def __init__(self, card=None, clk_hz=25200000, sdram_wait=None, sdram_fill=0, sd_timing=False, timing=None, isa12=None, cache=None, exec_sdram=None,
                 cache_miss=None):
        self.mem = [0] * 0x8000
        self.vram = [0] * 0x0C00
        self.fb_bank0 = FB_BANK0   # image 4 bits par pixel (rapport 12) : SDRAM, image 0 = banques FB_BANK0, +1 ; image 1 = +2, +3
        self.fb_show = 0           # FB_SHOW (0xF015 bit 0) : image demandée
        self.fb_log = [(0, 0)]     # (cycle d'écriture, valeur) : l'image affichée change au début de l'image suivante
        self.attr = [0] * 384      # attributs de couleur par case 8x8 (0x8C00-0x8D7F, rapport 11) : octet haut = case de gauche
        self.r = [0] * 8
        self.pc = 0
        self.Z = self.N = self.C = self.V = 0
        self.cycles = 0
        self.instr = 0
        self.halted = False
        self.clk_hz = clk_hz
        self.uart_rx = []
        self.kbd = []              # événements du clavier USB (valeurs 16 bits) en attente
        self.uart_tx = bytearray()
        self.uart_byte_cycles = 0   # > 0 : l'émetteur est occupé ce nombre de cycles après chaque octet (115 200 bauds : 2190)
        self.uart_busy_until = 0
        self.cursor = 0
        self.cursor_ctrl = 0
        self.leds = 0
        self.key = None            # DiskKey : cle USB sur la carte E/S (registres 0xF080-0xF08A), None = pas de carte E/S
        self.gfx = None            # GfxCard (outils/gfx_card.py) : carte graphique (rapport 16) ; None = IM-1 sans carte graphique, comme avant
        self.sd_cs = 0
        self.sd_fast = 0
        self.sd_rx = 0xFF
        self.card = card
        self.sdram = None          # créée à la première écriture (8 Mo) : la plupart des tests n'y touchent jamais
        self.sdram_fill = sdram_fill & MASK
        self.sdram_wait = sdram_wait
        self.sdram_wait_r = 7 if sdram_wait is None else sdram_wait     # cycles de plus par LW dans une fenêtre
        self.sdram_wait_w = 5 if sdram_wait is None else sdram_wait     # cycles de plus par SW dans une fenêtre
        self.bank = [0, 1]         # BANK0, BANK1 (9 bits) ; valeurs au reset : 0 et 1
        self.ext = [0] * EXT_WORDS
        self.history = []
        self.watch = {}            # adresse -> fonction(valeur) appelée à chaque écriture (mise au point)
        self.sd_timing = sd_timing
        self.sd_busy_until = 0
        self.sd_word = 0xFFFF      # SD_WORD / SD_WLAST (lecture par mots, rapport 09)
        # vidéo (rapport 09)
        self.gfx_mode = 0
        self.gfx_attr = 0          # VID_MODE bit 1 : couleur par case (rapport 11)
        self.gfx_fb4 = 0           # VID_MODE bit 2 : image 4 bits par pixel 256 x 144 (rapport 12)
        self.pal_en = 0            # VID_MODE bit 3 : palette programmable (rapport 12, v3)
        self.pal = list(CGA12)     # 16 entrees de 12 bits {R, V, B} ; au demarrage : la palette CGA
        self.pal_addr = 0          # PAL_ADDR (0xF016)
        self.gfx_colors = 0x0F
        # son (rapport 09) : FIFO de 1 024 mots lue toutes les AUD_PERIOD cycles (15 750 Hz)
        self.aud_fifo = []
        self.aud_play = self.aud_amp = self.aud_vol = 0
        self.aud_udf = self.aud_ovf = 0
        self.aud_half = 0          # 1 = l'octet bas du dernier mot reste à jouer
        self.aud_word = 0
        self.aud_next = AUD_FIRST  # cycle du prochain échantillon
        self.audio_out = []        # (cycle, échantillon 8 bits ou None = sous-débit) quand PLAY = 1
        # souris et état des touches (rapport Irchystem 01 §1) : mêmes registres que la carte E/S
        self.sou_pret = 0          # souris « prête » : vrai après le premier rapport (souris())
        self.sou_btn = 0           # SOU_ETAT [2:0] : boutons enfoncés maintenant
        self.sou_latch = 0         # SOU_ETAT [6:4] : appuis (relâché -> enfoncé) depuis la dernière lecture de SOU_ETAT
        self.sou_x = 0             # SOU_X : somme des dx modulo 65 536
        self.sou_y = 0             # SOU_Y : somme des dy modulo 65 536
        self.sou_z = 0             # SOU_Z : molette, somme des dz modulo 65 536
        self.sou_rap = 0           # SOU_RAP : dernier rapport, [3:0] longueur (3 ou 4), [15:8] octet 3
        self.touches = [0] * 8     # TOUCHES : 8 mots 0xF008-0xF00F ; la touche HID c = bit (c & 15) du mot c >> 4 ; mot 7 [7:0] = modificateurs
        self.usb_souris_fs = False   # USB_PORTS : la souris est full-speed (0x3F) au lieu de low-speed (0x3D)
        self.usb_souris_port = None  # USB_PORTS : port de la souris (1 = octet bas, 2 = octet haut) ; None = 1 sans clé USB émulée, 2 avec
        # nouveau cœur (rapport 03) : tout est éteint tant que timing = 'actuel' (voir regler_coeur)
        self.nv = None             # durées du nouveau cœur (dict de TIMING_CHAMPS) ; None = ancien cœur : IM1.step d'avant, bit pour bit
        self.isa12 = False         # ISA v1.2 : LWX, SWX (0xD), SLLI, SRLI, SRAI (0xE) ; sinon HALT, comme sur l'ancien cœur
        self.exec_sdram = False    # le PC peut être dans 0xC000-0xDFFF : l'instruction vient de la SDRAM par BANK1
        self.cache_on = False      # modèle des deux caches ; sinon chaque accès à la SDRAM coûte l'attente de la fenêtre (7 par lecture)
        self.cache_miss = CACHE_ABSENT
        self.ic_tag = [SANS_ETIQUETTE] * IC_LIGNES      # étiquette de chaque ligne du cache d'instructions
        self.dc_tag = [SANS_ETIQUETTE] * DC_LIGNES      # idem pour les données
        self.wb_until = 0          # cycle où finit l'écriture en attente vers la SDRAM (une seule peut attendre)
        self.sw_prec = 0           # 1 : l'instruction d'avant était un SW / SWX écrit en BSRAM (voir sw_mem)
        self._timing = 'actuel'
        if timing is not None:
            self.regler_coeur(timing, isa12, cache, exec_sdram, cache_miss)

    # ---- chargement ----
    def load_hex(self, path):
        a = 0
        for line in open(path, encoding='utf-8', errors='replace'):
            line = line.split('//', 1)[0].strip()
            if not line:
                continue
            for tok in line.split():
                if tok.startswith('@'):
                    a = int(tok[1:], 16)
                else:
                    self.mem[a] = int(tok, 16) & MASK
                    a += 1

    def load_words(self, addr, words):
        for i, w in enumerate(words):
            self.mem[addr + i] = w & MASK

    def load_ext(self, words, offset=0):
        """Met du code dans l'extension 0x9000-0x9FFF (« préchargée » comme le moniteur ; le CPU ne peut pas y écrire)."""
        for i, w in enumerate(words):
            self.ext[offset + i] = w & MASK

    def load_ext_hex(self, path):
        """Charge l'extension depuis monitor_ext.hex (mots bruts, le mot n° 0 est en 0x9000 ; fabriqué par outils/mk_monitor_ext.py)."""
        words = []
        for line in open(path, encoding='utf-8', errors='replace'):
            t = line.split('//', 1)[0].strip()
            if t and not t.startswith('@'):
                words.append(int(t, 16))
        self.load_ext(words)

    # ---- SDRAM : accès direct pour les tests et les outils (adresse de mot sur 22 bits, 0 … 0x3FFFFF) ----
    def regler_coeur(self, timing='actuel', isa12=None, cache=None, exec_sdram=None, cache_miss=None):
        """Choisit le cœur. timing : 'actuel' (cœur d'aujourd'hui : rien d'autre n'existe), 'nouveau', 'nouveau_saut2' ou un dictionnaire de TIMING_CHAMPS
        (durées totales en cycles, au moins 1 ; les champs absents gardent la durée d'aujourd'hui : seules les durées changent, le reste est éteint
        sauf demande). Avec 'nouveau' ou 'nouveau_saut2', par défaut (None) tout est en service :
          isa12      ISA v1.2 (LWX, SWX, SLLI, SRLI, SRAI : rapport 03 §1 bis) ; False : ces codes sont des HALT ;
          exec_sdram le PC peut aller dans 0xC000-0xDFFF (la SDRAM par BANK1, rapport 03 §3) ; False : comme l'ancien cœur (mem[pc & 0x7FFF]) ;
          cache      modèle des caches d'instructions (2 048 mots) et de données (1 024 mots), lignes de 8 mots, une place par adresse, écriture
                     traversante avec UNE écriture en attente ; False : chaque lecture de la SDRAM coûte l'attente de la fenêtre, chaque écriture aussi ;
          cache_miss cycles de plus pour une ligne absente (défaut CACHE_ABSENT = 10).
        Les caches sont vidés par ce réglage. Un réglage True avec timing = 'actuel' est refusé."""
        actuel = isinstance(timing, str) and timing == 'actuel'
        defaut = isinstance(timing, str) and not actuel           # 'nouveau', 'nouveau_saut2' : tout le nouveau cœur ; un dictionnaire : seulement ses durées
        for nom, v in (('isa12', isa12), ('cache', cache), ('exec_sdram', exec_sdram)):
            if v and actuel:
                raise ValueError(f"{nom} : seulement avec les durées du nouveau cœur (timing = 'nouveau')")
        d = TIMINGS[timing] if isinstance(timing, str) else dict(TIMINGS['actuel'], **timing)
        for n in TIMING_CHAMPS:
            if d[n] < (0 if n == 'sw_mem' else 1):
                raise ValueError(f'durée {n} = {d[n]} : au moins 1 cycle' if n != 'sw_mem' else f'sw_mem = {d[n]} : au moins 0')
        self.nv = None if actuel else dict(d)
        self.isa12 = defaut if isa12 is None else bool(isa12)
        self.exec_sdram = defaut if exec_sdram is None else bool(exec_sdram)
        self.cache_on = defaut if cache is None else bool(cache)
        self.cache_miss = CACHE_ABSENT if cache_miss is None else int(cache_miss)
        self.vider_caches()
        self.sw_prec = 0
        self._timing = timing

    def vider_caches(self):
        for i in range(IC_LIGNES):
            self.ic_tag[i] = SANS_ETIQUETTE
        for i in range(DC_LIGNES):
            self.dc_tag[i] = SANS_ETIQUETTE
        self.wb_until = 0

    # ---- les caches (étiquettes seulement ; `real` = adresse réelle en SDRAM sur 22 bits) ----
    def _attend_ecriture(self):
        """Une lecture absente (ou une 2e écriture) attend que l'écriture en attente vers la SDRAM soit finie."""
        if self.cycles < self.wb_until:
            self.cycles = self.wb_until

    def _ic_cout(self, real):
        """Le mot d'instruction à l'adresse réelle `real` : trouvé, 0 cycle de plus ; absent : attend l'écriture en attente, puis cache_miss cycles et la
        ligne entre dans le cache. Sans cache : l'attente d'une lecture de la fenêtre."""
        if not self.cache_on:
            self.cycles += self.sdram_wait_r
            return
        ligne = real >> 3
        i, t = ligne & (IC_LIGNES - 1), ligne // IC_LIGNES
        if self.ic_tag[i] != t:
            self._attend_ecriture()
            self.ic_tag[i] = t
            self.cycles += self.cache_miss

    def _dc_lecture(self, real):
        """Lecture de données dans une fenêtre SDRAM (même règle que _ic_cout, avec le cache de données)."""
        if not self.cache_on:
            self.cycles += self.sdram_wait_r
            return
        ligne = real >> 3
        i, t = ligne & (DC_LIGNES - 1), ligne // DC_LIGNES
        if self.dc_tag[i] != t:
            self._attend_ecriture()
            self.dc_tag[i] = t
            self.cycles += self.cache_miss

    def _dc_ecriture(self, real):
        """Écriture dans une fenêtre SDRAM : toujours écrite en SDRAM, la 2e écriture de suite attend la 1re ; la ligne du cache de données, si elle est
        là, est mise à jour (rien à changer dans les étiquettes : pas d'allocation) ; la ligne du cache d'instructions est oubliée. Sans cache : l'attente
        d'une écriture de la fenêtre."""
        if not self.cache_on:
            self.cycles += self.sdram_wait_w
            return
        self._attend_ecriture()
        self.wb_until = self.cycles + self.sdram_wait_w
        ligne = real >> 3
        i, t = ligne & (IC_LIGNES - 1), ligne // IC_LIGNES
        if self.ic_tag[i] == t:
            self.ic_tag[i] = SANS_ETIQUETTE

    def _sd(self):
        if self.sdram is None:
            self.sdram = array('H', [self.sdram_fill]) * SDRAM_WORDS
        return self.sdram

    def sdram_get(self, a22):
        return self.sdram[a22] if self.sdram is not None else self.sdram_fill

    def sdram_set(self, a22, v):
        self._sd()[a22] = v & MASK

    def sdram_load(self, a22, words):
        sd = self._sd()
        for i, w in enumerate(words):
            sd[a22 + i] = w & MASK

    def sdram_dump(self, a22, n):
        return [self.sdram_get(a22 + i) for i in range(n)]

    # ---- bus de données ----
    def read(self, a):
        a &= MASK
        if a < 0x8000:
            return self.mem[a]
        if 0x8000 <= a < 0x9000:
            if 0x0C00 <= a - 0x8000 < 0x0D80:
                return self.attr[a - 0x8C00]
            return self.vram[a - 0x8000] if a - 0x8000 < 0x0C00 else 0
        if a < 0xA000:                                  # 0x9000-0x9FFF
            return self.ext[a - EXT_BASE]
        if a < 0xE000:                                  # fenêtres SDRAM
            real = (self.bank[(a >> 14) & 1] << 13) | (a & 0x1FFF)
            self._dc_lecture(real)                      # (nouveau cœur avec caches : trouvé = 0 cycle de plus ; sinon l'attente de la fenêtre)
            return self.sdram_get(real)
        if (a >> 8) == 0xF0:
            return self.io_read(a & 0xFF)
        if self.gfx is not None and self.gfx.win and a < 0xF000:   # 0xE000-0xEFFF : fenêtre sur la SDRAM de la carte graphique
            return self.gfx.read(a, self)
        return 0

    def write(self, a, v):
        a &= MASK
        v &= MASK
        if a < 0x8000:
            if a >= 0x0F00:
                self.mem[a] = v
        elif 0x8000 <= a < 0x9000:
            if a - 0x8000 < 0x0C00:
                self.vram[a - 0x8000] = v
            elif a - 0x8000 < 0x0D80:
                self.attr[a - 0x8C00] = v
        elif a < 0xA000:
            pass                                        # extension 0x9000-0x9FFF : protégée en écriture
        elif a < 0xE000:                                # fenêtres SDRAM
            real = (self.bank[(a >> 14) & 1] << 13) | (a & 0x1FFF)
            self._dc_ecriture(real)
            self._sd()[real] = v
        elif (a >> 8) == 0xF0:
            self.io_write(a & 0xFF, v)
        if self.gfx is not None and a >= 0x8000:       # carte graphique : registres, miroir (EN PLUS de l'écriture locale), fenêtre
            self.gfx.write(a, v, self)
        if a in self.watch:
            self.watch[a](v)

    def io_read(self, r):
        if self.key is not None and 0x80 <= r <= 0x8A:
            v = self.key.read(r, self.cycles)
            if r == 0x80 and self.sou_pret:
                v |= self._usb_souris()
            return v
        if self.gfx is not None and (0xA0 <= r <= 0xBF or r == 0xF0):   # registres de la carte graphique ; LINK_STAT [2], [3]
            return self.gfx.io_read(r, self)
        if r < 0x10:
            if r == 0x00:
                return 1 if self.kbd else 0       # clavier USB : file d'événements {modificateurs, code HID}
            if r == 0x01:
                return self.kbd.pop(0) if self.kbd else 0
            if r >= 0x08:
                return self.touches[r - 0x08]     # TOUCHES (0 tant qu'aucune touche n'a été donnée)
            if r == 0x03:                         # SOU_ETAT : la lecture remet à 0 les boutons « vus depuis la dernière lecture »
                if not self.sou_pret:
                    return 0
                v = 0x100 | (self.sou_latch << 4) | self.sou_btn
                self.sou_latch = 0
                return v
            if r == 0x04:
                return self.sou_x
            if r == 0x05:
                return self.sou_y
            if r == 0x06:
                return self.sou_z
            if r == 0x07:
                return self.sou_rap               # 0 sans souris (souris_retire)
            return 0                              # 0xF002 (KBD_LEDS en lecture)
        if r == 0x10:
            return self.cursor
        if r == 0x11:
            return self.cursor_ctrl
        if r == 0x12:
            return self.gfx_mode | (self.gfx_attr << 1) | (self.gfx_fb4 << 2) | (self.pal_en << 3)
        if r == 0x16:
            return self.pal_addr
        if r == 0x17:
            return self.pal[self.pal_addr]
        if r == 0x15:
            return (self.fb_shown() << 1) | self.fb_show
        if r == 0x13:
            return self.gfx_colors
        if r == 0x14:
            return self.vframe()
        if r == 0x20:
            return (self.cycles * 1000 // self.clk_hz) & MASK
        if r == 0x30:
            return self.leds
        if r == 0x40:
            ready = 2 if self.cycles >= self.uart_busy_until else 0
            return ready | (1 if self.uart_rx else 0)
        if r == 0x41:
            return self.uart_rx.pop(0) if self.uart_rx else 0
        if r == 0x50:
            return self.sd_cs | (self.sd_fast << 1)
        if r == 0x51:
            return self.sd_rx
        if r == 0x52:
            return 1 if self.cycles < self.sd_busy_until else 0
        if r == 0x53:                                      # SD_WORD : le dernier mot, et on lance le suivant
            v = self.sd_word
            if self.cycles >= self.sd_busy_until:          # (le matériel ignore la relance s'il est occupé)
                self._sd_word_start()
            return v
        if r == 0x55:
            return self.sd_word
        if r == 0x70:
            return (self.aud_vol << 4) | (self.aud_amp << 1) | self.aud_play
        if r == 0x72:
            self.audio_update()
            v = (self.aud_udf << 15) | (self.aud_ovf << 14) | len(self.aud_fifo)
            self.aud_udf = self.aud_ovf = 0
            return v
        if r == 0x60:
            return self.bank[0]                 # BANK0
        if r == 0x61:
            return self.bank[1]                 # BANK1
        if r == 0x62:
            return 1                            # SDRAM_STAT : initialisation terminée (ici, tout de suite)
        if r == 0x80 and self.sou_pret:         # USB_PORTS sans clé USB émulée : seulement la souris
            return self._usb_souris()
        return 0

    def io_write(self, r, v):
        if self.key is not None and 0x80 <= r <= 0x8A:
            self.key.write(r, v, self.cycles)
            return
        if r == 0x10:
            self.cursor = v & 0xFFF
        elif r == 0x11:
            self.cursor_ctrl = v & 3
        elif r == 0x30:
            self.leds = v & 0x3F
        elif r == 0x60:
            self.bank[0] = v & 0x1FF
        elif r == 0x61:
            self.bank[1] = v & 0x1FF
        elif r == 0x41:
            self.uart_tx.append(v & 0xFF)
            self.uart_busy_until = self.cycles + self.uart_byte_cycles
        elif r == 0x50:
            self.sd_cs = v & 1
            self.sd_fast = (v >> 1) & 1
            if self.card:
                self.card.select(bool(self.sd_cs))
        elif r == 0x51:
            self.sd_rx = self.card.exchange(v & 0xFF) if self.card else 0xFF
            if self.sd_timing:
                self.sd_busy_until = self.cycles + (33 if self.sd_fast else 513)
        elif r == 0x53:
            if self.cycles >= self.sd_busy_until:
                self._sd_word_start()
        elif r == 0x12:
            self.gfx_mode = v & 1
            self.gfx_attr = (v >> 1) & 1
            self.gfx_fb4 = (v >> 2) & 1
            self.pal_en = (v >> 3) & 1
        elif r == 0x16:
            self.pal_addr = v & 15
        elif r == 0x17:
            self.pal[self.pal_addr] = v & 0xFFF
            self.pal_addr = (self.pal_addr + 1) & 15
        elif r == 0x15:
            self.fb_show = v & 1
            self.fb_log.append((self.cycles, self.fb_show))
        elif r == 0x13:
            self.gfx_colors = v & 0xFF
        elif r == 0x70:
            self.audio_update()
            if v & 0x80:                                   # vidage
                self.aud_fifo.clear()
                self.aud_half = 0
            self.aud_play = v & 1
            self.aud_amp = (v >> 1) & 1
            self.aud_vol = (v >> 4) & 7
        elif r == 0x71:
            self.audio_update()
            if len(self.aud_fifo) >= 1024:
                self.aud_ovf = 1
            else:
                self.aud_fifo.append(v)

    def _sd_word_start(self):
        """Échange de 16 bits (2 × 0xFF) : SD_STATUS reste à 1 pendant SD_WORD_CYCLES (valeur mesurée sur le Verilog)."""
        hi = self.card.exchange(0xFF) if self.card else 0xFF
        lo = self.card.exchange(0xFF) if self.card else 0xFF
        self.sd_word = (hi << 8) | lo
        if self.sd_timing:
            self.sd_busy_until = self.cycles + (SD_WORD_CYCLES if self.sd_fast else 2 * 513)

    # ---- souris et touches (rapport Irchystem 01 §1 et §3) ----
    def _usb_souris(self):
        """Octet de la souris dans USB_PORTS (0xF080), à sa place (octet bas = port 1, haut = port 2) : type 3 (non géré), prêt [4],
        souris [5], vitesse [1], connecté [0] : 0x3D en low-speed, 0x3F en full-speed."""
        port = self.usb_souris_port or (1 if self.key is None else 2)
        return (0x3F if self.usb_souris_fs else 0x3D) << (8 * (port - 1))

    def souris(self, dx, dy, boutons, dz=None):
        """Un rapport USB de souris : ajoute dx et dy (−128 à 127) à SOU_X et SOU_Y (modulo 65 536), fixe les boutons (bit 0 gauche,
        1 droit, 2 milieu) ; un bouton qui passe de relâché à enfoncé ajoute un APPUI à SOU_ETAT[6:4] (un bouton tenu n'en compte
        qu'un, v1.1 du contrat). Le premier rapport rend la souris « prête » (les boutons enfoncés dans ce rapport sont des appuis).
        dz : cran de molette (−128 à 127, vers l'avant = +), ajouté à SOU_Z ; le rapport a alors 4 octets. Sans dz : 3 octets, SOU_Z ne
        bouge pas. SOU_RAP donne la longueur et l'octet 3 de ce rapport."""
        if not (-128 <= dx <= 127 and -128 <= dy <= 127):
            raise ValueError(f'souris : dx et dy doivent être entre -128 et 127 (reçu {dx}, {dy})')
        if dz is not None and not -128 <= dz <= 127:
            raise ValueError(f'souris : dz doit être entre -128 et 127 (reçu {dz})')
        boutons &= 7
        self.sou_pret = 1
        self.sou_x = (self.sou_x + dx) & MASK
        self.sou_y = (self.sou_y + dy) & MASK
        self.sou_latch |= boutons & ~self.sou_btn
        self.sou_btn = boutons
        if dz is None:
            self.sou_rap = 3
        else:
            self.sou_z = (self.sou_z + dz) & MASK
            self.sou_rap = ((dz & 0xFF) << 8) | 4

    def souris_retire(self):
        """Souris débranchée : SOU_ETAT et SOU_RAP lisent 0, les appuis sont effacés ; SOU_X, SOU_Y et SOU_Z gardent leur valeur (rapport 01 §1)."""
        self.sou_pret = self.sou_btn = self.sou_latch = self.sou_rap = 0

    def touche(self, code, enfoncee):
        """Une touche du clavier USB : code HID 4 à 0x6F, ou 0xE0 à 0xE7 pour un modificateur (Ctrl g., Maj g., Alt g., Cmd g., Ctrl d.,
        Maj d., AltGr, Cmd d.). Met à jour TOUCHES ; quand une touche normale s'enfonce (elle ne l'était pas), ajoute aussi
        l'événement {modificateurs, code} à KBD_DATA, comme le matériel. Relâcher et les modificateurs ne font pas d'événement."""
        if 0xE0 <= code <= 0xE7:
            bit = 1 << (code - 0xE0)
            self.touches[7] = (self.touches[7] | bit) if enfoncee else (self.touches[7] & ~bit)
            return
        if not 0x04 <= code <= 0x6F:
            raise ValueError(f'touche : code HID 0x04-0x6F ou 0xE0-0xE7 attendu (reçu 0x{code:X})')
        mot, bit = code >> 4, 1 << (code & 15)
        deja = self.touches[mot] & bit
        self.touches[mot] = (self.touches[mot] | bit) if enfoncee else (self.touches[mot] & ~bit)
        if enfoncee and not deja:
            self.kbd.append(((self.touches[7] & 0xFF) << 8) | code)

    def clavier_retire(self):
        """Clavier débranché : TOUCHES lit 0 (rapport 01 §1)."""
        self.touches = [0] * 8

    # ---- vidéo et son ----
    def vframe(self):
        """VID_FRAME : nombre de débuts de blanking vertical depuis le reset (60 par seconde)."""
        if self.cycles < VFRAME_FIRST:
            return 0
        return ((self.cycles - VFRAME_FIRST) // FRAME_CYCLES + 1) & MASK

    def audio_update(self):
        """Joue les échantillons dus jusqu'au cycle actuel (même règle que im1r_audio)."""
        while self.aud_next <= self.cycles:
            t = self.aud_next
            self.aud_next += AUD_PERIOD
            if self.aud_half:
                smp = self.aud_word & 0xFF
                self.aud_half = 0
            elif self.aud_play and self.aud_fifo:
                self.aud_word = self.aud_fifo.pop(0)
                smp = self.aud_word >> 8
                self.aud_half = 1
            else:
                smp = None
                if self.aud_play:
                    self.aud_udf = 1
            if self.aud_play or smp is not None:
                self.audio_out.append((t, smp))
            if not self.aud_play and not self.aud_half and smp is None and self.aud_next < self.cycles - AUD_PERIOD:
                # rien à jouer pendant longtemps : on saute directement au présent
                skip = (self.cycles - self.aud_next) // AUD_PERIOD
                self.aud_next += skip * AUD_PERIOD

    def screen_bitmap(self):
        """Image du mode graphique : liste de 192 lignes de 256 entiers 0/1."""
        return [[(self.vram[y * 16 + x // 16] >> (15 - x % 16)) & 1 for x in range(256)] for y in range(192)]

    def fb_shown(self):
        """Image 4 bits actuellement affichée (FB_SHOW bit 1) : la valeur de FB_SHOW ne compte qu'à partir de la
        ligne d'écran 94 (début de la récupération de la ligne 0) de l'image SUIVANTE (rapport 12)."""
        last_start = ((self.cycles - FB_LINE0) // FRAME_CYCLES) * FRAME_CYCLES + FB_LINE0 if self.cycles >= FB_LINE0 else None
        val = 0
        if last_start is not None:
            for c, v in self.fb_log:
                if c < last_start:
                    val = v
        return val

    def fb4_word(self, w, img=None):
        """Mot n° w (0 … 9215) de l'image 4 bits n° img (défaut : l'image affichée), lu dans la SDRAM."""
        if img is None:
            img = self.fb_shown()
        return self.sdram_get(((self.fb_bank0 + 2 * img) << 13) + w)

    def palette_rgb(self):
        """Les 16 couleurs reellement affichees : liste de 16 (R, V, B) sur 8 bits (quartet double), palette CGA si VID_MODE bit 3 = 0."""
        p = self.pal if self.pal_en else CGA12
        return [(((c >> 8) & 15) * 17, ((c >> 4) & 15) * 17, (c & 15) * 17) for c in p]

    def screen_colors4(self, img=None):
        """Image 4 bits par pixel (rapport 12) : 144 lignes de 256 indices de palette."""
        return [[(self.fb4_word(y * 64 + x // 4, img) >> (12 - 4 * (x % 4))) & 15 for x in range(256)] for y in range(144)]

    def screen_colors(self):
        """Image du mode graphique en COULEURS (rapport 11) : 192 lignes de 256 indices de palette (0..15).
        Avec gfx_attr = 0 : une paire fond/encre pour tout l'écran (VID_COLORS) ; avec gfx_attr = 1 : une paire par case de 8 x 8."""
        bm = self.screen_bitmap()
        out = []
        for y in range(192):
            row = []
            for x in range(256):
                if self.gfx_attr:
                    c = y // 8 * 32 + x // 8
                    w = self.attr[c // 2]
                    at = (w & 0xFF) if c & 1 else (w >> 8)
                else:
                    at = self.gfx_colors
                row.append((at & 15) if bm[y][x] else ((at >> 4) & 15))
            out.append(row)
        return out

    # ---- exécution ----
    def step(self):
        if self.nv is not None:
            return self._step_nv()
        if self.halted:
            raise Halt(f'HALT à {self.pc:04X}')
        pc = self.pc
        ir = self.mem[pc] if pc < 0x8000 else (self.ext[pc - EXT_BASE] if EXT_BASE <= pc < 0xA000 else self.mem[pc & 0x7FFF])
        self.history.append(pc)
        if len(self.history) > 64:
            self.history.pop(0)
        npc = (pc + 1) & MASK
        op = ir >> 12
        rd = (ir >> 9) & 7
        rs1 = (ir >> 6) & 7
        rs2 = (ir >> 3) & 7
        fn = ir & 7
        r = self.r
        self.instr += 1
        self.cycles += 3
        if op <= 1:
            a = r[rs1]
            if op == 0:
                b = r[rs2]
                f = fn
            else:
                b = (ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0)
                f = 0
            c = v = 0
            if f == 0:
                s = a + b
                y = s & MASK
                c = s >> 16
                v = int((a >> 15) == (b >> 15) and (y >> 15) != (a >> 15))
            elif f == 1:
                d = a - b
                y = d & MASK
                c = 1 if d < 0 else 0
                v = int((a >> 15) != (b >> 15) and (y >> 15) != (a >> 15))
            elif f == 2:
                y = a & b
            elif f == 3:
                y = a | b
            elif f == 4:
                y = a ^ b
            elif f == 5:
                y = (a << (b & 15)) & MASK
            elif f == 6:
                y = a >> (b & 15)
            else:
                sa = a - 0x10000 if a & 0x8000 else a
                y = (sa >> (b & 15)) & MASK
            if rd:
                r[rd] = y
            self.Z = int(y == 0)
            self.N = y >> 15
            self.C = c
            self.V = v
            self.pc = npc
        elif op == 2:                                             # LW
            off = (ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0)
            ad = (r[rs1] + off) & MASK
            val = self.read(ad)
            if rd:
                r[rd] = val
            self.cycles += 2
            self.pc = npc
        elif op == 3:                                             # SW (la valeur est dans le champ rd)
            off = (ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0)
            self.write((r[rs1] + off) & MASK, r[rd])
            self.pc = npc
        elif op == 4:                                             # LLI
            if rd:
                r[rd] = ir & 0xFF
            self.pc = npc
        elif op == 5:                                             # LUI
            if rd:
                r[rd] = ((ir & 0xFF) << 8) | (r[rd] & 0xFF)
            self.pc = npc
        elif op == 6:                                             # Bcc
            if rd == 0:
                take = True
            elif rd == 1:
                take = self.Z
            elif rd == 2:
                take = not self.Z
            elif rd == 3:
                take = self.N ^ self.V
            elif rd == 4:
                take = not (self.N ^ self.V)
            elif rd == 5:
                take = self.C
            elif rd == 6:
                take = not self.C
            else:
                take = (not self.Z) and not (self.N ^ self.V)
            off = ir & 0x1FF
            if off & 0x100:
                off |= 0xFE00
            self.pc = (npc + off) & MASK if take else npc
        elif op == 7:                                             # JAL
            off = ir & 0xFFF
            if off & 0x800:
                off |= 0xF000
            r[7] = npc
            self.pc = (npc + off) & MASK
        elif op == 8:                                             # JALR
            off = (ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0)
            tgt = (r[rs1] + off) & MASK
            if rd:
                r[rd] = npc
            self.pc = tgt
        elif op == 10 and fn != 3:                                # ISA v1.1 : MUL, MULHU, MULH, DIVU, REMU, DIV, REM
            a, b = r[rs1], r[rs2]
            y = muldiv(fn, a, b)
            if fn >= 4 and b != 0:
                self.cycles += 17                                 # diviseur : 16 itérations + 1 cycle d'écriture
            if rd:
                r[rd] = y                                         # les drapeaux ne changent pas
            self.pc = npc
        else:
            self.halted = True
            raise Halt(f'HALT/instruction réservée {ir:04X} à {pc:04X}')


    def _step_nv(self):
        """Une instruction du NOUVEAU cœur (rapport 03) : durées de self.nv, ISA v1.2 si isa12, PC dans la SDRAM si exec_sdram, caches si cache_on.
        Mêmes résultats que step() pour les instructions d'avant ; seules les durées changent. Ordre des cycles (le C le suit à l'identique) :
        1. lecture de l'instruction : en RAM, 0 cycle ; dans la SDRAM (PC dans 0xC000-0xDFFF, BANK1) : _ic_cout ;
        2. la durée de l'instruction (t['alu'], …) AVANT l'accès mémoire (c'est là que les registres d'E/S voient `cycles`) ; LW : lw_pre, la lecture,
           puis lw_post ; SW : sw, puis l'écriture ; saut pris : br_taken."""
        if self.halted:
            raise Halt(f'HALT à {self.pc:04X}')
        t = self.nv
        pc = self.pc
        absente = False
        if pc < 0x8000:
            ir = self.mem[pc]
        elif EXT_BASE <= pc < 0xA000:
            ir = self.ext[pc - EXT_BASE]
        elif self.exec_sdram and 0xC000 <= pc < 0xE000:
            real = (self.bank[1] << 13) | (pc & 0x1FFF)
            c0 = self.cycles
            self._ic_cout(real)
            absente = self.cycles != c0
            ir = self.sdram_get(real)
        else:
            ir = self.mem[pc & 0x7FFF]
        self.history.append(pc)
        if len(self.history) > 64:
            self.history.pop(0)
        npc = (pc + 1) & MASK
        op = ir >> 12
        rd = (ir >> 9) & 7
        rs1 = (ir >> 6) & 7
        rs2 = (ir >> 3) & 7
        fn = ir & 7
        r = self.r
        self.instr += 1
        sp = self.sw_prec                                         # correctifs 2 et 3 : accès mémoire juste après un SW en BSRAM, un cycle d'attente
        self.sw_prec = 0
        if sp and not absente and (op == 2 or op == 3 or (op == 13 and self.isa12 and fn <= 1)):
            self.cycles += t['sw_mem']
        if op <= 1:
            self.cycles += t['alu']
            a = r[rs1]
            if op == 0:
                b = r[rs2]
                f = fn
            else:
                b = (ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0)
                f = 0
            c = v = 0
            if f == 0:
                s = a + b
                y = s & MASK
                c = s >> 16
                v = int((a >> 15) == (b >> 15) and (y >> 15) != (a >> 15))
            elif f == 1:
                d = a - b
                y = d & MASK
                c = 1 if d < 0 else 0
                v = int((a >> 15) != (b >> 15) and (y >> 15) != (a >> 15))
            elif f == 2:
                y = a & b
            elif f == 3:
                y = a | b
            elif f == 4:
                y = a ^ b
            elif f == 5:
                y = (a << (b & 15)) & MASK
            elif f == 6:
                y = a >> (b & 15)
            else:
                sa = a - 0x10000 if a & 0x8000 else a
                y = (sa >> (b & 15)) & MASK
            if rd:
                r[rd] = y
            self.Z = int(y == 0)
            self.N = y >> 15
            self.C = c
            self.V = v
            self.pc = npc
        elif op == 2:                                             # LW
            off = (ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0)
            self.cycles += t['lw_pre']
            val = self.read((r[rs1] + off) & MASK)
            if rd:
                r[rd] = val
            self.cycles += t['lw_post']
            self.pc = npc
        elif op == 3:                                             # SW (la valeur est dans le champ rd)
            off = (ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0)
            self.cycles += t['sw']
            ad = (r[rs1] + off) & MASK
            self.sw_prec = int(BSRAM_SW[0] <= ad < BSRAM_SW[1])
            self.write(ad, r[rd])
            self.pc = npc
        elif op == 4:                                             # LLI
            self.cycles += t['lli']
            if rd:
                r[rd] = ir & 0xFF
            self.pc = npc
        elif op == 5:                                             # LUI
            self.cycles += t['lli']
            if rd:
                r[rd] = ((ir & 0xFF) << 8) | (r[rd] & 0xFF)
            self.pc = npc
        elif op == 6:                                             # Bcc
            if rd == 0:
                take = True
            elif rd == 1:
                take = self.Z
            elif rd == 2:
                take = not self.Z
            elif rd == 3:
                take = self.N ^ self.V
            elif rd == 4:
                take = not (self.N ^ self.V)
            elif rd == 5:
                take = self.C
            elif rd == 6:
                take = not self.C
            else:
                take = (not self.Z) and not (self.N ^ self.V)
            off = ir & 0x1FF
            if off & 0x100:
                off |= 0xFE00
            self.cycles += t['br_taken'] if take else t['br']
            self.pc = (npc + off) & MASK if take else npc
        elif op == 7:                                             # JAL
            self.cycles += t['jal']
            off = ir & 0xFFF
            if off & 0x800:
                off |= 0xF000
            r[7] = npc
            self.pc = (npc + off) & MASK
        elif op == 8:                                             # JALR
            self.cycles += t['jalr']
            off = (ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0)
            tgt = (r[rs1] + off) & MASK
            if rd:
                r[rd] = npc
            self.pc = tgt
        elif op == 10 and fn != 3:                                # ISA v1.1 : MUL, MULHU, MULH, DIVU, REMU, DIV, REM
            a, b = r[rs1], r[rs2]
            y = muldiv(fn, a, b)
            if fn >= 4:
                self.cycles += t['div'] if b != 0 else t['div0']
            else:
                self.cycles += t['mul']
            if rd:
                r[rd] = y                                         # les drapeaux ne changent pas
            self.pc = npc
        elif op == 13 and self.isa12 and fn <= 1:                 # ISA v1.2 : LWX (fn 0), SWX (fn 1) : adresse = rs1 + rs2
            ad = (r[rs1] + r[rs2]) & MASK
            if fn == 0:
                self.cycles += t['lw_pre']
                val = self.read(ad)
                if rd:
                    r[rd] = val
                self.cycles += t['lw_post']
            else:
                self.cycles += t['sw']
                self.sw_prec = int(BSRAM_SW[0] <= ad < BSRAM_SW[1])
                self.write(ad, r[rd])
            self.pc = npc
        elif op == 14 and self.isa12 and ((ir >> 4) & 3) != 3:    # ISA v1.2 : SLLI, SRLI, SRAI (n = bits 3:0) ; Z et N, C = V = 0
            self.cycles += t['alu']
            a = r[rs1]
            n = ir & 15
            k = (ir >> 4) & 3
            if k == 0:
                y = (a << n) & MASK
            elif k == 1:
                y = a >> n
            else:
                y = ((a - 0x10000 if a & 0x8000 else a) >> n) & MASK
            if rd:
                r[rd] = y
            self.Z = int(y == 0)
            self.N = y >> 15
            self.C = 0
            self.V = 0
            self.pc = npc
        else:
            self.cycles += t['alu']                                   # (comme le C et l'ancien cœur : l'instruction réservée prend sa durée)
            self.halted = True
            raise Halt(f'HALT/instruction réservée {ir:04X} à {pc:04X}')

    # ---- aides ----
    def tx_text(self):
        return self.uart_tx.decode('utf-8', errors='replace')

    def dump_state(self):
        return (f'PC={self.pc:04X} R=' + ' '.join(f'{x:04X}' for x in self.r[1:]) +
                f' Z{self.Z}N{self.N}C{self.C}V{self.V}  derniers PC : ' +
                ' '.join(f'{p:04X}' for p in self.history[-12:]))


# ----------------------------------------------------------------------------------------------
#  Une session : le Mac qui parle au moniteur par l'UART
# ----------------------------------------------------------------------------------------------
class Session:
    def __init__(self, hexpath, card=None, symbols=None, ext=None, gfx=None, timing='actuel'):
        """ext : fichier de l'extension 0x9000 (monitor_ext.hex). Par défaut : monitor_ext.hex à côté de monitor_uart.hex ; ext=False : aucune.
        gfx : GfxCard (outils/gfx_card.py) branchée avant le démarrage du moniteur (miroir complet), None = pas de carte graphique."""
        self.cpu = IM1(card, timing=timing)
        self.cpu.gfx = gfx
        self.card = card
        self.cpu.load_hex(hexpath)
        if ext is None and os.path.basename(hexpath) == 'monitor_uart.hex':
            cand = os.path.join(os.path.dirname(hexpath), 'monitor_ext.hex')
            ext = cand if os.path.exists(cand) else None
        if ext:
            self.cpu.load_ext_hex(ext)
        self.symbols = symbols or {}
        self.wait_prompt()

    def run(self, cond, max_instr=20_000_000):
        cpu = self.cpu
        n = 0
        while not cond():
            cpu.step()
            n += 1
            if n > max_instr:
                raise TimeoutError('trop long : ' + cpu.dump_state() + '\n' + self.where())
        return n

    def where(self):
        if not self.symbols:
            return ''
        pcs = self.cpu.history[-6:]
        out = []
        for p in pcs:
            best = max((a for a in self.symbols.values() if a <= p), default=None)
            name = next((k for k, v in self.symbols.items() if v == best), '?')
            out.append(f'{p:04X}={name}+{p - best if best is not None else 0}')
        return 'près de : ' + ' '.join(out)

    def at_prompt(self):
        return bytes(self.cpu.uart_tx).endswith(b'> ') and not self.cpu.uart_rx

    def wait_prompt(self, max_instr=20_000_000):
        self.run(self.at_prompt, max_instr)

    def line(self, text, max_instr=60_000_000):
        """Tape une ligne (CR final ajouté) et renvoie ce que le moniteur a affiché jusqu'à la prochaine invite."""
        cpu = self.cpu
        start = len(cpu.uart_tx)
        cpu.uart_rx.extend(text.encode('latin-1') + b'\r')
        # on laisse d'abord le moniteur consommer la ligne, puis on attend l'invite
        self.run(lambda: not cpu.uart_rx, max_instr)
        self.run(self.at_prompt, max_instr)
        out = bytes(cpu.uart_tx[start:]).decode('utf-8', errors='replace')
        return out.replace('\r\n', '\n')

    def keys(self, data, max_instr=60_000_000):
        """Envoie des octets bruts, sans CR, et laisse le programme les consommer."""
        cpu = self.cpu
        cpu.uart_rx.extend(data)
        self.run(lambda: not cpu.uart_rx, max_instr)

    def vram_text(self, rows=30, cols=80):
        out = []
        for y in range(rows):
            out.append(''.join(chr(self.cpu.vram[y * 80 + x] & 0xFF) if (self.cpu.vram[y * 80 + x] & 0xFF) >= 32 else ' '
                               for x in range(cols)).rstrip())
        return out


def load_symbols(lst_path):
    """Lit un listage « adresse mot  source » pour avoir les étiquettes (facultatif)."""
    sym = {}
    for line in open(lst_path, encoding='utf-8', errors='replace'):
        m = re.match(r'^([0-9A-F]{4}) ([A-Za-z_]\w*)\s*$', line.strip())
        if m:
            sym[m.group(2)] = int(m.group(1), 16)
    return sym


if __name__ == '__main__':
    hexp = sys.argv[1] if len(sys.argv) > 1 else 'monitor_uart.hex'
    s = Session(hexp)
    print(s.cpu.tx_text(), end='')
    for ln in sys.argv[2:]:
        print(s.line(ln), end='')

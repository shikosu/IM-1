#!/usr/bin/env python3
"""im1rapide.py : cœur rapide de l'émulateur IM-1 (en C, outils/im1rapide.c) avec la même interface que outils/im1emu.py.

    from im1rapide import IM1Rapide, SessionRapide, GfxCardRapide
    cpu = IM1Rapide(timing='actuel')          # à la place de IM1 ; timing='nouveau' : durées du rapport Irchystem 03 §1
    cpu.run(10_000_000)                       # jusqu'à 10 M instructions d'un coup (cpu.step() = 1 instruction, comme avant)
    cpu.run(max_instr, until_cycle, stop=f)   # …ou jusqu'à un cycle ; stop() est appelée après chaque accès à un registre d'E/S

im1emu.py reste LA RÉFÉRENCE (rien n'y change) : IM1Rapide en hérite et ne remplace que l'exécution ; les registres d'entrée-sortie rares,
la carte SD, la clé USB, le son, la carte graphique passent par le code de IM1 (un aller-retour par accès). Ce que le C fait tout seul :
  - toutes les instructions, la RAM, la ROM d'extension, la VRAM et les attributs, la SDRAM par les deux fenêtres, les attentes et les cycles ;
  - les lectures de TIMER_MS (0xF020), VID_FRAME (0xF014), UART_STAT (0xF040) et SD_STATUS (0xF052) ;
  - avec GfxCardRapide : l'écriture de GFX_CMD (0xF0A3) et de la VRAM miroir, la FIFO des écritures postées du pont, la FIFO de commandes,
    les lectures de GFX_STAT, GFX_FREE, GFX_VFRAME, GFX_CNT et GFX_ID — tant que le moteur n'a pas de commande à lancer ; sinon (et pour tout
    autre registre de la carte) l'instruction repasse par Python, qui fait exactement le même travail ;
  - les ATTENTES ACTIVES : une boucle courte (32 instructions au plus), sans écriture ni appel, qui ne fait que relire des registres dépendant
    du temps (TIMER_MS, VID_FRAME, UART, SD, DSK_*, GFX_STAT/FREE/VFRAME/BASE, registres constants…) saute d'un coup les tours où la valeur lue ne
    peut pas changer : cycles et instructions sont ajoutés comme si les tours avaient eu lieu (le programme ne voit rien). Python dit jusqu'où
    l'on peut sauter (IM1Rapide._prochain_changement) et refait les effets des lectures sautées sur la carte graphique. Elle ne joue que dans
    run() (pas en pas à pas) et jamais au-delà des limites données à run(). IM1Rapide.idle_actif = False la coupe.
  - le moteur 2D de la carte (CLEAR, FILL_RECT, LINE, BLIT avec KEY et moyenne 50 %) : mêmes images, mêmes GFX_PIX et mêmes estimations de temps que
    gfx_model.Moteur ; le reste (3D, textures, SWAP…) passe par le modèle Python.
Les écritures vers les autres registres de la carte, les registres d'E/S et tout ce que surveille IM1.watch repassent par IM1.write de la référence.

Différences voulues avec IM1 : mem, vram, attr, ext, sdram sont des tableaux C (indices, tranches, len, == avec une liste ; pas de .append) ; r et bank
sont des tableaux ctypes ; sdram vaut None tant que rien n'y est écrit (comme IM1) ; une classe qui remplace _packet, _card_read… de GfxCard
désactive les raccourcis du C pour cette carte (les « mutants » des tests continuent de marcher) ; SessionRapide.run est instruction par instruction
(comme Session) sauf avec exacte=False, que line(), keys() et wait_prompt() utilisent (la condition n'est testée qu'après un accès aux E/S).
GfxCardRapide : même carte que gfx_card.GfxCard avec une SDRAM « plate » (une seule zone de 8 Mo que le C connaît). Si l'on injecte des défauts de
SDRAM (sd_dq_stuck, sd_alias), le moteur 2D et les motifs passent par la voie de la référence ou la prennent en compte (voir MoteurRapide).
"""
import ctypes
import math
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..'))
sys.path.insert(0, HERE)
import numpy as np
import gfx_model
from gfx_model import Moteur
import gfx_card
from gfx_card import GfxCard, SDRAM_WORDS, WIN_WORDS
from im1emu import (IM1, Session, Halt, MASK, SDRAM_WORDS as CPU_SDRAM_WORDS, EXT_WORDS, FRAME_CYCLES, VFRAME_FIRST, FB_LINE0, TIMINGS, TIMING_CHAMPS,
                    IC_LIGNES, DC_LIGNES, SANS_ETIQUETTE)

C_SRC = os.environ.get('IM1RAPIDE_SRC') or os.path.join(HERE, 'im1rapide.c')               # (les deux variables servent aux essais de mutants du C)
LIB = os.environ.get('IM1RAPIDE_LIB') or os.path.join(ROOT, 'build', 'emu', 'im1rapide.dylib')

# Durées des instructions (TIMINGS, TIMING_CHAMPS), ISA v1.2 et caches : définis dans im1emu.py (IM1.regler_coeur), que le C suit à l'identique.

# Registres d'E/S dont la lecture peut figurer dans une boucle d'attente (sans effet de bord qui change la valeur d'un tour à l'autre)
IO_SUIVIS = ([0x00] + list(range(0x03, 0x18)) + [0x20, 0x30, 0x40, 0x50, 0x51, 0x52, 0x55, 0x60, 0x61, 0x62, 0x70]
             + [0x80, 0x81, 0x82, 0x83, 0x84, 0x86, 0x87, 0x88, 0x89, 0x8A]
             + [0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5, 0xA7] + list(range(0xA8, 0xB0)) + [0xF0])
PAS_DE_SAUT = object()


# ----------------------------------------------------------------------------------------------
#  Le C
# ----------------------------------------------------------------------------------------------
_TABLEAUX = {}


def tableau(n):
    """Un tableau de n mots de 16 bits en mémoire C, qui se comporte comme la liste de IM1 : indices, tranches, len, itération, et == avec une liste."""
    if n not in _TABLEAUX:
        class Mots(ctypes.c_uint16 * n):
            __hash__ = None

            def __eq__(self, autre):
                try:
                    return len(autre) == n and np.array_equal(np.frombuffer(self, dtype=np.uint16), np.asarray(autre))
                except (TypeError, ValueError):
                    return NotImplemented

            def __ne__(self, autre):
                r = self.__eq__(autre)
                return r if r is NotImplemented else not r
        _TABLEAUX[n] = Mots
    return _TABLEAUX[n]()


class CpuC(ctypes.Structure):
    """Le miroir de `Cpu` de im1rapide.c (même ordre ; im1r_sizeof le vérifie)."""
    _fields_ = [
        ('mem', ctypes.c_void_p), ('vram', ctypes.c_void_p), ('attr', ctypes.c_void_p), ('ext', ctypes.c_void_p),
        ('sdram', ctypes.c_void_p), ('watch', ctypes.c_void_p),
        ('r', ctypes.c_uint16 * 8), ('bank', ctypes.c_uint16 * 2), ('hist', ctypes.c_uint16 * 64),
        ('pc', ctypes.c_int32), ('Z', ctypes.c_int32), ('N', ctypes.c_int32), ('C', ctypes.c_int32), ('V', ctypes.c_int32),
        ('halted', ctypes.c_int32),
        ('cycles', ctypes.c_int64), ('instr', ctypes.c_int64), ('hist_cnt', ctypes.c_int64), ('clk_hz', ctypes.c_int64),
        ('wait_r', ctypes.c_int32), ('wait_w', ctypes.c_int32), ('halt_ir', ctypes.c_int32),
        *[('t_' + n, ctypes.c_int32) for n in TIMING_CHAMPS],
        ('g_present', ctypes.c_int32), ('g_vram', ctypes.c_int32), ('g_attr', ctypes.c_int32), ('g_win', ctypes.c_int32),
        ('g_mwin', ctypes.c_int32), ('g_fb0', ctypes.c_int32),
        ('io_track', ctypes.c_uint8 * 256), ('idle_on', ctypes.c_int32),
        ('ev_addr', ctypes.c_int32), ('ev_rd', ctypes.c_int32), ('ev_val', ctypes.c_int32), ('ev_npc', ctypes.c_int32),
        ('ev_t', ctypes.c_int64),
        ('tr_valid', ctypes.c_int32), ('tr_T', ctypes.c_int32), ('tr_B', ctypes.c_int32), ('tr_impure', ctypes.c_int32),
        ('tr_n', ctypes.c_int32), ('tr_r', ctypes.c_uint16 * 8), ('tr_flags', ctypes.c_int32),
        ('tr_i0', ctypes.c_int64), ('tr_c0', ctypes.c_int64),
        ('tr_addr', ctypes.c_int32 * 4), ('tr_val', ctypes.c_int32 * 4), ('tr_t', ctypes.c_int64 * 4),
        ('pv_ok', ctypes.c_int32), ('pv_n', ctypes.c_int32), ('pv_addr', ctypes.c_int32 * 4), ('pv_val', ctypes.c_int32 * 4),
        ('pv_dinstr', ctypes.c_int64), ('pv_dcyc', ctypes.c_int64), ('pv_off', ctypes.c_int64 * 4),
        ('idle_n', ctypes.c_int32), ('idle_addr', ctypes.c_int32 * 4), ('idle_val', ctypes.c_int32 * 4),
        ('idle_cool', ctypes.c_int32), ('idle_back', ctypes.c_int32), ('idle_len', ctypes.c_int32),
        ('idle_t', ctypes.c_int64 * 4), ('idle_dcyc', ctypes.c_int64), ('idle_dinstr', ctypes.c_int64), ('idle_kmax', ctypes.c_int64),
        ('idle_pcs', ctypes.c_uint16 * 32), ('n_skipped_instr', ctypes.c_int64),
        ('uart_busy', ctypes.c_int64), ('sd_busy', ctypes.c_int64), ('uart_rx_n', ctypes.c_int32), ('pad_', ctypes.c_int32),
        ('gfx', ctypes.c_void_p), ('sd_touched', ctypes.c_int32), ('pad2_', ctypes.c_int32),
        ('wb_until', ctypes.c_int64), ('isa12', ctypes.c_int32), ('cache_on', ctypes.c_int32), ('exec_sdram', ctypes.c_int32), ('cache_miss', ctypes.c_int32),
        ('ic_tag', ctypes.c_int32 * IC_LIGNES), ('dc_tag', ctypes.c_int32 * DC_LIGNES),
        ('sw_prec', ctypes.c_int32), ('pad3_', ctypes.c_int32),
    ]


GF_FIFO, GF_CMDS = 64, 1024


class GfxC(ctypes.Structure):
    """Le miroir de `Gfx` de im1rapide.c : l'état du pont et de la FIFO de commandes de la carte graphique, partagé avec le C."""
    _fields_ = [
        ('cnt', ctypes.c_int64), ('sent', ctypes.c_int64), ('now', ctypes.c_int64), ('last_act', ctypes.c_int64), ('arrive', ctypes.c_int64),
        ('lost', ctypes.c_int64), ('lost_flag', ctypes.c_int64), ('fifo_max', ctypes.c_int64), ('n_mirror', ctypes.c_int64),
        ('eng_t', ctypes.c_double), ('cur_end', ctypes.c_double), ('swap_t', ctypes.c_double),
        ('fifo_h', ctypes.c_int64), ('fifo_n', ctypes.c_int64), ('fifo', ctypes.c_int64 * GF_FIFO),
        ('cm_h', ctypes.c_int64), ('cm_n', ctypes.c_int64), ('cm_arr', ctypes.c_int64 * GF_CMDS),
        ('cm_w', ctypes.c_uint16 * GF_CMDS), ('clen', ctypes.c_uint8 * 256),
        ('vram', ctypes.c_void_p), ('log', ctypes.c_void_p), ('log_n', ctypes.c_int64), ('log_cap', ctypes.c_int64),
        *[(n, ctypes.c_int64) for n in ('fast', 'engine_on', 'fifo_d', 'bus_wr', 'rd_wait', 'etape', 'vf_phase', 'vb_b', 'st_start', 'st_end',
                                         'st_err', 'p720', 'vf_base', 'fb_vb', 'fb_val', 'vreg5')],
    ]


class Cnt(ctypes.Structure):
    _fields_ = [('pix', ctypes.c_int64), ('rafales', ctypes.c_int64), ('mots', ctypes.c_int64), ('pas', ctypes.c_int64)]


_lib = None


def lib():
    """La bibliothèque C, compilée par clang dans build/emu/ au premier usage (ou si im1rapide.c est plus récent)."""
    global _lib
    if _lib is not None:
        return _lib
    if not os.path.exists(LIB) or os.path.getmtime(LIB) < os.path.getmtime(C_SRC):
        os.makedirs(os.path.dirname(LIB), exist_ok=True)
        tmp = LIB + f'.{os.getpid()}.tmp'
        r = subprocess.run(['clang', '-O3', '-shared', '-fPIC', '-o', tmp, C_SRC], capture_output=True, text=True)
        if r.returncode:
            raise RuntimeError('la compilation de im1rapide.c a échoué :\n' + r.stderr)
        os.replace(tmp, LIB)
    L = ctypes.CDLL(LIB)
    p, i64 = ctypes.c_void_p, ctypes.c_int64
    L.im1r_sizeof.restype = ctypes.c_int
    L.im1r_run.restype, L.im1r_run.argtypes = ctypes.c_int, [p, i64, i64]
    L.im1r_finish_read.restype, L.im1r_finish_read.argtypes = None, [p, ctypes.c_int]
    L.im1r_skip.restype, L.im1r_skip.argtypes = None, [p, i64]
    L.m2d_clear.restype, L.m2d_clear.argtypes = None, [p, i64, i64, i64, ctypes.c_int, ctypes.c_int, ctypes.c_int, i64, p]
    L.m2d_fill_rect.restype, L.m2d_fill_rect.argtypes = None, [p, i64, i64, i64, i64, i64, i64, i64, ctypes.c_int, p]
    L.m2d_line.restype, L.m2d_line.argtypes = None, [p, i64, i64, i64, i64, i64, i64, i64, ctypes.c_int, p]
    L.m2d_blit.restype, L.m2d_blit.argtypes = ctypes.c_int, [p, i64, i64, i64, i64, i64, i64, ctypes.c_int, i64, i64, i64, i64, i64, i64,
                                                             ctypes.c_int, ctypes.c_int, p]
    L.im1r_compose.restype, L.im1r_compose.argtypes = None, [p, p, p, p, ctypes.c_int, ctypes.c_int, p]
    L.im1r_gfx_sizeof.restype = ctypes.c_int
    if L.im1r_gfx_sizeof() != ctypes.sizeof(GfxC):
        raise RuntimeError(f'im1rapide : structure Gfx différente (C : {L.im1r_gfx_sizeof()} octets, Python : {ctypes.sizeof(GfxC)})')
    if L.im1r_sizeof() != ctypes.sizeof(CpuC):
        raise RuntimeError(f'im1rapide : structure Cpu différente (C : {L.im1r_sizeof()} octets, Python : {ctypes.sizeof(CpuC)})')
    _lib = L
    return L


# ----------------------------------------------------------------------------------------------
#  Le processeur
# ----------------------------------------------------------------------------------------------
class SurveillanceDict(dict):
    """IM1.watch : adresse -> fonction. Chaque entrée allume l'octet de l'adresse dans la table que lit le C (l'écriture passe alors par Python)."""

    def __init__(self, table):
        super().__init__()
        self._t = table

    def __setitem__(self, k, v):
        super().__setitem__(k, v)
        self._t[k & MASK] = 1

    def __delitem__(self, k):
        super().__delitem__(k)
        self._t[k & MASK] = 0

    def pop(self, k, *d):
        r = super().pop(k, *d)
        self._t[k & MASK] = 0
        return r

    def clear(self):
        for k in list(self):
            self._t[k & MASK] = 0
        super().clear()

    def update(self, *a, **kw):
        for k, v in dict(*a, **kw).items():
            self[k] = v

    def setdefault(self, k, d=None):
        if k not in self:
            self[k] = d
        return self[k]

    def popitem(self):
        k, v = super().popitem()
        self._t[k & MASK] = 0
        return k, v


def _champ(nom):
    return property(lambda self: getattr(self._cs, nom), lambda self, v: setattr(self._cs, nom, v))


class IM1Rapide(IM1):
    """IM1 (outils/im1emu.py) dont l'exécution est faite par le C. Mêmes attributs : mem, vram, attr, ext, sdram, r, pc, Z, N, C, V, cycles, instr,
    halted, bank, history, watch, gfx, key, card, uart_rx, uart_tx, kbd… ; mêmes méthodes : step, read, write, io_read, io_write, souris, touche…
    En plus : run(max_instr, until_cycle), timing, idle_actif, instr_sautees."""

    def __init__(self, card=None, clk_hz=25200000, sdram_wait=None, sdram_fill=0, sd_timing=False, timing='actuel', isa12=None, cache=None, exec_sdram=None,
                 cache_miss=None):
        L = lib()
        self._cs = CpuC()
        self._cp = ctypes.pointer(self._cs)
        self._pp = ctypes.cast(self._cp, ctypes.c_void_p).value
        super().__init__(card, clk_hz, sdram_wait, sdram_fill, sd_timing)
        cs = self._cs
        # les mémoires deviennent des tableaux C (les mêmes objets que voit IM1 : mem[a], mem[a] = v, tranches)
        self.mem, self.vram, self.attr, self.ext = tableau(0x8000), tableau(0x0C00), tableau(384), tableau(EXT_WORDS)
        self._sdram = (ctypes.c_uint16 * CPU_SDRAM_WORDS)()
        if self.sdram_fill:
            np.frombuffer(self._sdram, dtype=np.uint16)[:] = self.sdram_fill
        self._watch_tab = (ctypes.c_uint8 * 65536)()
        self._watch = SurveillanceDict(self._watch_tab)
        for nom in ('mem', 'vram', 'attr', 'ext', '_sdram'):
            setattr(cs, nom.lstrip('_'), ctypes.addressof(getattr(self, nom)))
        cs.watch = ctypes.addressof(self._watch_tab)
        for r in IO_SUIVIS:
            cs.io_track[r] = 1
        cs.idle_on = 1
        cs.idle_back = 1
        self.regler_coeur(timing, isa12, cache, exec_sdram, cache_miss)

    # ---- état : les propriétés lisent et écrivent la structure C ----
    pc = _champ('pc')
    Z = _champ('Z')
    N = _champ('N')
    C = _champ('C')
    V = _champ('V')
    cycles = _champ('cycles')
    instr = _champ('instr')
    clk_hz = _champ('clk_hz')
    wb_until = _champ('wb_until')
    cache_miss = _champ('cache_miss')
    sw_prec = _champ('sw_prec')

    # nouveau cœur : les drapeaux et les étiquettes des caches vivent dans la structure C (IM1._dc_lecture & co. les lisent et les écrivent comme des attributs)
    @property
    def isa12(self):
        return bool(self._cs.isa12)

    @isa12.setter
    def isa12(self, v):
        self._cs.isa12 = int(bool(v))

    @property
    def cache_on(self):
        return bool(self._cs.cache_on)

    @cache_on.setter
    def cache_on(self, v):
        self._cs.cache_on = int(bool(v))

    @property
    def exec_sdram(self):
        return bool(self._cs.exec_sdram)

    @exec_sdram.setter
    def exec_sdram(self, v):
        self._cs.exec_sdram = int(bool(v))

    @property
    def ic_tag(self):
        return self._cs.ic_tag

    @ic_tag.setter
    def ic_tag(self, v):
        for i, x in enumerate(v):
            self._cs.ic_tag[i] = x

    @property
    def dc_tag(self):
        return self._cs.dc_tag

    @dc_tag.setter
    def dc_tag(self, v):
        for i, x in enumerate(v):
            self._cs.dc_tag[i] = x

    @property
    def sdram(self):
        """Comme IM1.sdram : None tant que personne n'a écrit dans la SDRAM (le contenu est alors sdram_fill partout) ; ensuite la zone de 4 M mots."""
        return self._sdram if getattr(self, '_cs', None) is not None and self._cs.sd_touched else None

    @sdram.setter
    def sdram(self, v):
        if getattr(self, '_sdram', None) is None:
            return                                   # IM1.__init__ : la zone est faite plus loin
        if v is None:
            np.frombuffer(self._sdram, dtype=np.uint16)[:] = self.sdram_fill
            self._cs.sd_touched = 0
        else:
            np.frombuffer(self._sdram, dtype=np.uint16)[:] = np.asarray(v, dtype=np.uint16)
            self._cs.sd_touched = 1

    def _sd(self):
        self._cs.sd_touched = 1
        return self._sdram

    def sdram_get(self, a22):
        return self._sdram[a22]

    @property
    def watch(self):
        return self._watch

    @watch.setter
    def watch(self, d):
        w = getattr(self, '_watch', None)
        if w is None:
            return                      # IM1.__init__ : la table est installée plus loin
        w.clear()
        w.update(d)

    @property
    def halted(self):
        return bool(self._cs.halted)

    @halted.setter
    def halted(self, v):
        self._cs.halted = int(bool(v))

    @property
    def r(self):
        return self._cs.r

    @r.setter
    def r(self, v):
        for i, x in enumerate(v):
            self._cs.r[i] = x & MASK

    @property
    def bank(self):
        return self._cs.bank

    @bank.setter
    def bank(self, v):
        for i, x in enumerate(v):
            self._cs.bank[i] = x & 0x1FF

    @property
    def sdram_wait_r(self):
        return self._cs.wait_r

    @sdram_wait_r.setter
    def sdram_wait_r(self, v):
        self._cs.wait_r = v

    @property
    def sdram_wait_w(self):
        return self._cs.wait_w

    @sdram_wait_w.setter
    def sdram_wait_w(self, v):
        self._cs.wait_w = v

    @property
    def history(self):
        """Les 64 derniers PC exécutés (le plus récent en dernier), comme IM1.history."""
        cs = self._cs
        n = min(cs.hist_cnt, 64)
        return [cs.hist[(cs.hist_cnt - n + i) & 63] for i in range(n)]

    @history.setter
    def history(self, v):
        self._cs.hist_cnt = 0

    @property
    def timing(self):
        return self._timing

    @timing.setter
    def timing(self, t):
        """'actuel', 'nouveau', 'nouveau_saut2' ou un dictionnaire de TIMING_CHAMPS (durées totales en cycles, au moins 1). Remet les autres réglages du
        cœur à leur défaut (voir regler_coeur) et vide les caches."""
        self.regler_coeur(t)

    def regler_coeur(self, timing='actuel', isa12=None, cache=None, exec_sdram=None, cache_miss=None):
        """Comme IM1.regler_coeur, et donne les durées au C."""
        super().regler_coeur(timing, isa12, cache, exec_sdram, cache_miss)
        d = self.nv if self.nv is not None else TIMINGS['actuel']
        for n in TIMING_CHAMPS:
            setattr(self._cs, 't_' + n, d[n])

    @property
    def idle_actif(self):
        return bool(self._cs.idle_on)

    @idle_actif.setter
    def idle_actif(self, v):
        self._cs.idle_on = int(bool(v))
        self._cs.tr_valid = 0
        self._cs.pv_ok = 0

    @property
    def instr_sautees(self):
        """Instructions ajoutées d'un coup par les attentes actives (statistique)."""
        return self._cs.n_skipped_instr

    # ---- exécution ----
    def _sync_gfx(self):
        """Dit au C quelles écritures doivent passer par la carte graphique (même décision que GfxCard.sends), et lui donne la carte rapide."""
        cs, g = self._cs, self.gfx
        self._sync_io()
        if g is None:
            cs.g_present = cs.g_vram = cs.g_attr = cs.g_win = cs.g_mwin = 0
            cs.gfx = None
            return
        pres = bool(getattr(g, 'present', True))
        mir = getattr(g, 'mirror', 7)
        cs.g_present = int(pres)
        cs.g_vram = int(pres and bool(mir & 1))
        cs.g_attr = int(pres and bool(mir & 2))
        cs.g_mwin = int(pres and bool(mir & 4))
        cs.g_win = int(bool(getattr(g, 'win', True)))
        cs.g_fb0 = getattr(g, 'fb_bank0', 504)
        if hasattr(g, 'sync_c'):
            g.sync_c()
            cs.gfx = ctypes.addressof(g._gc)
        else:
            cs.gfx = None

    def _sync_io(self):
        """UART et SD : ce que le C lit sans repasser par Python (UART_STAT, SD_STATUS)."""
        cs = self._cs
        cs.uart_busy = self.uart_busy_until
        cs.sd_busy = self.sd_busy_until
        cs.uart_rx_n = len(self.uart_rx)

    def run(self, max_instr=1 << 60, until_cycle=1 << 62, stop=None):
        """Exécute au plus max_instr instructions, et s'arrête dès que `cycles` atteint until_cycle : même résultat qu'une boucle de step() qui
        teste `instr` et `cycles` entre deux instructions. Lève Halt si le processeur s'arrête (instruction réservée).
        stop : fonction sans argument, appelée après chaque instruction qui est passée par Python (lecture ou écriture d'un registre d'E/S,
        écriture surveillée, accès à la carte graphique) ; si elle rend vrai, run() rend la main tout de suite, à la limite d'une instruction
        comme step() (de quoi attendre « l'UART a répondu » sans repasser par Python à chaque instruction)."""
        cs, L = self._cs, lib()
        if cs.halted:
            raise Halt(f'HALT à {cs.pc:04X}')
        self._sync_gfx()
        cs.tr_valid = cs.pv_ok = 0                        # entre deux run(), Python a pu tout changer (touches, UART, souris…) : on repart de zéro
        lim_i = min(cs.instr + max_instr, 1 << 62)
        run, fin, pp = L.im1r_run, L.im1r_finish_read, self._pp
        read, write = IM1.read, IM1.write
        while True:
            ev = run(pp, lim_i, until_cycle)
            if ev == 0:
                return
            if ev == 2:
                a = cs.ev_addr
                fin(pp, read(self, a))
                if 0xF0A0 <= a <= 0xF0BF:
                    self._sync_gfx()
                else:
                    self._sync_io()
            elif ev == 3:
                a = cs.ev_addr
                npc = cs.pc
                cs.pc = (npc - 1) & MASK                  # comme IM1.step : pendant l'écriture, pc est encore celui du SW
                write(self, a, cs.ev_val)
                cs.pc = npc
                if 0xF0A0 <= a <= 0xF0BF or 0xF010 <= a <= 0xF017:
                    self._sync_gfx()                      # GFX_WIN, GFX_MIRROR, registres vidéo… ont pu changer
                else:
                    self._sync_io()
            elif ev == 4:
                self._idle()
                continue
            else:
                raise Halt(f'HALT/instruction réservée {cs.halt_ir:04X} à {cs.pc:04X}')
            if stop is not None:
                if stop():
                    return
                self._sync_gfx()                          # stop() a pu toucher à tout

    def step(self):
        self.run(1)

    # ---- attentes actives ----
    def _prochain_changement(self, addr, t, val):
        """Premier cycle > t où la lecture du registre `addr` pourrait rendre autre chose que `val` (ou changer l'état de la machine) : un
        MINORANT SÛR (le vrai changement ne vient pas avant) ; None = jamais (tant que le programme n'écrit pas) ; PAS_DE_SAUT = ne pas sauter."""
        r = addr & 0xFF
        if r == 0x20:
            q = t * 1000 // self.clk_hz
            return -(-((q + 1) * self.clk_hz) // 1000)
        if r == 0x14:
            return VFRAME_FIRST if t < VFRAME_FIRST else VFRAME_FIRST + ((t - VFRAME_FIRST) // FRAME_CYCLES + 1) * FRAME_CYCLES
        if r == 0x15:
            return FB_LINE0 if t < FB_LINE0 else FB_LINE0 + ((t - FB_LINE0) // FRAME_CYCLES + 1) * FRAME_CYCLES
        if r == 0x40:
            return self.uart_busy_until if t < self.uart_busy_until else None
        if r == 0x52:
            return self.sd_busy_until if t < self.sd_busy_until else None
        if 0x80 <= r <= 0x8A and self.key is not None:
            kb = self.key.busy_until
            return kb if kb is not None and t < kb else None
        g = self.gfx
        if g is not None and (0xA0 <= r <= 0xBF or r == 0xF0):
            if r == 0xF0 or not g.present:
                return None
            if g.log is not None or g.bad_every or g.mute or g.ad_stuck:
                return PAS_DE_SAUT
            n = r - 0xA0
            if n == 1:
                return self._gfx_prochain(t, vblank=True, moteur=True, autotest=True)
            if n == 2:
                return self._gfx_prochain(t, moteur=True)
            if n == 4:
                return self._gfx_prochain(t, vframe=True)
            if n in (10, 11):                         # BASE_H / BASE_L : changent quand le moteur exécute un SWAP
                return self._gfx_prochain(t, moteur=True)
            return None
        return None

    def _gfx_prochain(self, t, vblank=False, vframe=False, moteur=False, autotest=False):
        """Premier cycle > t où un registre de la carte peut changer sans écriture du CPU (None : jamais)."""
        g = self.gfx
        c = []
        if (vblank or vframe) and g.etape >= 2:
            b = gfx_model.scan_times(g.fmt)[0]
            ph = (t + g.vf_phase) % FRAME_CYCLES
            c.append(t + (b - ph if ph < b else FRAME_CYCLES - ph + b))   # début du prochain blanking (GFX_VFRAME, GFX_STAT[6], [3])
            if vblank and ph >= b:
                c.append(t + (FRAME_CYCLES - ph))                          # fin du blanking : GFX_STAT[6] retombe
        if moteur and g.etape >= 5 and g.moteur_actif:
            if g.cur_end > t:
                # arrondi vers le HAUT : une lecture se fait à un cycle entier, la première qui voit la fin est à ceil(cur_end). (Vers le bas,
                # une fin à moins d'un cycle, 6574981,88 pour t = 6574981, était jetée par « x > t » plus bas : « jamais », et l'attente sautait trop loin.)
                c.append(math.ceil(g.cur_end))
            q = g.cmds
            if q:
                n = gfx_card.longueurs_etape(g.etape).get(q[0][1] >> 8, 1)
                if len(q) >= n:
                    c.append(math.ceil(max(g.eng_t, q[n - 1][0])))
        if autotest and g.etape >= 3:
            if t < g.st_end:
                c.append(g.st_end)
            if g.st_err and t < (g.st_start + g.st_end) // 2:
                c.append((g.st_start + g.st_end) // 2)
        c = [x for x in c if x > t]
        return min(c) if c else None

    def _idle(self):
        cs = self._cs
        k, dcyc = cs.idle_kmax, cs.idle_dcyc
        lectures = [(cs.idle_addr[i], cs.idle_t[i], cs.idle_val[i]) for i in range(cs.idle_n)]
        for addr, t, val in lectures:
            tc = self._prochain_changement(addr, t, val)
            if tc is PAS_DE_SAUT:
                k = 0
                break
            if tc is not None:
                k = min(k, -(-(tc - t) // dcyc) - 1)
        if k > 0:
            g = self.gfx
            if g is not None and g.present:           # les lectures sautées auraient compté dans la liaison de la carte graphique
                ts = [t for a, t, v in lectures if 0xF0A0 <= a <= 0xF0BF]
                if ts:
                    g.cnt = (g.cnt + k * len(ts)) & MASK
                    g.sent += k * len(ts)
                    g.now = g.last_act = max(ts) + k * dcyc
                    g._engine(g.now)
        lib().im1r_skip(self._pp, max(k, 0))


class SessionRapide(Session):
    """Session (im1emu.py) sur IM1Rapide : même interface."""

    def __init__(self, hexpath, card=None, symbols=None, ext=None, gfx=None, timing='actuel'):
        self.cpu = IM1Rapide(card, timing=timing)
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

    def run(self, cond, max_instr=20_000_000, exacte=True):
        """Comme Session.run : instruction par instruction (cond peut regarder pc, la mémoire, les cycles…). Avec exacte=False, `cond` n'est
        évaluée qu'APRÈS les instructions qui passent par Python (accès aux registres d'E/S, à la carte graphique, écritures surveillées) :
        exact et bien plus rapide pour les conditions qui ne dépendent que de ce qu'elles changent (UART, file de réception, carte graphique…),
        comme at_prompt ; line(), keys() et wait_prompt() s'en servent."""
        cpu = self.cpu
        if exacte:
            return super().run(cond, max_instr)
        base = cpu.instr
        while not cond():
            n = cpu.instr - base
            if n > max_instr:
                raise TimeoutError('trop long : ' + cpu.dump_state() + '\n' + self.where())
            cpu.run(max_instr + 1 - n, stop=cond)
        return cpu.instr - base

    def wait_prompt(self, max_instr=20_000_000):
        self.run(self.at_prompt, max_instr, exacte=False)

    def line(self, text, max_instr=60_000_000):
        cpu = self.cpu
        start = len(cpu.uart_tx)
        cpu.uart_rx.extend(text.encode('latin-1') + b'\r')
        self.run(lambda: not cpu.uart_rx, max_instr, exacte=False)
        self.run(self.at_prompt, max_instr, exacte=False)
        return bytes(cpu.uart_tx[start:]).decode('utf-8', errors='replace').replace('\r\n', '\n')

    def keys(self, data, max_instr=60_000_000):
        cpu = self.cpu
        cpu.uart_rx.extend(data)
        self.run(lambda: not cpu.uart_rx, max_instr, exacte=False)


# ----------------------------------------------------------------------------------------------
#  La carte graphique : SDRAM plate et moteur 2D en C
# ----------------------------------------------------------------------------------------------
class MoteurRapide(Moteur):
    """gfx_model.Moteur dont CLEAR, FILL_RECT, LINE et BLIT sont faits par le C (mêmes images, mêmes compteurs `compteurs` et `acces`).
    Avec un défaut de SDRAM (sd_alias, sd_dq_stuck) : le calcul de Python."""

    def __init__(self, carte, *a, **kw):
        super().__init__(*a, **kw)
        self._carte = carte
        self._m = carte._flat_addr
        self._L = lib()

    def _c(self):
        c = self._carte
        return not (c.sd_alias or c.sd_dq_stuck)

    def _ajouter(self, k):
        self.compteurs['pix'] += k.pix
        a = self.acces
        a['rafales'] += k.rafales
        a['mots'] += k.mots
        a['pas'] += k.pas

    def _cmd(self, code, p, a):
        if code == gfx_model.C_CLEAR and self._c():
            base, w, h = self.cible
            k = Cnt()
            self._L.m2d_clear(self._m, base, w, h, p, a[0], a[1], self.zbase, ctypes.byref(k))
            self._ajouter(k)
        else:
            super()._cmd(code, p, a)

    def _fill_rect(self, x, y, w, h, c):
        if not self._c():
            return super()._fill_rect(x, y, w, h, c)
        base, W, H = self.cible
        k = Cnt()
        self._L.m2d_fill_rect(self._m, base, W, H, x, y, w, h, c, ctypes.byref(k))
        self._ajouter(k)

    def _line(self, x0, y0, x1, y1, c):
        if not self._c():
            return super()._line(x0, y0, x1, y1, c)
        base, W, H = self.cible
        k = Cnt()
        self._L.m2d_line(self._m, base, W, H, x0, y0, x1, y1, c, ctypes.byref(k))
        self._ajouter(k)

    def _blit(self, transp, sx, sy, w, h, dx, dy, moy=False):
        if self._c():
            sbase, sW, sH = self.source
            tbase, tW, tH = self.cible
            k = Cnt()
            if not self._L.m2d_blit(self._m, sbase, sW, sH, tbase, tW, tH, self.key, sx, sy, w, h, dx, dy, int(bool(transp)), int(bool(moy)),
                                    ctypes.byref(k)):
                self._ajouter(k)
                return
        super()._blit(transp, sx, sy, w, h, dx, dy, moy)


def motif_sdram(inv, alias=0, dq_stuck=None):
    """Le contenu de la SDRAM de la carte après un auto-test (gfx_card._page : motif16 de l'adresse | alias, fils DQ collés), en numpy."""
    a22 = np.arange(SDRAM_WORDS, dtype=np.uint32) | np.uint32(alias)
    a = (a22 >> 1) & 0x1FFFFF
    v = np.where(a22 & 1, (a >> 5) ^ 0x5A3C, (a & 0xFFFF) ^ 0xC3A5).astype(np.uint32)
    v = (v ^ (0xFFFF if inv else 0)) & 0xFFFF
    for n, level in (dq_stuck or {}).items():
        sel = (a22 & 1) == (n >> 4)
        m = np.uint32(1 << (n & 15))
        v = np.where(sel, (v | m) if level else (v & ~m), v)
    return (v & 0xFFFF).astype(np.uint16)


class _Anneau:
    """Une file (comme collections.deque, ce qu'en font gfx_card.py) rangée dans la structure partagée avec le C."""

    def __init__(self, gc, tete, nb, cap, lire, ecrire):
        self.gc, self.tete, self.nb, self.cap, self.lire, self.ecrire = gc, tete, nb, cap, lire, ecrire

    def __len__(self):
        return getattr(self.gc, self.nb)

    def __bool__(self):
        return getattr(self.gc, self.nb) > 0

    def __getitem__(self, i):
        n = len(self)
        if i < 0:
            i += n
        if not 0 <= i < n:
            raise IndexError('anneau : indice hors limites')
        return self.lire((getattr(self.gc, self.tete) + i) % self.cap)

    def __iter__(self):
        return (self[i] for i in range(len(self)))

    def popleft(self):
        if not len(self):
            raise IndexError('pop from an empty deque')
        h = getattr(self.gc, self.tete)
        r = self.lire(h % self.cap)
        setattr(self.gc, self.tete, h + 1)
        setattr(self.gc, self.nb, len(self) - 1)
        return r

    def append(self, x):
        n = len(self)
        if n >= self.cap:
            raise OverflowError('anneau plein')
        self.ecrire((getattr(self.gc, self.tete) + n) % self.cap, x)
        setattr(self.gc, self.nb, n + 1)

    def clear(self):
        setattr(self.gc, self.tete, 0)
        setattr(self.gc, self.nb, 0)


def _entier(nom):
    return property(lambda self: getattr(self._gc, nom), lambda self, v: setattr(self._gc, nom, v))


class GfxCardRapide(GfxCard):
    """gfx_card.GfxCard avec : une SDRAM plate (self._flat, 4 M mots que le C connaît) ; le moteur 2D en C ; et le pont du CPU vers la carte
    (FIFO des écritures postées, FIFO de commandes, GFX_CMD, VRAM miroir, GFX_STAT / FREE / VFRAME / CNT / ID) qui vit dans une structure
    partagée avec im1rapide.c : le cœur en C fait lui-même ces écritures et ces lectures tant que le moteur n'a pas de commande à lancer
    (alors c'est Python, GfxCard._packet, qui fait le même travail). Mêmes arguments que GfxCard.
    Le contenu initial de la SDRAM est calculé en bloc (numpy) au lieu de page par page à la demande : même contenu, avec les défauts
    de SDRAM donnés à la construction (sd_dq_stuck, sd_alias) ; un défaut changé APRÈS coup n'agit sur le contenu qu'à l'auto-test suivant."""

    cnt, sent, now, arrive, lost, lost_flag, fifo_max, n_mirror = (_entier(n) for n in ('cnt', 'sent', 'now', 'arrive', 'lost', 'lost_flag', 'fifo_max', 'n_mirror'))

    def __init__(self, *args, **kw):
        lib()
        self._flat = (ctypes.c_uint16 * SDRAM_WORDS)()
        self._flat_addr = ctypes.addressof(self._flat)
        self._vues = [(ctypes.c_uint16 * WIN_WORDS).from_buffer(self._flat, 2 * WIN_WORDS * i) for i in range(SDRAM_WORDS // WIN_WORDS)]
        self._gc = GfxC()
        self._vram = tableau(0x0C00)
        self._logbuf = (ctypes.c_uint16 * 65536)()
        self._cmd_log = []
        self._gc.vram = ctypes.addressof(self._vram)
        self._gc.log = ctypes.addressof(self._logbuf)
        self._gc.log_cap = 65536
        self._cmds = _Anneau(self._gc, 'cm_h', 'cm_n', GF_CMDS, lambda k: (self._gc.cm_arr[k], self._gc.cm_w[k]),
                             lambda k, x: (self._gc.cm_arr.__setitem__(k, x[0]), self._gc.cm_w.__setitem__(k, x[1])))
        self._ffifo = _Anneau(self._gc, 'fifo_h', 'fifo_n', GF_FIFO, lambda k: self._gc.fifo[k], lambda k, x: self._gc.fifo.__setitem__(k, x))
        if kw.get('fifo_d', 8) > GF_FIFO:
            raise ValueError(f'GfxCardRapide : fifo_d au plus {GF_FIFO}')
        self._clen_etape = None
        super().__init__(*args, **kw)
        self._remplir_motif()

    # ---- l'état partagé avec le C, vu comme des attributs ordinaires ----
    @property
    def last_act(self):
        v = self._gc.last_act
        return None if v < 0 else v

    @last_act.setter
    def last_act(self, v):
        self._gc.last_act = -1 if v is None else v

    @property
    def eng_t(self):
        return self._gc.eng_t

    @eng_t.setter
    def eng_t(self, v):
        self._gc.eng_t = v

    @property
    def cur_end(self):
        return self._gc.cur_end

    @cur_end.setter
    def cur_end(self, v):
        self._gc.cur_end = v

    @property
    def swap_t(self):
        v = self._gc.swap_t
        return None if v != v else v

    @swap_t.setter
    def swap_t(self, v):
        self._gc.swap_t = float('nan') if v is None else float(v)

    @property
    def cmds(self):
        return self._cmds

    @cmds.setter
    def cmds(self, v):
        self._cmds.clear()                  # GfxCard.reset : une FIFO vide

    @property
    def _fifo(self):
        return self._ffifo

    @_fifo.setter
    def _fifo(self, v):
        self._ffifo.clear()

    @property
    def vram(self):
        return self._vram

    @vram.setter
    def vram(self, v):
        self._vram[:] = list(v)

    @property
    def cmd_log(self):
        gc = self._gc
        if gc.log_n:                        # les mots que le C a écrits dans GFX_CMD
            self._cmd_log.extend(self._logbuf[:gc.log_n])
            gc.log_n = 0
        return self._cmd_log

    @cmd_log.setter
    def cmd_log(self, v):
        self._cmd_log = list(v)
        self._gc.log_n = 0

    # méthodes de GfxCard que le C remplace : si une sous-classe ou une instance les change (mutants des tests, mise au point), le C n'y touche plus
    _REMPLACEES = frozenset(('write', 'read', 'io_read', 'sends', '_slot', '_drain', '_packet', '_wire', '_card_write', '_card_read', 'mirror_write',
                             'reg_read', 'reg_write', 'cmd_push', 'stat', 'free', 'vframe', '_vblanks', 'in_vblank', 'display_state', 'fb_shown',
                             'busy', '_engine', '_run', '_t', 'link_stat', 'frame'))
    _CLASSES_SURCHARGEES = {}

    def _surcharge(self):
        cl = type(self)
        if cl not in GfxCardRapide._CLASSES_SURCHARGEES:
            GfxCardRapide._CLASSES_SURCHARGEES[cl] = any(getattr(cl, n, None) is not getattr(GfxCard, n, None) and getattr(cl, n, None) is not getattr(GfxCardRapide, n, None)
                                                         for n in self._REMPLACEES)
        return GfxCardRapide._CLASSES_SURCHARGEES[cl] or not self._REMPLACEES.isdisjoint(self.__dict__)

    def sync_c(self):
        """Donne au C les paramètres de la carte (ce qu'il ne change pas lui-même)."""
        gc = self._gc
        gc.fast = int(not self._surcharge() and bool(self.present) and not self.mute and not self.bad_every and not self.ad_stuck and self.log is None and self._dead_until < 0)
        gc.engine_on = int(self.etape >= 5 and bool(self.moteur_actif))
        gc.fifo_d, gc.bus_wr, gc.rd_wait, gc.etape, gc.vf_phase = self.fifo_d, self.bus_wr, self.rd_wait, self.etape, self.vf_phase
        gc.vb_b = gfx_model.scan_times(self.fmt)[0]
        gc.st_start, gc.st_end, gc.st_err, gc.p720 = self.st_start, self.st_end, int(bool(self.st_err)), int(bool(self.p720))
        gc.vf_base = self.vf_base
        if self._clen_etape != self.etape:
            tab = gfx_card.longueurs_etape(self.etape)
            for k in range(256):
                gc.clen[k] = tab.get(k, 1)
            self._clen_etape = self.etape
        if self.etape >= 8:                  # GFX_STAT[7] : valable jusqu'au blanking suivant
            gc.fb_vb = self._vblanks(self.now)
            gc.fb_val = self.display_state(self.now)[5][5] & 1
            gc.vreg5 = self.vreg[5] & 1

    def _remplir_motif(self):
        np.frombuffer(self._flat, dtype=np.uint16)[:] = motif_sdram(self.st_inv, self.sd_alias, self.sd_dq_stuck)

    def _page(self, pg):
        return self._vues[pg]

    def selftest(self):
        super().selftest()
        self._remplir_motif()

    def local_reset(self, cycles=0):
        super().local_reset(cycles)
        self._remplir_motif()

    def reset(self, cycles=0):
        super().reset(cycles)
        old = self.model
        if old is not None:
            self.model = MoteurRapide(self, old.mem, tri_2d=self.etape >= 6, geo=self.etape >= 7, tex=self.etape >= 9,
                                      transp=self.etape >= 9, ligne_v=self.etape >= 10, tex_mem=old.tex_mem)

    def pixels_f16(self, base, n):
        """n mots de la SDRAM à partir de A16 = base (tableau numpy uint16, sans copie si la zone ne repasse pas par 0)."""
        base &= SDRAM_WORDS - 1
        if not self.sd_alias and base + n <= SDRAM_WORDS:
            return np.frombuffer(self._flat, dtype=np.uint16, count=n, offset=2 * base)
        return np.array(self.sdram_read(base, n), dtype=np.uint16)


_FONTES = {}


def compose(img565, vram, font, palette_rvb, cursor_on, cursor_pos):
    """Image 1280 × 720 RVB 24 bits (tableau numpy 720 × 1280 × 3) : l'image F16 `img565` (uint16, 720 × 1280) avec le texte hérité 80 × 30 par-dessus
    (vram : 2 400 mots au moins ; font : 4 096 octets ; palette_rvb : 16 × 3 octets), ou sans texte si vram est None. Même résultat que
    im1fenetre.texte_par_dessus + lut565 (contrôlé par test_rapide_emu.py)."""
    L = lib()
    out = np.empty((720, 1280, 3), dtype=np.uint8)
    img = np.ascontiguousarray(img565, dtype=np.uint16)
    pv = pf = pp = None
    if vram is not None:
        v = np.ascontiguousarray(np.array(vram[:2400], dtype=np.uint16))
        cle = id(font)
        if cle not in _FONTES:
            _FONTES[cle] = (font, np.ascontiguousarray(np.array(font[:4096], dtype=np.uint8)))       # (font garde l'objet : l'id reste valable)
        f = _FONTES[cle][1]
        p = np.ascontiguousarray(np.array(palette_rvb, dtype=np.uint8).reshape(16, 3))
        pv, pf, pp = v.ctypes.data, f.ctypes.data, p.ctypes.data
    L.im1r_compose(img.ctypes.data, pv, pf, pp, int(bool(cursor_on)), cursor_pos, out.ctypes.data)
    return out

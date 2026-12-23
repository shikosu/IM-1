/* im1rapide.c : cœur rapide de l'émulateur IM-1 (compilé par outils/im1rapide.py, appelé par ctypes).
 *
 * Même comportement que outils/im1emu.py (IM1.step, IM1.read, IM1.write), qui reste LA référence : mêmes mots, mêmes drapeaux, mêmes cycles.
 * Ce fichier fait tout ce qui ne demande pas le reste de l'émulateur : instructions, RAM, VRAM, attributs, extension 0x9000, SDRAM par les
 * deux fenêtres, attentes, cycles, TIMER_MS et VID_FRAME. Tout accès qui doit passer par Python (registres d'E/S, carte graphique) fait
 * SORTIR im1r_run avec un évènement ; Python le traite avec le code existant de IM1 et rappelle im1r_run.
 *
 * Attentes actives : une boucle courte, sans écriture, qui ne fait que relire des registres dépendant du temps, rend la main à Python
 * (EV_IDLE) quand deux tours de suite sont identiques (mêmes registres, mêmes valeurs lues, même durée) ; Python dit combien de tours on
 * peut sauter sans que la valeur lue change, et im1r_skip ajoute leurs cycles et leurs instructions (le programme ne voit aucune différence).
 *
 * Moteur 2D de la carte graphique (CLEAR, FILL_RECT, LINE, BLIT) : mêmes résultats et mêmes compteurs que gfx_model.Moteur.
 */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#define MASK 0xFFFF
#define FRAME_CYCLES 420000LL        /* 800 * 525 */
#define VFRAME_FIRST 384000LL        /* 800 * 480 */

enum { EV_DONE = 0, EV_HALT = 1, EV_READ = 2, EV_WRITE = 3, EV_IDLE = 4 };

typedef struct Cpu {
    /* mémoires (allouées par Python) */
    uint16_t *mem, *vram, *attr, *ext, *sdram;
    uint8_t *watch;                      /* 65 536 octets : 1 = une écriture à cette adresse doit passer par Python (IM1.watch) */
    uint16_t r[8];
    uint16_t bank[2];
    uint16_t hist[64];                   /* 64 derniers PC (anneau) */
    int32_t pc, Z, N, C, V, halted;
    int64_t cycles, instr, hist_cnt, clk_hz;
    int32_t wait_r, wait_w, halt_ir;
    /* durées (cycles) */
    int32_t t_alu, t_lli, t_mul, t_div, t_div0, t_br, t_br_taken, t_jal, t_jalr, t_sw, t_lw_pre, t_lw_post, t_sw_mem;
    /* carte graphique : quelles écritures doivent passer par Python */
    int32_t g_present, g_vram, g_attr, g_win, g_mwin, g_fb0;
    uint8_t io_track[256];               /* 1 = registre d'E/S dont la lecture peut figurer dans une boucle d'attente */
    int32_t idle_on;                     /* 0 = pas de détection de boucles d'attente */
    /* évènement */
    int32_t ev_addr, ev_rd, ev_val, ev_npc;
    int64_t ev_t;
    /* boucle d'attente : suivi du tour en cours */
    int32_t tr_valid, tr_T, tr_B, tr_impure, tr_n;
    uint16_t tr_r[8];
    int32_t tr_flags;
    int64_t tr_i0, tr_c0;
    int32_t tr_addr[4], tr_val[4];
    int64_t tr_t[4];
    /* tour précédent */
    int32_t pv_ok, pv_n, pv_addr[4], pv_val[4];
    int64_t pv_dinstr, pv_dcyc, pv_off[4];
    /* candidat */
    int32_t idle_n, idle_addr[4], idle_val[4], idle_cool, idle_back, idle_len;
    int64_t idle_t[4], idle_dcyc, idle_dinstr, idle_kmax;
    uint16_t idle_pcs[32];
    int64_t n_skipped_instr;             /* statistique : instructions sautées */
    /* registres lus sans passer par Python */
    int64_t uart_busy, sd_busy;          /* uart_busy_until, sd_busy_until */
    int32_t uart_rx_n;                   /* octets en attente dans uart_rx */
    int32_t pad_;
    struct Gfx *gfx;                     /* pont et FIFO de commandes de la carte graphique (NULL : tout passe par Python) */
    int32_t sd_touched, pad2_;           /* la SDRAM a reçu une écriture (IM1.sdram vaut None tant que non) */
    /* nouveau cœur (rapport 03) : ISA v1.2, exécution depuis la SDRAM, caches (étiquettes seulement : le contenu vient toujours de la SDRAM) */
    int64_t wb_until;                    /* cycle où finit l'écriture en attente vers la SDRAM */
    int32_t isa12, cache_on, exec_sdram, cache_miss;
    int32_t ic_tag[256], dc_tag[128];    /* -1 = ligne vide */
    int32_t sw_prec, pad3_;              /* correctifs 2 et 3 : l'instruction d'avant était un SW écrit en BSRAM (t_sw_mem, comme im1emu.py) */
} Cpu;

/* ============================================================================================================================
 *  La carte graphique vue du CPU : le pont (FIFO des écritures postées), la FIFO de commandes, les registres GFX_STAT / GFX_FREE /
 *  GFX_VFRAME / GFX_CNT / GFX_ID. Transcription EXACTE de gfx_card.GfxCard._packet / cmd_push / stat / free / vframe ; Python partage
 *  cette structure (gfx_card est la même, ses attributs cnt, sent, now, cmds, _fifo… la lisent et l'écrivent ici).
 *  Règle : si quelque chose sortirait de ce cas simple (le moteur doit exécuter une commande, défaut injecté, journal plein…), on ne
 *  touche à RIEN et on rend 0 : l'instruction passe alors par Python, qui fait exactement le même travail.
 * ========================================================================================================================== */
#define GF_FIFO 64
#define GF_CMDS 1024
typedef struct Gfx {
    int64_t cnt, sent, now, last_act, arrive, lost, lost_flag, fifo_max, n_mirror;
    double eng_t, cur_end, swap_t;                   /* swap_t : NaN = None */
    int64_t fifo_h, fifo_n, fifo[GF_FIFO];           /* fins des écritures postées (anneau) */
    int64_t cm_h, cm_n, cm_arr[GF_CMDS];             /* FIFO de commandes : cycle d'arrivée et mot */
    uint16_t cm_w[GF_CMDS];
    uint8_t clen[256];                               /* longueur (mots) de chaque commande */
    uint16_t *vram;                                  /* VRAM miroir de la carte (0xC00 mots) */
    uint16_t *log; int64_t log_n, log_cap;           /* mots écrits dans GFX_CMD (cmd_log) */
    /* paramètres (copiés de GfxCard par Python avant chaque run) */
    int64_t fast, engine_on, fifo_d, bus_wr, rd_wait, etape, vf_phase, vb_b, st_start, st_end, st_err, p720, vf_base, fb_vb, fb_val, vreg5;
} Gfx;
int im1r_gfx_sizeof(void) { return (int)sizeof(Gfx); }

#define FRAME_C 420000LL
static inline int64_t fdiv(int64_t a, int64_t b) { int64_t q = a / b; return (a % b != 0 && ((a < 0) != (b < 0))) ? q - 1 : q; }
static inline int64_t g_vblanks(const Gfx *g, int64_t cyc) { int64_t t = cyc + g->vf_phase - g->vb_b; return t >= 0 ? fdiv(t, FRAME_C) + 1 : 0; }
static inline int64_t g_vblanks_d(const Gfx *g, double cyc)
{
    double t = cyc + (double)g->vf_phase - (double)g->vb_b;
    if (t < 0) return 0;
    int64_t q = (int64_t)floor(t / (double)FRAME_C);                /* t // FRAME_CYCLES en flottant, corrigé comme le fait Python (reste dans [0, FRAME_CYCLES[) */
    double rest = t - (double)q * (double)FRAME_C;
    if (rest < 0) q--; else if (rest >= (double)FRAME_C) q++;
    return q + 1;
}

/* Le moteur lancerait-il une commande en `now` ? (GfxCard._engine) */
static inline int g_will_run(const Gfx *g, int64_t now)
{
    if (!g->engine_on || g->cm_n == 0) return 0;
    int n = g->clen[g->cm_w[g->cm_h % GF_CMDS] >> 8];
    if (g->cm_n < n) return 0;
    double start = (double)g->cm_arr[(g->cm_h + n - 1) % GF_CMDS];
    if (g->eng_t > start) start = g->eng_t;
    return start <= (double)now;
}

/* Écriture du CPU vers la carte : cmd = 1 pour GFX_CMD, 0 pour la VRAM miroir (ad = adresse). Rend 1 si c'est fait ; *pcyc = nouveau cycle. */
static int gfx_write(Gfx *g, int cmd, int ad, int v, int64_t *pcyc)
{
    int64_t t = *pcyc, h = g->fifo_h, n = g->fifo_n;
    if (!g->fast) return 0;
    if (cmd && (g->etape < 5 || g->log_n >= g->log_cap)) return 0;
    while (n > 0 && g->fifo[h % GF_FIFO] <= t) { h++; n--; }            /* _slot */
    if (n >= g->fifo_d) { t = g->fifo[h % GF_FIFO]; h++; n--; }
    int64_t last = n ? g->fifo[(h + n - 1) % GF_FIFO] : t;
    int64_t done = (last > t ? last : t) + g->bus_wr;                    /* = self.arrive = fin du paquet */
    if (g_will_run(g, done)) return 0;
    int pushed = 0;
    if (cmd && g->cm_n < GF_CMDS) {
        int64_t i = (g->cm_h + g->cm_n) % GF_CMDS;
        g->cm_arr[i] = done; g->cm_w[i] = (uint16_t)v; g->cm_n++;
        if (g_will_run(g, done)) { g->cm_n--; return 0; }               /* le mot complète une commande qui peut partir : Python */
        pushed = 1;
    }
    /* c'est bon : on valide */
    g->fifo_h = h; g->fifo_n = n;
    g->sent++;
    g->now = g->last_act = t;
    g->cnt = (g->cnt + 1) & 0xFFFF;
    g->arrive = done;
    if (cmd) {
        g->log[g->log_n++] = (uint16_t)v;
        if (pushed) { if (g->cm_n > g->fifo_max) g->fifo_max = g->cm_n; }
        else { g->lost = (g->lost + 1) & 0xFFFF; g->lost_flag = 1; }
    } else {
        g->n_mirror++;
        g->vram[ad - 0x8000] = (uint16_t)v;
    }
    g->fifo[(g->fifo_h + g->fifo_n) % GF_FIFO] = done; g->fifo_n++;
    *pcyc = t;
    return 1;
}

/* Lecture d'un registre de la carte (rr = 0xA0 … 0xBF). Rend 1 si c'est fait : *pcyc = cycle après l'attente, *pval = la valeur. */
static int gfx_read(Gfx *g, int rr, int64_t *pcyc, int *pval)
{
    int r = rr - 0xA0;
    if (!g->fast || !(r == 0 || r == 1 || r == 2 || r == 4 || r == 6)) return 0;
    int64_t t = *pcyc;
    if (g->fifo_n && g->fifo[(g->fifo_h + g->fifo_n - 1) % GF_FIFO] > t) t = g->fifo[(g->fifo_h + g->fifo_n - 1) % GF_FIFO];   /* _drain */
    if (g_will_run(g, t)) return 0;
    int64_t nv = 0;
    int val = 0;
    if (r == 1) {
        val = 1 | ((int)g->p720 << 5);
        nv = g_vblanks(g, t);
        if (g->etape >= 2 && ((t + g->vf_phase) % FRAME_C) >= g->vb_b) val |= 1 << 6;
        if (g->etape >= 3) {
            if (t >= g->st_end) val |= (1 << 8) | (g->st_err ? (1 << 9) : (1 << 4));
            else if (g->st_err && t >= (g->st_start + g->st_end) / 2) val |= 1 << 9;
        }
        if (g->etape >= 4 && g->swap_t == g->swap_t && g_vblanks_d(g, g->swap_t) == nv) val |= 1 << 3;
        if (g->etape >= 5) {
            int busy = g->cm_n > 0 || g->cur_end > (double)t;
            val |= (busy << 1) | ((g->cm_n == 0) << 2) | ((int)g->lost_flag << 10);
        }
        if (g->etape >= 10) val |= 1 << 12;                              /* étape 10 : la carte connaît LINE_V (rapport 04 §2) */
        if (g->etape >= 8) {                                             /* bit 7 : image 4 bits affichée = demandée (valeur en cache jusqu'au blanking suivant) */
            if (nv != g->fb_vb) return 0;
            if (g->fb_val == g->vreg5) val |= 1 << 7;
        }
    } else if (r == 2) val = g->etape >= 5 ? GF_CMDS - (int)g->cm_n : 0;
    else if (r == 4) val = g->etape < 2 ? 0 : (int)((g_vblanks(g, t) - g->vf_base) & 0xFFFF);
    else if (r == 0) val = 0x6F01;
    /* r == 6 : GFX_CNT, compte aussi ce paquet */
    g->fifo_n = 0; g->fifo_h = 0;
    g->sent++;
    g->now = g->last_act = t;
    g->cnt = (g->cnt + 1) & 0xFFFF;
    if (r == 6) val = (int)g->cnt;
    *pcyc = t + g->rd_wait;
    *pval = val;
    return 1;
}

int im1r_sizeof(void) { return (int)sizeof(Cpu); }

static inline void rec_read(Cpu *c, int addr, int64_t t, int val)
{
    if (c->tr_n < 4) {
        c->tr_addr[c->tr_n] = addr;
        c->tr_t[c->tr_n] = t;
        c->tr_val[c->tr_n] = val;
        c->tr_n++;
    } else {
        c->tr_impure = 1;
    }
}

static inline int muldiv(int fn, int a, int b)
{
    int sa = (a & 0x8000) ? a - 0x10000 : a;
    int sb = (b & 0x8000) ? b - 0x10000 : b;
    if (fn == 0) return (int)(((int64_t)a * b) & MASK);
    if (fn == 1) return (int)((((int64_t)a * b) >> 16) & MASK);
    if (fn == 2) return (int)((((int64_t)sa * sb) >> 16) & MASK);
    if (b == 0) return (fn == 4 || fn == 6) ? MASK : a;
    if (fn == 4) return (a / b) & MASK;
    if (fn == 5) return (a % b) & MASK;
    int q = abs(sa) / abs(sb);
    if ((sa < 0) != (sb < 0)) q = -q;
    if (fn == 6) return q & MASK;
    return (sa - q * sb) & MASK;
}

/* Les caches du nouveau cœur (IM1._ic_cout, _dc_lecture, _dc_ecriture, _attend_ecriture : même règle). `real` = adresse réelle en SDRAM (22 bits). */
static inline void wb_wait(Cpu *c, int64_t *cy) { if (*cy < c->wb_until) *cy = c->wb_until; }

static inline void ic_cost(Cpu *c, int64_t *cy, int real)            /* instruction lue dans la SDRAM */
{
    if (!c->cache_on) { *cy += c->wait_r; return; }
    int line = real >> 3, i = line & 255, t = line >> 8;
    if (c->ic_tag[i] != t) { wb_wait(c, cy); c->ic_tag[i] = t; *cy += c->cache_miss; }
}

static inline void dc_read_cost(Cpu *c, int64_t *cy, int real)       /* donnée lue dans une fenêtre SDRAM */
{
    if (!c->cache_on) { *cy += c->wait_r; return; }
    int line = real >> 3, i = line & 127, t = line >> 7;
    if (c->dc_tag[i] != t) { wb_wait(c, cy); c->dc_tag[i] = t; *cy += c->cache_miss; }
}

static inline void dc_write_cost(Cpu *c, int64_t *cy, int real)      /* donnée écrite dans une fenêtre SDRAM */
{
    if (!c->cache_on) { *cy += c->wait_w; return; }
    wb_wait(c, cy);
    c->wb_until = *cy + c->wait_w;
    int line = real >> 3, i = line & 255, t = line >> 8;
    if (c->ic_tag[i] == t) c->ic_tag[i] = -1;
}

/* Exécute jusqu'à lim_i instructions au total (c->instr) ou lim_c cycles (c->cycles), ou jusqu'à un évènement. */
int im1r_run(Cpu *c, int64_t lim_i, int64_t lim_c)
{
    uint16_t *mem = c->mem, *vram = c->vram, *attr = c->attr, *ext = c->ext, *sdram = c->sdram;
    uint16_t r[8];
    memcpy(r, c->r, sizeof r);
    int pc = c->pc, Z = c->Z, N = c->N, C = c->C, V = c->V;
    int64_t cycles = c->cycles, instr = c->instr, hc = c->hist_cnt;
    const int idle_on = c->idle_on;
    int ret = EV_DONE;

#define SAVE() do { memcpy(c->r, r, sizeof r); c->pc = pc; c->Z = Z; c->N = N; c->C = C; c->V = V; \
                    c->cycles = cycles; c->instr = instr; c->hist_cnt = hc; } while (0)

    if (c->halted) return EV_HALT;
    while (instr < lim_i && cycles < lim_c) {
        int ir, absente = 0;
        if (pc < 0x8000) ir = mem[pc];
        else if (pc >= 0x9000 && pc < 0xA000) ir = ext[pc - 0x9000];
        else if (c->exec_sdram && pc >= 0xC000 && pc < 0xE000) {       /* nouveau cœur : le PC dans la fenêtre 1 de la SDRAM */
            int real = ((int)c->bank[1] << 13) | (pc & 0x1FFF);
            int64_t c0 = cycles;
            ic_cost(c, &cycles, real);
            absente = cycles != c0;
            ir = sdram[real];
        } else ir = mem[pc & 0x7FFF];
        c->hist[hc & 63] = (uint16_t)pc;
        hc++;
        int npc = (pc + 1) & MASK;
        int op = ir >> 12, rd = (ir >> 9) & 7, rs1 = (ir >> 6) & 7, rs2 = (ir >> 3) & 7, fn = ir & 7;
        int x_ad = -1;
        if (op == 13 && c->isa12 && fn <= 1) { x_ad = (r[rs1] + r[rs2]) & MASK; op = fn ? 3 : 2; }   /* ISA v1.2 : LWX (fn 0) = LW, SWX (fn 1) = SW, adresse rs1 + rs2 */
        instr++;
        {   /* correctifs 2 et 3 : LW / LWX / SW / SWX juste après un SW écrit en BSRAM : t_sw_mem cycles d'attente (sauf ligne d'instructions absente) */
            int sp = c->sw_prec;
            c->sw_prec = 0;
            if (sp && !absente && (op == 2 || op == 3)) cycles += c->t_sw_mem;
        }
        switch (op) {
        case 0: case 1: {
            int a = r[rs1], b, f, y, cc = 0, vv = 0;
            if (op == 0) { b = r[rs2]; f = fn; }
            else { b = (ir & 0x3F) | ((ir & 0x20) ? 0xFFC0 : 0); f = 0; }
            switch (f) {
            case 0: { int s = a + b; y = s & MASK; cc = s >> 16;
                      vv = ((a >> 15) == (b >> 15)) && ((y >> 15) != (a >> 15)); break; }
            case 1: { int d = a - b; y = d & MASK; cc = d < 0;
                      vv = ((a >> 15) != (b >> 15)) && ((y >> 15) != (a >> 15)); break; }
            case 2: y = a & b; break;
            case 3: y = a | b; break;
            case 4: y = a ^ b; break;
            case 5: y = (a << (b & 15)) & MASK; break;
            case 6: y = a >> (b & 15); break;
            default: { int sa = (a & 0x8000) ? a - 0x10000 : a; y = (sa >> (b & 15)) & MASK; break; }
            }
            if (rd) r[rd] = (uint16_t)y;
            Z = (y == 0); N = y >> 15; C = cc; V = vv;
            pc = npc;
            cycles += c->t_alu;
            break;
        }
        case 2: {                                            /* LW */
            int off = (ir & 0x3F) | ((ir & 0x20) ? 0xFFC0 : 0);
            int ad = x_ad >= 0 ? x_ad : (r[rs1] + off) & MASK;
            int val;
            cycles += c->t_lw_pre;
            if (ad < 0x8000) val = mem[ad];
            else if (ad < 0x9000) {
                int o = ad - 0x8000;
                if (o >= 0x0C00 && o < 0x0D80) val = attr[o - 0x0C00];
                else val = o < 0x0C00 ? vram[o] : 0;
            } else if (ad < 0xA000) val = ext[ad - 0x9000];
            else if (ad < 0xE000) {
                int real = ((int)c->bank[(ad >> 14) & 1] << 13) | (ad & 0x1FFF);
                dc_read_cost(c, &cycles, real);
                val = sdram[real];
            } else if ((ad >> 8) == 0xF0) {
                int rr = ad & 0xFF;
                if (rr == 0x20) {                            /* TIMER_MS */
                    val = (int)((cycles * 1000 / c->clk_hz) & MASK);
                    if (idle_on) rec_read(c, ad, cycles, val);
                } else if (rr == 0x14) {                     /* VID_FRAME */
                    val = cycles < VFRAME_FIRST ? 0 : (int)(((cycles - VFRAME_FIRST) / FRAME_CYCLES + 1) & MASK);
                    if (idle_on) rec_read(c, ad, cycles, val);
                } else if (rr == 0x40) {                     /* UART_STAT : prêt (bit 1) et octet reçu (bit 0) */
                    val = (cycles >= c->uart_busy ? 2 : 0) | (c->uart_rx_n ? 1 : 0);
                    if (idle_on) rec_read(c, ad, cycles, val);
                } else if (rr == 0x52) {                     /* SD_STATUS : occupée */
                    val = cycles < c->sd_busy ? 1 : 0;
                    if (idle_on) rec_read(c, ad, cycles, val);
                } else {
                    int ok = 0;
                    if (c->gfx && (rr & 0xE0) == 0xA0) {
                        int64_t t0 = cycles;
                        ok = gfx_read(c->gfx, rr, &t0, &val);
                        if (ok) {
                            if (idle_on) rec_read(c, ad, cycles, val);   /* l'instant noté est celui de l'appel de read() (avant l'attente de la carte) */
                            cycles = t0;
                        }
                    }
                    if (!ok) {
                        c->ev_addr = ad; c->ev_rd = rd; c->ev_npc = npc; c->ev_t = cycles;
                        SAVE();
                        return EV_READ;
                    }
                }
            } else if (ad < 0xF000 && c->g_win) {            /* fenêtre sur la SDRAM de la carte graphique */
                c->ev_addr = ad; c->ev_rd = rd; c->ev_npc = npc; c->ev_t = cycles;
                SAVE();
                return EV_READ;
            } else val = 0;
            if (rd) r[rd] = (uint16_t)val;
            cycles += c->t_lw_post;
            pc = npc;
            break;
        }
        case 3: {                                            /* SW */
            int off = (ir & 0x3F) | ((ir & 0x20) ? 0xFFC0 : 0);
            int ad = x_ad >= 0 ? x_ad : (r[rs1] + off) & MASK;
            int v = r[rd];
            cycles += c->t_sw;
            c->sw_prec = ad >= 0x0F00 && ad < 0x9000;
            pc = npc;
            c->tr_impure = 1;
            int py = c->watch[ad];
            if (!py) {
                if (ad < 0x8000) { if (ad >= 0x0F00) mem[ad] = (uint16_t)v; }
                else if (ad < 0x9000) {
                    int o = ad - 0x8000;
                    if (o < 0x0C00) {
                        vram[o] = (uint16_t)v;
                        if (c->g_vram) {
                            int64_t t0 = cycles;
                            if (c->gfx && gfx_write(c->gfx, 0, ad, v, &t0)) cycles = t0; else py = 1;
                        }
                    }
                    else if (o < 0x0D80) { if (c->g_attr) py = 1; else attr[o - 0x0C00] = (uint16_t)v; }
                    else { /* rien */ }
                } else if (ad < 0xA000) { /* extension : protégée en écriture */ }
                else if (ad < 0xE000) {
                    int bk = c->bank[(ad >> 14) & 1];
                    if (c->g_mwin && (((bk - c->g_fb0) & 0x1FF) < 4)) py = 1;
                    else { int real = (bk << 13) | (ad & 0x1FFF); dc_write_cost(c, &cycles, real); sdram[real] = (uint16_t)v; c->sd_touched = 1; }
                } else if ((ad >> 8) == 0xF0) {
                    py = 1;
                    if (ad == 0xF0A3 && c->gfx) {
                        int64_t t0 = cycles;
                        if (gfx_write(c->gfx, 1, ad, v, &t0)) { cycles = t0; py = 0; }
                    }
                }
                else if (ad < 0xF000 && c->g_win) py = 1;
            }
            if (py) {
                c->ev_addr = ad; c->ev_val = v;
                SAVE();
                return EV_WRITE;
            }
            break;
        }
        case 4:                                              /* LLI */
            if (rd) r[rd] = (uint16_t)(ir & 0xFF);
            pc = npc; cycles += c->t_lli;
            break;
        case 5:                                              /* LUI */
            if (rd) r[rd] = (uint16_t)(((ir & 0xFF) << 8) | (r[rd] & 0xFF));
            pc = npc; cycles += c->t_lli;
            break;
        case 6: {                                            /* Bcc */
            int take;
            switch (rd) {
            case 0: take = 1; break;
            case 1: take = Z; break;
            case 2: take = !Z; break;
            case 3: take = N ^ V; break;
            case 4: take = !(N ^ V); break;
            case 5: take = C; break;
            case 6: take = !C; break;
            default: take = (!Z) && !(N ^ V); break;
            }
            int off = ir & 0x1FF;
            if (off & 0x100) off |= 0xFE00;
            if (!take) { pc = npc; cycles += c->t_br; break; }
            cycles += c->t_br_taken;
            int tgt = (npc + off) & MASK;
            int bpc = pc;
            pc = tgt;
            if (idle_on && tgt <= bpc && bpc - tgt < 32) {   /* fin d'un tour d'une petite boucle */
                int same = 0;
                int64_t dinstr = instr - c->tr_i0, dcyc = cycles - c->tr_c0;
                if (c->tr_valid && c->tr_T == tgt && c->tr_B == bpc) {
                    same = !c->tr_impure && dinstr <= 32;
                    if (same) {
                        for (int i = 1; i < 8; i++) if (r[i] != c->tr_r[i]) { same = 0; break; }
                        if (same && c->tr_flags != ((Z << 3) | (N << 2) | (C << 1) | V)) same = 0;
                    }
                }
                int cand = 0;
                if (same) {
                    if (c->pv_ok && c->pv_dinstr == dinstr && c->pv_dcyc == dcyc && c->pv_n == c->tr_n) {
                        cand = 1;
                        for (int i = 0; i < c->tr_n; i++)
                            if (c->pv_addr[i] != c->tr_addr[i] || c->pv_val[i] != c->tr_val[i] || c->pv_off[i] != c->tr_t[i] - c->tr_c0) { cand = 0; break; }
                    }
                    c->pv_ok = 1; c->pv_dinstr = dinstr; c->pv_dcyc = dcyc; c->pv_n = c->tr_n;
                    for (int i = 0; i < c->tr_n; i++) {
                        c->pv_addr[i] = c->tr_addr[i]; c->pv_val[i] = c->tr_val[i]; c->pv_off[i] = c->tr_t[i] - c->tr_c0;
                    }
                } else c->pv_ok = 0;
                if (cand) {
                    /* nombre de tours qu'on peut sauter sans dépasser les limites de ce run */
                    int64_t ki = (lim_i - instr) / dinstr;
                    int64_t kc = lim_c > cycles ? (lim_c - cycles - 1) / dcyc : 0;
                    int64_t k = ki < kc ? ki : kc;
                    if (c->idle_cool > 0) { c->idle_cool--; cand = 0; }
                    else if (k < 2) cand = 0;
                    else {
                        c->idle_n = c->tr_n;
                        for (int i = 0; i < c->tr_n; i++) { c->idle_addr[i] = c->tr_addr[i]; c->idle_val[i] = c->tr_val[i]; c->idle_t[i] = c->tr_t[i]; }
                        c->idle_dcyc = dcyc; c->idle_dinstr = dinstr; c->idle_kmax = k; c->idle_len = (int)dinstr;
                        for (int i = 0; i < dinstr; i++) c->idle_pcs[i] = c->hist[(hc - dinstr + i) & 63];
                    }
                }
                /* nouveau tour */
                c->tr_valid = 1; c->tr_T = tgt; c->tr_B = bpc; c->tr_impure = 0; c->tr_n = 0;
                memcpy(c->tr_r, r, sizeof r);
                c->tr_flags = (Z << 3) | (N << 2) | (C << 1) | V;
                c->tr_i0 = instr; c->tr_c0 = cycles;
                if (cand) { SAVE(); return EV_IDLE; }
            }
            break;
        }
        case 7: {                                            /* JAL */
            int off = ir & 0xFFF;
            if (off & 0x800) off |= 0xF000;
            r[7] = (uint16_t)npc;
            pc = (npc + off) & MASK;
            cycles += c->t_jal;
            c->tr_impure = 1;
            break;
        }
        case 8: {                                            /* JALR */
            int off = (ir & 0x3F) | ((ir & 0x20) ? 0xFFC0 : 0);
            int tgt = (r[rs1] + off) & MASK;
            if (rd) r[rd] = (uint16_t)npc;
            pc = tgt;
            cycles += c->t_jalr;
            c->tr_impure = 1;
            break;
        }
        case 10:
            if (fn != 3) {
                int a = r[rs1], b = r[rs2];
                int y = muldiv(fn, a, b);
                if (fn >= 4) cycles += (b != 0) ? c->t_div : c->t_div0; else cycles += c->t_mul;
                if (rd) r[rd] = (uint16_t)y;
                pc = npc;
                break;
            }
            goto reserved;                                   /* instruction réservée */
        case 14:                                             /* ISA v1.2 : SLLI (00), SRLI (01), SRAI (10) ; n = bits 3:0 ; Z et N, C = V = 0 */
            if (c->isa12 && ((ir >> 4) & 3) != 3) {
                int a = r[rs1], n = ir & 15, k = (ir >> 4) & 3, y;
                if (k == 0) y = (a << n) & MASK;
                else if (k == 1) y = a >> n;
                else y = (((a & 0x8000) ? a - 0x10000 : a) >> n) & MASK;
                if (rd) r[rd] = (uint16_t)y;
                Z = (y == 0); N = y >> 15; C = 0; V = 0;
                pc = npc;
                cycles += c->t_alu;
                break;
            }
            goto reserved;
        default:
        reserved:
            c->halted = 1;
            c->halt_ir = ir;
            cycles += c->t_alu;
            ret = EV_HALT;
            goto fin;
        }
    }
fin:
    SAVE();
    return ret;
#undef SAVE
}

/* Fin d'une lecture traitée par Python : valeur val rangée dans le registre de destination. */
void im1r_finish_read(Cpu *c, int val)
{
    val &= MASK;
    if (c->ev_rd) c->r[c->ev_rd] = (uint16_t)val;
    c->cycles += c->t_lw_post;
    c->pc = c->ev_npc;
    int a = c->ev_addr;
    if ((a >> 8) == 0xF0) {
        if (c->io_track[a & 0xFF]) rec_read(c, a, c->ev_t, val);
        else c->tr_impure = 1;
    } else c->tr_impure = 1;
}

/* Saute k tours de la boucle candidate (k = 0 : on ne saute pas ; la détection attend un peu avant de redemander). */
void im1r_skip(Cpu *c, int64_t k)
{
    if (k <= 0) {
        if (c->idle_back < 1) c->idle_back = 1;
        c->idle_cool = c->idle_back;
        c->idle_back = c->idle_back < 4096 ? c->idle_back * 2 : 4096;
        return;
    }
    int64_t n = k * c->idle_dinstr;
    c->idle_back = 1;
    c->cycles += k * c->idle_dcyc;
    c->instr += n;
    c->tr_i0 += n;
    c->tr_c0 += k * c->idle_dcyc;
    c->n_skipped_instr += n;
    /* anneau des PC : la suite des 64 derniers = le motif du tour répété */
    uint16_t tmp[64];
    int64_t tot = n < 64 ? n : 64;
    int64_t keep = 64 - tot;                              /* anciennes entrées gardées */
    for (int64_t i = 0; i < keep; i++) tmp[i] = c->hist[(c->hist_cnt - keep + i) & 63];
    for (int64_t i = 0; i < tot; i++) tmp[keep + i] = c->idle_pcs[(int)(((n - tot + i) % c->idle_dinstr))];
    c->hist_cnt += n;
    for (int i = 0; i < 64; i++) c->hist[(c->hist_cnt - 64 + i) & 63] = tmp[i];
    c->pv_ok = 1;
}

/* ============================================================================================================================
 *  Moteur 2D de la carte graphique : mêmes résultats que gfx_model.Moteur (CLEAR, FILL_RECT, LINE, BLIT)
 * ========================================================================================================================== */
#define A16 0x3FFFFFLL

typedef struct { int64_t pix, rafales, mots, pas; } Cnt;

static inline void raf(Cnt *k, int64_t a, int64_t n)
{
    a &= A16;
    k->rafales += ((a + n - 1) / 128) - (a / 128) + 1;
    k->mots += n;
}

static void fill(uint16_t *m, int64_t a, int64_t n, uint16_t v)
{
    a &= A16;
    if (a + n <= A16 + 1) { for (int64_t i = 0; i < n; i++) m[a + i] = v; return; }
    int64_t k = A16 + 1 - a;
    for (int64_t i = 0; i < k; i++) m[a + i] = v;
    for (int64_t i = 0; i < n - k; i++) m[i] = v;
}

static void getw(const uint16_t *m, int64_t a, int64_t n, uint16_t *out)
{
    a &= A16;
    for (int64_t i = 0; i < n; i++) out[i] = m[(a + i) & A16];
}

static void putw(uint16_t *m, int64_t a, int64_t n, const uint16_t *in)
{
    a &= A16;
    for (int64_t i = 0; i < n; i++) m[(a + i) & A16] = in[i];
}

void m2d_clear(uint16_t *m, int64_t base, int64_t w, int64_t h, int p, int c0, int c1, int64_t zbase, Cnt *k)
{
    int64_t n = w * h;
    if (n > A16 + 1) n = A16 + 1;
    if (n <= 0) return;
    if (p & 1) { fill(m, base, n, (uint16_t)c0); raf(k, base, n); k->pix += n; }
    if (p & 2) { fill(m, zbase, n, (uint16_t)c1); raf(k, zbase, n); k->pix += n; }
}

void m2d_fill_rect(uint16_t *m, int64_t base, int64_t W, int64_t H, int64_t x, int64_t y, int64_t w, int64_t h, int c, Cnt *k)
{
    if (w <= 0 || h <= 0) return;
    int64_t x0 = x > 0 ? x : 0, x1 = x + w < W ? x + w : W;
    int64_t y0 = y > 0 ? y : 0, y1 = y + h < H ? y + h : H;
    if (x0 >= x1 || y0 >= y1) return;
    int64_t n = x1 - x0;
    for (int64_t yy = y0; yy < y1; yy++) {
        int64_t a = base + yy * W + x0;
        fill(m, a, n, (uint16_t)c);
        raf(k, a, n);
    }
    k->pix += n * (y1 - y0);
}

void m2d_line(uint16_t *m, int64_t base, int64_t W, int64_t H, int64_t x0, int64_t y0, int64_t x1, int64_t y1, int c, Cnt *k)
{
    int64_t dx = x1 > x0 ? x1 - x0 : x0 - x1;
    int64_t sx = x0 < x1 ? 1 : -1;
    int64_t dy = -(y1 > y0 ? y1 - y0 : y0 - y1);
    int64_t sy = y0 < y1 ? 1 : -1;
    int64_t err = dx + dy, pas = 0, ecrits = 0;
    for (;;) {
        pas++;
        if (x0 >= 0 && x0 < W && y0 >= 0 && y0 < H) { m[(base + y0 * W + x0) & A16] = (uint16_t)c; ecrits++; }
        if (x0 == x1 && y0 == y1) break;
        int64_t e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
    }
    k->pas += pas;
    k->pix += ecrits;
}

static inline uint16_t moy565(uint16_t a, uint16_t b) { return (uint16_t)(((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1)); }

/* Rend 0, ou -1 si la copie est trop grande pour la mémoire de travail (Python refait alors le calcul lui-même). */
int m2d_blit(uint16_t *m, int64_t sbase, int64_t sW, int64_t sH, int64_t tbase, int64_t tW, int64_t tH, int key,
             int64_t sx, int64_t sy, int64_t w, int64_t h, int64_t dx, int64_t dy, int transp, int moy, Cnt *k)
{
    if (w <= 0 || h <= 0) return 0;
    int64_t i0 = 0;
    if (-sx > i0) i0 = -sx;
    if (-dx > i0) i0 = -dx;
    int64_t i1 = w;
    if (sW - sx < i1) i1 = sW - sx;
    if (tW - dx < i1) i1 = tW - dx;
    if (i0 >= i1) return 0;
    int64_t n = i1 - i0;
    int64_t nl = 0;
    for (int64_t j = 0; j < h; j++) { int64_t ys = sy + j, yd = dy + j; if (ys >= 0 && ys < sH && yd >= 0 && yd < tH) nl++; }
    if (nl * n > (64LL << 20)) return -1;
    uint16_t *src = (uint16_t *)malloc((size_t)(nl * n + 1) * 2);
    uint16_t *dst = moy ? (uint16_t *)malloc((size_t)(nl * n + 1) * 2) : NULL;
    int64_t *ads = (int64_t *)malloc((size_t)(nl + 1) * 8);
    if (!src || !ads || (moy && !dst)) { free(src); free(dst); free(ads); return -1; }
    int64_t l = 0;
    for (int64_t j = 0; j < h; j++) {
        int64_t ys = sy + j, yd = dy + j;
        if (ys >= 0 && ys < sH && yd >= 0 && yd < tH) {
            int64_t a = sbase + ys * sW + sx + i0;
            int64_t ad = tbase + yd * tW + dx + i0;
            ads[l] = ad;
            getw(m, a, n, src + l * n);
            raf(k, a, n);
            if (moy) { getw(m, ad, n, dst + l * n); raf(k, ad, n); }
            l++;
        }
    }
    int64_t ecrits = 0;
    uint16_t *out = (uint16_t *)malloc((size_t)(n + 1) * 2);
    if (!out) { free(src); free(dst); free(ads); return -1; }
    for (l = 0; l < nl; l++) {
        const uint16_t *v = src + l * n;
        int64_t ad = ads[l];
        raf(k, ad, n);
        if (moy) for (int64_t i = 0; i < n; i++) out[i] = moy565(v[i], dst[l * n + i]);
        else memcpy(out, v, (size_t)n * 2);
        if (!transp) { putw(m, ad, n, out); ecrits += n; continue; }
        int64_t i = 0;
        while (i < n) {
            if (v[i] == key) { i++; continue; }
            int64_t i2 = i;
            while (i2 < n && v[i2] != key) i2++;
            putw(m, ad + i, i2 - i, out + i);
            ecrits += i2 - i;
            i = i2;
        }
    }
    k->pix += ecrits;
    free(src); free(dst); free(ads); free(out);
    return 0;
}

/* ============================================================================================================================
 *  Écran : image F16 1280 x 720 (RGB565) avec, si vram != NULL, le texte hérité 80 x 30 par-dessus (règles de gfx_model.text, 720p)
 * ========================================================================================================================== */
void im1r_compose(const uint16_t *img, const uint16_t *vram, const uint8_t *font, const uint8_t *pal /* 16 x 3 */,
                  int cursor_on, int cursor_pos, uint8_t *out)
{
    for (int y = 0; y < 720; y++) {
        int row = y / 24, k = y % 24;
        int la = (2 * k) / 3, lb = (2 * k + 1) / 3;
        int in_cur = lb >= 14;
        const uint16_t *s = img + (size_t)y * 1280;
        uint8_t *o = out + (size_t)y * 1280 * 3;
        for (int x = 0; x < 1280; x++) {
            int w = s[x];
            int r5 = (w >> 11) & 31, g6 = (w >> 5) & 63, b5 = w & 31;
            uint8_t R = (uint8_t)((r5 << 3) | (r5 >> 2)), G = (uint8_t)((g6 << 2) | (g6 >> 4)), B = (uint8_t)((b5 << 3) | (b5 >> 2));
            if (vram) {
                int col = x >> 4, idx = row * 80 + col;
                int wd = vram[idx];
                int ch = wd & 0xFF;
                int bits = font[ch * 16 + la] | font[ch * 16 + lb];
                if (cursor_on && in_cur && idx == cursor_pos) bits = 0xFF;
                if ((bits >> (7 - ((x & 15) >> 1))) & 1) {
                    const uint8_t *p = pal + 3 * ((wd >> 8) & 15);
                    R = p[0]; G = p[1]; B = p[2];
                }
            }
            o[0] = R; o[1] = G; o[2] = B;
            o += 3;
        }
    }
}

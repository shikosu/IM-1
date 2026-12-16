#!/usr/bin/env python3
# gfx/mutants.py : fautes injectées EXPRÈS dans une copie de la liaison graphique (rapport 16, étape 1), pour vérifier
# que les bancs de tb_glink.v les détectent. Même principe que sdram/mutants.py : chaque « mutant » remplace UN
# morceau de code ; un banc qui répond ECHEC (ou ne finit pas) « tue » le mutant. Les fichiers d'origine ne sont
# jamais modifiés : les copies vont dans build/mut/<mutant>/.
#
#   python3 gfx/mutants.py gfx/gfx_ref.v build/integ/im1_ref_cpu.v            tous les mutants, tous les bancs
#   python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v M05 M12                    ceux-là seulement
#   options : -j N (simulations en parallèle, défaut : nombre de cœurs) ; -b tb_glink,tb_glink_timeout (bancs)
#
# Les fichiers donnés sont reconnus par leur contenu :
#   carte  = celui qui contient « module im1gfx_core » (esclave im1gfx_link, FIFO asynchrone, registres) ;
#   CPU    = celui qui contient « module im1r_gbridge » (pont) et im1r_top / im1r_core (bancs système).
# Les motifs sont des expressions régulières COURTES, cherchées hors commentaires, dans le module indiqué et après
# une « ancre » éventuelle : de petites retouches du code ne les cassent pas. Un motif introuvable donne
# « NON APPLIQUÉ » (à revoir : le code a changé ou la règle n'est pas encore écrite).
#
# Dernière ligne : « OK … » si l'original passe tous les bancs, si chaque mutant est tué par au moins un banc et si
# chaque banc en tue au moins un ; sinon « ECHEC … » avec la liste.
import os, re, subprocess, sys, shutil
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "build", "mut")
PROG_ASM = os.path.join(ROOT, "exemples", "gfx_link_sim.asm")
PROG_HEX = os.path.join("build", "mut", "gfx_link_prog.hex")          # relatif à ROOT (les bancs tournent depuis ROOT)
ES_FILES = ["es/es_ref.v", "es/usb_host_es.v", "es/audio_es.v"]
PRIMS = "gfx/verif/gowin_prims_sim.v"
BENCHES = ["tb_glink", "tb_glink_absent", "tb_glink_timeout", "tb_glink_sys", "tb_glink_sys_absent"]
SYS = {"tb_glink_sys", "tb_glink_sys_absent"}
RUN_TIMEOUT = 900                                                     # s par simulation

# (nom, description, rôle du fichier, module (ou None = tout le fichier), ancre (regex ou None), motif (regex),
#  remplacement, tous (True = toutes les occurrences après l'ancre, sinon la première))
MUTANTS = [
    # ---------------- carte : esclave du bus (protocole, compteurs, abandon) ----------------
    ("M01", "esclave : une ecriture de 3 octets est acceptee", "carte", "im1gfx_link", None,
     r"wr\s*&&\s*cnt\s*==\s*3'd4", "wr && cnt >= 3'd3", False),
    ("M02", "esclave : octets haut et bas de la reponse inverses", "carte", "im1gfx_link", None,
     r"ad_o\s*<=\s*rd_data\[15:8\]\s*;\s*lo_buf\s*<=\s*rd_data\[7:0\]\s*;", "ad_o <= rd_data[7:0]; lo_buf <= rd_data[15:8];", False),
    ("M03", "compteur : une lecture n'est pas comptee dans GFX_CNT", "carte", "im1gfx_link", None,
     r"(rd_valid\s*<=\s*1'b1\s*;\s*)n_ok\s*<=\s*n_ok\s*\+\s*16'd1\s*;", r"\1", False),
    ("M04", "compteur : un paquet mal forme n'est pas compte dans GFX_ERR", "carte", "im1gfx_link", r"cnt\s*==\s*3'd2",
     r"n_err\s*<=\s*n_err\s*\+\s*16'd1\s*;", "n_err <= n_err;", False),
    ("M05", "abandon : REQ qui remonte pendant l'attente d'une lecture est ignore", "carte", "im1gfx_link", r"S_RDW\s*:",
     r"else\s+if\s*\(\s*req_r\s*\)", "else if (1'b0)", False),
    ("M12", "abandon : la carte se tait apres 1000 cycles au lieu de 768", "carte", None, None,
     r"(WAIT_MAX\s*=\s*)768\b", r"\g<1>1000", False),
    # ---------------- carte : FIFO asynchrone, Gray, poignée de main, registres ----------------
    ("M06", "FIFO asynchrone : pointeur d'ecriture passe en binaire (pas en Gray)", "carte", "im1gfx_afifo", None,
     r"wgray_n\s*=\s*\(\s*wbin_n\s*>>\s*1\s*\)\s*\^\s*wbin_n", "wgray_n = wbin_n", False),
    ("M07", "FIFO asynchrone : jamais pleine (ecrase les cases)", "carte", "im1gfx_afifo", None,
     r"full\s*<=\s*\(\s*wgray_n\s*==[^;]*;", "full <= 1'b0;", False),
    ("M08", "poignee de main : la reponse du coeur n'est jamais consommee", "carte", "im1gfx_core", None,
     r"resp_seen\s*<=\s*resp_s\[1\]", "resp_seen <= resp_seen", False),
    ("M09", "poignee de main : la reponse en retard d'une lecture abandonnee n'est pas jetee", "carte", "im1gfx_core", None,
     r"r_drop\s*<=\s*1'b1", "r_drop <= 1'b0", False),
    ("M10", "reset : les registres du coeur ne suivent pas le reset du bus", "carte", "im1gfx_core", None,
     r"(u_rs_c\s*\(\s*\.clk\s*\(\s*clk_core\s*\)\s*,\s*\.arst_n\s*\(\s*)bus_ok", r"\1rst_loc_n", False),
    ("M11", "registres : DISP_BASE_L garde son bit 0", "carte", "im1gfx_core", None,
     r"disp_base_l\s*<=\s*\{\s*c_d\[15:1\]\s*,\s*1'b0\s*\}", "disp_base_l <= c_d", False),
    # ---------------- CPU : pont im1r_gbridge ----------------
    ("M13", "arbitrage : le pont graphique ignore bus_free", "cpu", "im1r_gbridge", None,
     r"else\s+if\s*\(\s*bus_free\s*\)", "else if (1'b1)", False),
    ("M14", "ordre : une lecture passe avant les ecritures postees", "cpu", "im1r_gbridge", None,
     r"if\s*\(\s*!\s*f_empty\s*\)", "if (!f_empty && !rd_pend)", False),
    ("M15", "FIFO des ecritures postees : moitie des places", "cpu", "im1r_gbridge", None,
     r"f_full\s*=\s*\(\s*f_n\s*==\s*FIFO_D\s*\)", "f_full = (f_n == FIFO_D / 2)", False),
    ("M16", "carte absente : une lecture rend 0xFFFF", "cpu", "im1r_gbridge", r"if\s*\(\s*start_rd\s*\)",
     r"rdata\s*<=\s*16'h0000", "rdata <= 16'hFFFF", False),
    ("M17", "delai : le depassement n'est pas signale (stat[1])", "cpu", "im1r_gbridge", None,
     r"tmo_flag\s*<=\s*1'b1", "tmo_flag <= 1'b0", False),
    ("M18", "delai : deux fois GTIMEOUT", "cpu", "im1r_gbridge", None,
     r"tmo\s*(==|>=)\s*GTIMEOUT\b", r"tmo \1 2 * GTIMEOUT", True),
    ("M19", "delai : la FIFO d'ecritures postees n'est plus videe apres un delai", "cpu", "im1r_gbridge", None,
     r"(wire\s+flush\s*=\s*)[^;]*;", r"\1(st == S_IDLE) & ~ready;", False),
    ("M20", "arbitrage : la carte E/S n'a plus la priorite (br_stall oublie)", "cpu", None, r"\bu_gbridge\b",
     r"(\.bus_free\s*\()([^()]*?)\s*&\s*~\s*br_stall(\s*\))", r"\1\2\3", False),
]


def mask_comments(t):
    """Même longueur que t, commentaires (// et /* */) remplacés par des espaces : les positions restent valables."""
    out = list(t)
    i, n = 0, len(t)
    while i < n:
        if t.startswith("//", i):
            j = t.find("\n", i)
            j = n if j < 0 else j
            for k in range(i, j):
                out[k] = " "
            i = j
        elif t.startswith("/*", i):
            j = t.find("*/", i + 2)
            j = n if j < 0 else j + 2
            for k in range(i, j):
                if out[k] != "\n":
                    out[k] = " "
            i = j
        elif t[i] == '"':                                             # chaîne : on la saute (elle peut contenir //)
            j = t.find('"', i + 1)
            i = n if j < 0 else j + 1
        else:
            i += 1
    return "".join(out)


def apply(src, module, anchor, pat, repl, every):
    """Rend (texte muté, None) ou (None, raison)."""
    m = mask_comments(src)
    lo, hi = 0, len(src)
    if module:
        mm = re.search(r"\bmodule\s+%s\b" % re.escape(module), m)
        if not mm:
            return None, "module %s introuvable" % module
        lo = mm.start()
        me = re.search(r"\bendmodule\b", m[lo:])
        hi = lo + me.end() if me else len(src)
    if anchor:
        ma = re.compile(anchor).search(m, lo, hi)
        if not ma:
            return None, "ancre /%s/ introuvable" % anchor
        lo = ma.end()
    rx = re.compile(pat)
    hits = list(rx.finditer(m, lo, hi))
    if not hits:
        return None, "motif /%s/ introuvable" % pat
    if not every:
        hits = hits[:1]
    res, last = [], 0
    for h in hits:                                                     # remplacement sur le texte d'origine, mêmes positions
        res.append(src[last:h.start()])
        res.append(rx.sub(repl, src[h.start():h.end()], count=1))
        last = h.end()
    res.append(src[last:])
    new = "".join(res)
    if new == src:
        return None, "remplacement sans effet (la regle n'est pas ecrite ainsi dans le code)"
    return new, None


def bench_cmd(bench, cpu, gfx, exe):
    files = ["tb_glink.v", cpu]
    if bench in SYS:
        files += ES_FILES + [gfx, PRIMS]
    else:
        files += [gfx]
    return ["iverilog", "-g2005", "-DIM1_SIM", '-DGLINK_PROG="%s"' % PROG_HEX, "-s", bench, "-o", exe] + files


def run_bench(tag, bench, cpu, gfx):
    """Rend (état, première ligne utile) : état = 'OK', 'ECHEC', 'COMPIL' (ne compile pas) ou 'TEMPS'."""
    d = os.path.join(OUT, tag)
    os.makedirs(d, exist_ok=True)
    exe = os.path.join(d, bench)
    r = subprocess.run(bench_cmd(bench, cpu, gfx, exe), cwd=ROOT, capture_output=True, text=True)
    if r.returncode != 0:
        err = [l for l in r.stderr.splitlines() if "error" in l.lower() or "erreur" in l.lower()]
        return "COMPIL", (err[0] if err else r.stderr.strip()[:150])
    try:
        out = subprocess.run(["vvp", "-n", exe], cwd=ROOT, capture_output=True, text=True, timeout=RUN_TIMEOUT).stdout
    except subprocess.TimeoutExpired:
        return "TEMPS", "simulation trop longue (> %d s)" % RUN_TIMEOUT
    open(os.path.join(d, bench + ".log"), "w", encoding="utf-8").write(out)
    lines = out.splitlines()
    fin = [l for l in lines if l.startswith("OK") or l.startswith("ECHEC")]
    if fin and fin[-1].startswith("OK") and not any(l.startswith("ECHEC") for l in fin):
        return "OK", fin[-1]
    first = next((l.strip() for l in lines if "ERREUR" in l), fin[-1] if fin else "(aucune ligne OK/ECHEC)")
    return "ECHEC", first


def main():
    args = sys.argv[1:]
    jobs, only_b, files, wanted = os.cpu_count() or 4, None, [], set()
    i = 0
    while i < len(args):
        a = args[i]
        if a == "-j":
            jobs = int(args[i + 1]); i += 2; continue
        if a == "-b":
            only_b = args[i + 1].split(","); i += 2; continue
        if re.fullmatch(r"M\d+", a):
            wanted.add(a)
        else:
            files.append(a)
        i += 1
    benches = [b for b in BENCHES if not only_b or b in only_b]
    role = {}
    for f in files:
        p = f if os.path.isabs(f) else os.path.join(ROOT, f)
        t = open(p, encoding="utf-8").read()
        if re.search(r"\bmodule\s+im1gfx_core\b", t):
            role["carte"] = (p, t)
        if re.search(r"\bmodule\s+im1r_gbridge\b", t):
            role["cpu"] = (p, t)
    if "carte" not in role or "cpu" not in role:
        print("usage : python3 gfx/mutants.py <fichier de la carte (im1gfx_core)> <fichier du CPU (im1r_gbridge, im1r_top)> [M01 …] [-j N] [-b bancs]")
        print("ECHEC gfx/mutants.py : fichier de la carte ou du CPU manquant")
        sys.exit(2)
    os.makedirs(OUT, exist_ok=True)
    if any(b in SYS for b in benches):
        r = subprocess.run([sys.executable, os.path.join(ROOT, "outils", "im1asm.py"), PROG_ASM,
                            os.path.join(ROOT, PROG_HEX)], capture_output=True, text=True)
        if r.returncode != 0:
            print("ECHEC gfx/mutants.py : assemblage de %s impossible : %s" % (PROG_ASM, r.stderr[:200]))
            sys.exit(2)
    gfx0, cpu0 = role["carte"][0], role["cpu"][0]
    print("carte : %s ; CPU : %s ; bancs : %s" % (os.path.relpath(gfx0, ROOT), os.path.relpath(cpu0, ROOT), " ".join(benches)), flush=True)

    # ---- copies mutées ----
    muts, napp = [], {}
    for (name, desc, rl, module, anchor, pat, repl, every) in MUTANTS:
        if wanted and name not in wanted:
            continue
        path, src = role[rl]
        new, why = apply(src, module, anchor, pat, repl, every)
        if new is None:
            napp[name] = why
            continue
        d = os.path.join(OUT, name)
        os.makedirs(d, exist_ok=True)
        mp = os.path.join(d, os.path.basename(path))
        open(mp, "w", encoding="utf-8").write(new)
        muts.append((name, desc, mp if rl == "cpu" else cpu0, mp if rl == "carte" else gfx0))

    # ---- simulations (l'original d'abord, dans le même lot) ----
    tasks = [("ORIG", b, cpu0, gfx0) for b in benches] + [(n, b, c, g) for (n, _, c, g) in muts for b in benches]
    with ThreadPoolExecutor(max_workers=jobs) as ex:
        res = dict(zip([(t[0], t[1]) for t in tasks], ex.map(lambda t: run_bench(*t), tasks)))

    base_bad = [b for b in benches if res[("ORIG", b)][0] != "OK"]
    print("original : " + ", ".join("%s %s" % (b, res[("ORIG", b)][0]) for b in benches))
    for b in base_bad:
        print("  %s : %s" % (b, res[("ORIG", b)][1][:140]))
    good = [b for b in benches if b not in base_bad]                  # seuls les bancs que l'original passe comptent
    kills = {b: 0 for b in benches}
    alive, broken = [], []
    for (name, desc, _, _) in sorted(muts):
        st = {b: res[(name, b)] for b in benches}
        if any(s[0] == "COMPIL" for s in st.values()):
            broken.append(name)
            first = next(s[1] for s in st.values() if s[0] == "COMPIL")
            print("%s NE COMPILE PAS  %-66s %s" % (name, desc, first[:80]))
            continue
        killers = [b for b in good if st[b][0] != "OK"]
        for b in killers:
            kills[b] += 1
        if killers:
            why = st[killers[0]][1]
            print("%s tue par %-44s %-66s %s" % (name, ",".join(killers), desc, why[:90]), flush=True)
        else:
            alive.append(name)
            print("%s PASSE (aucun banc)                                   %s" % (name, desc), flush=True)
    for n, why in napp.items():
        desc = next(m[1] for m in MUTANTS if m[0] == n)
        print("%s NON APPLIQUE  %-66s %s" % (n, desc, why))
    for b in benches:
        print("banc %-20s : %2d mutant(s) tue(s)%s" % (b, kills[b], "   (l'original echoue : non compte)" if b in base_bad else ""))
    nobody = [b for b in good if kills[b] == 0]
    if not base_bad and not alive and not broken and not napp and not nobody and muts:
        print("OK gfx/mutants.py : %d mutants, tous tues ; chaque banc en tue au moins un" % len(muts))
        sys.exit(0)
    parts = []
    if base_bad:
        parts.append("original en echec : " + " ".join(base_bad))
    if alive:
        parts.append("mutants non tues : " + " ".join(alive))
    if napp:
        parts.append("non appliques : " + " ".join(napp))
    if broken:
        parts.append("ne compilent pas : " + " ".join(broken))
    if nobody:
        parts.append("bancs sans mutant tue : " + " ".join(nobody))
    print("ECHEC gfx/mutants.py : " + " ; ".join(parts))
    sys.exit(1)


if __name__ == "__main__":
    main()

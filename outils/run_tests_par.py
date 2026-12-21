#!/usr/bin/env python3
"""run_tests_par.py : lance run_tests.sh EN PARALLÈLE, sans le modifier.

    python3 outils/run_tests_par.py                    # toute la suite, 8 travailleurs
    python3 outils/run_tests_par.py -j 6               # 6 travailleurs
    python3 outils/run_tests_par.py gfx/run_gfx_tests.sh   # seulement les bancs de la carte graphique
    python3 outils/run_tests_par.py --liste            # montre le découpage et la répartition, ne lance rien

Principe (rien n'est écrit dans le run_tests.sh de Téo) :
  1. Le script est découpé en INSTRUCTIONS : une ligne, ou un bloc if…fi / for…done / fonction. La ligne
     « sh gfx/run_gfx_tests.sh » est remplacée par le contenu de ce script (découpé de la même façon).
  2. Une instruction est un TEST si elle lance un banc (run, grun, vvp, une boucle for de bancs) ou si elle commence
     par « printf '%-21s ' nom » (le test va alors jusqu'à la ligne qui contient « status=1 »). Une boucle
     « for x in a b c; do … done » qui lance des bancs devient un test par élément. Le reste est de la PRÉPARATION
     (assembler un programme, fabriquer un .hex, définir run/grun…).
  3. Chaque travailleur a SA COPIE du dépôt (build/par/wN, sans build/ ni .git) : deux bancs ne peuvent donc jamais
     écrire le même fichier de build/ en même temps. Il rejoue TOUTE la préparation, dans l'ordre d'origine, mais
     seulement SES tests : chaque test voit donc exactement les fichiers qu'il verrait dans run_tests.sh.
  4. Répartition : les plus longs d'abord, chacun au travailleur le moins chargé (durées mesurées à la fois
     précédente, gardées dans build/par_durees.txt ; 60 s si inconnue). Un test qui fabrique un fichier pour un autre
     (« producteur », trouvé tout seul) est rejoué par chaque travailleur à sa place, sortie jetée.
  5. Les lignes de résultat sont remises dans l'ordre de run_tests.sh ; même dernière ligne
     (« Tous les tests passent. » ou « Au moins un test a echoue. ») et même code de sortie (0 si tout passe).

Limite : un test qui utiliserait une ressource commune hors du dossier (port réseau fixe, fichier de /tmp au nom
fixe) pourrait encore gêner son voisin. Python doit avoir numpy (test_play_emu, test_gfx_img_emu) : vérifié au départ.
"""
import os, re, sys, shutil, subprocess, time

RACINE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PAR = os.path.join(RACINE, "build", "par")
DUREES = os.path.join(RACINE, "build", "par_durees.txt")
# Un test Python qui ÉCRIT dans build/ un fichier relu par un banc Verilog ou un autre test (ex. test_av_prog écrit
# build/av_prog.hex, sdw_prog.hex, attr_prog.hex, pal_prog.hex, fb4_prog.hex) est un PRODUCTEUR : trouvé tout seul
# (producteurs()), il est aussi rejoué comme une préparation (sortie jetée) par les travailleurs qui n'ont pas son test.
EXCLUS = [".git", "build", "backup", "datasheets", "Claude outputs", "__pycache__", ".build", "convertis"]

OUVRE = re.compile(r"^\s*(if|for|while)\b|^\s*\w+\s*\(\)\s*\{")
FERME = re.compile(r"^\s*(fi|done)\b|^\s*\}")
LABEL = re.compile(r"""printf '%-21s ' "?([^"\s;]+)"?""")


def instructions(chemin):
    """Découpe un script sh en instructions (texte), sans commentaires seuls ni lignes vides."""
    res, bloc, prof = [], [], 0
    for ligne in open(chemin, encoding="utf-8").read().splitlines():
        s = ligne.strip()
        if prof == 0 and (not s or s.startswith("#")):
            continue
        bloc.append(ligne)
        prof += len(OUVRE.findall(ligne)) - len(FERME.findall(ligne))
        if prof <= 0:
            res.append("\n".join(bloc)); bloc, prof = [], 0
    if bloc:
        res.append("\n".join(bloc))
    return res


def est_banc(t):
    return bool(re.search(r"\bvvp\b|^\s*g?run\s|\bgrun\s|printf '%-21s '", t, re.M))


def nom_de(t, var=None, val=None):
    m = LABEL.search(t)
    if m:
        n = m.group(1)
        if var:
            n = n.replace("$" + var, val).replace("${%s}" % var, val)
            m2 = re.match(r"\$(\w+)$", n)
            if m2:                                         # printf "$tbm" avec tbm="tb_x_s$sc"
                a = re.search(r'\b%s="([^"]*)"' % m2.group(1), t)
                n = a.group(1).replace("$" + var, val) if a else "%s=%s" % (var, val)
        return n
    m = re.match(r"\s*g?run\s+(\S+)", t)
    if m:
        n = m.group(1)
        return n.replace("$" + var, val) if var else n
    return "%s=%s" % (var, val) if var else t.split()[0]


def decoupe(chemin):
    """Liste ordonnée de (genre, nom, texte) ; genre = 'prep' ou 'test'."""
    ins, out, i = instructions(chemin), [], 0
    while i < len(ins):
        t = ins[i]; s = t.strip()
        if re.match(r"sh\s+gfx/run_gfx_tests\.sh", s):
            out += decoupe(os.path.join(RACINE, "gfx", "run_gfx_tests.sh")); i += 1; continue
        if re.match(r"cd\s", s) or re.match(r"exit\s+\$status", s) or "Tous les tests passent" in s:
            i += 1; continue                               # cd, exit et bilan : faits par ce script
        if s.startswith("printf '%-21s '"):                # printf … jusqu'à la ligne qui contient status=1
            j = i
            while j < len(ins) - 1 and "status=1" not in ins[j]:
                j += 1
            bloc = "\n".join(ins[i:j + 1])
            out.append(("test", nom_de(bloc), bloc)); i = j + 1; continue
        m = re.match(r"for\s+(\w+)\s+in\s+([^\n]+?);\s*do[ \t]*(?:#[^\n]*)?\n(.*)\n\s*done\s*$", s, re.S)
        if m and est_banc(s):
            var, items, corps = m.group(1), m.group(2).split("#")[0].split(), m.group(3)
            for it in items:
                out.append(("test", nom_de(corps, var, it), "for %s in %s; do\n%s\ndone" % (var, it, corps)))
            i += 1; continue
        if re.match(r"g?run\s", s) and not re.match(r"\w+\s*\(\)", s):
            out.append(("test", nom_de(s), t)); i += 1; continue
        out.append(("prep", "", t)); i += 1
    return out


def producteurs(elems):
    """Indices des tests producteurs : leur script Python cite un fichier build/… qui apparaît aussi dans un .v de la
    racine ou dans le texte d'un autre test ou d'une préparation."""
    vs = ""
    for f in os.listdir(RACINE):
        if f.endswith(".v"):
            vs += open(os.path.join(RACINE, f), encoding="utf-8", errors="replace").read()
    res = set()
    for k, (genre, nom, t) in enumerate(elems):
        if genre != "test":
            continue
        for py in re.findall(r"python3\s+(\S+\.py)", t):
            src = os.path.join(RACINE, py)
            if not os.path.exists(src):
                continue
            ecrits = set(re.findall(r"build/[\w.-]+\.(?:hex|img|bin|asm)", open(src, encoding="utf-8").read()))
            autres = vs + "".join(e[2] for j, e in enumerate(elems) if j != k)
            if any(f in autres for f in ecrits):
                res.add(k)
    return res


def lire_durees():
    d = {}
    if os.path.exists(DUREES):
        for l in open(DUREES, encoding="utf-8"):
            p = l.split()
            if len(p) == 2:
                d[p[0]] = float(p[1])
    return d


def repartir(elems, n, durees):
    """Groupes (dépendances ensemble) → travailleurs, les plus longs d'abord."""
    tests = [k for k, e in enumerate(elems) if e[0] == "test"]
    groupes = {k: [k] for k in tests}
    charge, affect = [0.0] * n, {}
    for g in sorted(groupes.values(), key=lambda g: -sum(durees.get(elems[k][1], 60.0) for k in g)):
        w = charge.index(min(charge))
        for k in g:
            affect[k] = w
        charge[w] += sum(durees.get(elems[k][1], 60.0) for k in g)
    return affect, charge


def script_travailleur(elems, affect, w, wdir, prods=()):
    l = ["#!/bin/sh", 'cd "%s" || exit 1' % wdir, "mkdir -p build", "status=0"]
    for k, (genre, nom, t) in enumerate(elems):
        if genre == "prep":
            l += [t]
        elif k in prods and affect.get(k) != w:      # producteur d'un autre travailleur : rejoué, sortie jetée
            l += ["{ status=0", t, "} > /dev/null 2>&1"]
        elif affect.get(k) == w:
            l += ["echo '@@D %d'" % k, "status=0", "t0=$(date +%s)", t,
                  "echo \"@@F %d $status $(( $(date +%%s) - t0 ))\"" % k]
    l += ["echo '@@FIN'"]
    return "\n".join(l) + "\n"


def main():
    args = sys.argv[1:]
    n, liste, cible = 8, False, "run_tests.sh"
    i = 0
    while i < len(args):
        if args[i] == "-j":
            n = int(args[i + 1]); i += 2; continue
        if args[i] == "--liste":
            liste = True
        else:
            cible = args[i]
        i += 1
    chemin = cible if os.path.isabs(cible) else os.path.join(RACINE, cible)
    elems = decoupe(chemin)
    durees = lire_durees()
    affect, charge = repartir(elems, n, durees)
    prods = producteurs(elems)
    noms = [e[1] for e in elems if e[0] == "test"]
    doubles = sorted({x for x in noms if noms.count(x) > 1})
    vides = [e[1] for e in elems if e[0] == "test" and not re.search(r"\bvvp\b|\bg?run\s|python3\s", e[2])]
    if vides:                                          # un test qui ne lance rien serait compté juste : refuser
        print("ECHEC run_tests_par.py : découpage faux, ces tests ne lancent aucune commande :", " ".join(vides))
        return 2
    if liste:
        for k, (genre, nom, t) in enumerate(elems):
            if genre == "test":
                print("%3d  w%d  %6.0f s  %s" % (k, affect[k], durees.get(nom, 60.0), nom))
            else:
                print("%3d  --  prep      %s" % (k, t.splitlines()[0][:90]))
        print("charge prévue par travailleur (s) :", " ".join("%.0f" % c for c in charge))
        print("producteurs (rejoués par tous les travailleurs) :", " ".join(elems[k][1] for k in sorted(prods)))
        if doubles:
            print("noms en double (durées mélangées, sans autre effet) :", " ".join(doubles))
        return 0
    if subprocess.run(["python3", "-c", "import numpy"], capture_output=True).returncode:
        print("ECHEC : le python3 du PATH n'a pas numpy (test_play_emu, test_gfx_img_emu en ont besoin)")
        return 2
    os.makedirs(PAR, exist_ok=True)
    t_debut = time.time()
    procs = []
    for w in range(n):
        wdir = os.path.join(PAR, "w%d" % w)
        os.makedirs(wdir, exist_ok=True)
        cmd = ["rsync", "-a", "--delete"] + sum([["--exclude", e] for e in EXCLUS], []) + [RACINE + "/", wdir + "/"]
        # --delete n'efface pas build/ (exclu) : chaque travailleur garde ses compilations d'une fois sur l'autre
        subprocess.run(cmd, check=True)
        sp = os.path.join(PAR, "w%d.sh" % w)
        open(sp, "w", encoding="utf-8").write(script_travailleur(elems, affect, w, wdir, prods))
        log = open(os.path.join(PAR, "w%d.log" % w), "w", encoding="utf-8")
        procs.append((subprocess.Popen(["sh", sp], stdout=log, stderr=subprocess.STDOUT), log))
    nb = len(noms)
    print("%d tests, %d travailleurs (build/par/w0-w%d), charge prévue max %.0f s" % (nb, n, n - 1, max(charge)))
    sys.stdout.flush()
    vus = set()
    while True:                                        # avancement : une ligne par test fini
        fini = all(p.poll() is not None for p, _ in procs)
        for w in range(n):
            for l in open(os.path.join(PAR, "w%d.log" % w), encoding="utf-8", errors="replace"):
                m = re.match(r"@@F (\d+) (\d+) (\d+)", l)
                if m and int(m.group(1)) not in vus:
                    vus.add(int(m.group(1)))
                    print("  [%3d/%d] %-21s %s (%s s, w%d)" % (len(vus), nb, elems[int(m.group(1))][1],
                          "ok" if m.group(2) == "0" else "ECHEC", m.group(3), w))
                    sys.stdout.flush()
        if fini:
            break
        time.sleep(5)
    for _, log in procs:
        log.close()
    sortie, statut = {}, {}
    for w in range(n):
        cur = None
        for l in open(os.path.join(PAR, "w%d.log" % w), encoding="utf-8", errors="replace").read().splitlines():
            m = re.match(r"@@D (\d+)$", l)
            if m:
                cur = int(m.group(1)); sortie[cur] = []; continue
            m = re.match(r"@@F (\d+) (\d+) (\d+)", l)
            if m:
                k = int(m.group(1)); statut[k] = int(m.group(2)); durees[elems[k][1]] = float(m.group(3)); cur = None
                continue
            if cur is not None:
                sortie[cur].append(l)
            elif w == 0 and l and not l.startswith("@@"):
                print(l)                               # message d'une préparation (travailleur 0 seulement)
    print("=" * 70)
    ok = True
    for k, (genre, nom, t) in enumerate(elems):
        if genre != "test":
            continue
        if k not in statut:
            print("%-21s ECHEC : pas fini (voir build/par/w%d.log)" % (nom, affect[k])); ok = False; continue
        print("\n".join(sortie.get(k, [])))
        if statut[k]:
            ok = False
    with open(DUREES, "w", encoding="utf-8") as f:
        for nom in sorted(durees):
            f.write("%s %.0f\n" % (nom, durees[nom]))
    print("Tous les tests passent." if ok else "Au moins un test a echoue.")
    print("(%d travailleurs, %.0f s)" % (n, time.time() - t_debut))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

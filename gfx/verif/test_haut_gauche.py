#!/usr/bin/env python3
# Revue du rapport 16, §11.3 : la règle « haut-gauche » donne-t-elle « aucun trou, aucun doublon » pour des triangles
# qui partagent des arêtes ? Implémentation LITTÉRALE des formules du §11.3 (E_i, A_i, B_i, haut-gauche, boîte, échange
# des sommets 1 et 2 si D < 0), sans élimination des faces arrière. Maillages aléatoires qui couvrent tout l'écran :
# chaque pixel de l'écran doit être écrit exactement une fois. Les sommets sont souvent posés EXACTEMENT sur des points
# d'échantillonnage (16·p + 8) et des arêtes horizontales / verticales passent par des points d'échantillonnage.
# Lancement : python3 gfx/verif/test_haut_gauche.py   (dernière ligne : « ECHECS : 0 »)
import random

def pixels(tri, W, H):
    (x0, y0), (x1, y1), (x2, y2) = tri
    D = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
    if D == 0:
        return None                      # rejeté (§11.2)
    v = [(x0, y0), (x1, y1), (x2, y2)]
    if D < 0:
        v[1], v[2] = v[2], v[1]
        (x0, y0), (x1, y1), (x2, y2) = v
        D = -D
    edges = []
    for i, j, k in ((0, 1, 2), (1, 2, 0), (2, 0, 1)):
        xj, yj = v[j]; xk, yk = v[k]
        A = yj - yk; B = xk - xj
        tl = (A > 0) or (A == 0 and B > 0)
        edges.append((xj, yj, xk, yk, tl))
        # contrôle de l'identité annoncée : E_i(v_i) = D
        xi, yi = v[i]
        assert (xk - xj) * (yi - yj) - (yk - yj) * (xi - xj) == D
    xs = [p[0] for p in v]; ys = [p[1] for p in v]
    pxmin = max(0, (min(xs) - 8 + 15) >> 4); pxmax = min(W - 1, (max(xs) - 8) >> 4)
    pymin = max(0, (min(ys) - 8 + 15) >> 4); pymax = min(H - 1, (max(ys) - 8) >> 4)
    out = []
    for py in range(pymin, pymax + 1):
        sy = 16 * py + 8
        for px in range(pxmin, pxmax + 1):
            sx = 16 * px + 8
            ok = True
            for xj, yj, xk, yk, tl in edges:
                e = (xk - xj) * (sy - yj) - (yk - yj) * (sx - xj)
                if not (e > 0 or (e == 0 and tl)):
                    ok = False; break
            if ok:
                out.append((px, py))
    return out

def check_box_complete(tri, W, H, got):
    # la boîte ne doit rien couper : on refait le test sur tout l'écran
    full = pixels_nobox(tri, W, H)
    return set(full) == set(got or [])

def pixels_nobox(tri, W, H):
    (x0, y0), (x1, y1), (x2, y2) = tri
    D = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
    if D == 0: return []
    v = list(tri)
    if D < 0: v[1], v[2] = v[2], v[1]
    out = []
    for py in range(H):
        for px in range(W):
            sx, sy = 16 * px + 8, 16 * py + 8
            ok = True
            for i, j, k in ((0, 1, 2), (1, 2, 0), (2, 0, 1)):
                xj, yj = v[j]; xk, yk = v[k]
                A = yj - yk; B = xk - xj
                e = (xk - xj) * (sy - yj) - (yk - yj) * (sx - xj)
                if not (e > 0 or (e == 0 and ((A > 0) or (A == 0 and B > 0)))):
                    ok = False; break
            if ok: out.append((px, py))
    return out

def mesh(rng, W, H):
    # grille (nx+1) x (ny+1) de sommets qui déborde de l'écran ; sommets intérieurs déplacés, souvent sur un échantillon
    nx, ny = rng.randint(2, 6), rng.randint(2, 5)
    X0, Y0, X1, Y1 = -40 - rng.randint(0, 64), -40 - rng.randint(0, 64), 16 * W + 40 + rng.randint(0, 64), 16 * H + 40 + rng.randint(0, 64)
    gx = [X0 + (X1 - X0) * i // nx for i in range(nx + 1)]
    gy = [Y0 + (Y1 - Y0) * j // ny for j in range(ny + 1)]
    cw, ch = (X1 - X0) // nx, (Y1 - Y0) // ny
    P = {}
    for j in range(ny + 1):
        for i in range(nx + 1):
            x, y = gx[i], gy[j]
            if 0 < i < nx and 0 < j < ny:
                m = rng.random()
                if m < 0.4:     # sur un point d'échantillonnage
                    x = 16 * ((x + rng.randint(-cw // 4, cw // 4)) // 16) + 8
                    y = 16 * ((y + rng.randint(-ch // 4, ch // 4)) // 16) + 8
                elif m < 0.7:   # aléatoire
                    x += rng.randint(-cw // 4, cw // 4); y += rng.randint(-ch // 4, ch // 4)
                # sinon : grille régulière (arêtes horizontales / verticales alignées)
            P[i, j] = (x, y)
    # rangées / colonnes entières sur des lignes d'échantillons (arêtes A = 0 ou B = 0 qui passent par des centres)
    if rng.random() < 0.5:
        j = rng.randint(1, ny - 1); yy = 16 * ((gy[j]) // 16) + 8
        for i in range(nx + 1): P[i, j] = (P[i, j][0], yy)
    if rng.random() < 0.5:
        i = rng.randint(1, nx - 1); xx = 16 * ((gx[i]) // 16) + 8
        for j in range(ny + 1): P[i, j] = (xx, P[i, j][1])
    tris = []
    for j in range(ny):
        for i in range(nx):
            a, b, c, d = P[i, j], P[i + 1, j], P[i + 1, j + 1], P[i, j + 1]
            if rng.random() < 0.5: t = [(a, b, c), (a, c, d)]
            else:                  t = [(a, b, d), (b, c, d)]
            tris += t
    # maillage valable seulement si tous les triangles ont la même orientation (pas de repli)
    sg = set()
    for (p0, p1, p2) in tris:
        D = (p1[0] - p0[0]) * (p2[1] - p0[1]) - (p2[0] - p0[0]) * (p1[1] - p0[1])
        sg.add((D > 0) - (D < 0))
    if len(sg) != 1 or 0 in sg:
        return None
    # ordre des sommets mélangé (rotations, inversions : l'échange 1 <-> 2 doit tout remettre d'aplomb)
    out = []
    for t in tris:
        t = list(t)
        r = rng.randint(0, 2); t = t[r:] + t[:r]
        if rng.random() < 0.5: t = [t[0], t[2], t[1]]
        out.append(tuple(t))
    return out

def fan(rng, W, H):
    # éventail autour d'un sommet posé sur un échantillon : le pixel du centre doit être écrit une fois
    cx, cy = 16 * rng.randint(2, W - 3) + 8, 16 * rng.randint(2, H - 3) + 8
    n = rng.randint(3, 9)
    import math
    angs = sorted(rng.uniform(0, 2 * math.pi) for _ in range(n))
    # écarts < pi pour que l'éventail ferme le tour
    for k in range(n):
        if (angs[(k + 1) % n] - angs[k]) % (2 * math.pi) >= math.pi - 0.05:
            return None
    pts = []
    for a in angs:
        r = rng.randint(40, 200)
        x, y = cx + int(round(r * math.cos(a))), cy + int(round(r * math.sin(a)))
        if rng.random() < 0.3: x, y = 16 * (x // 16) + 8, 16 * (y // 16) + 8   # sommets extérieurs sur des échantillons
        pts.append((x, y))
    tris = [((cx, cy), pts[k], pts[(k + 1) % n]) for k in range(n)]
    sg = {(((b[0]-a[0])*(c[1]-a[1]) - (c[0]-a[0])*(b[1]-a[1])) > 0) for a, b, c in tris}
    if len(sg) != 1: return None
    return tris, (cx // 16, cy // 16)

rng = random.Random(16)
W, H = 24, 18
fails = 0; nm = 0; nf = 0; ntri = 0; nbox = 0
while nm < 300:
    m = mesh(rng, W, H)
    if m is None: continue
    nm += 1
    cnt = {}
    for t in m:
        p = pixels(t, W, H); ntri += 1
        if p is None: continue
        if nbox < 400:
            nbox += 1
            if not check_box_complete(t, W, H, p):
                fails += 1; print("ECHEC boîte : la boîte englobante coupe des pixels du triangle", t)
        for q in p: cnt[q] = cnt.get(q, 0) + 1
    holes = [(x, y) for y in range(H) for x in range(W) if cnt.get((x, y), 0) == 0]
    dup = [q for q, c in cnt.items() if c > 1]
    if holes or dup:
        fails += 1
        if fails < 5: print("ECHEC maillage", nm, ": trous", holes[:5], "doublons", dup[:5])
while nf < 2000:
    r = fan(rng, W, H)
    if r is None: continue
    nf += 1
    tris, c = r
    n = sum(1 for t in tris if c in (pixels(t, W, H) or []))
    if n != 1:
        fails += 1
        if fails < 10: print("ECHEC éventail : pixel du centre écrit", n, "fois", tris)
print(f"{nm} maillages couvrant l'écran ({ntri} triangles, ordre des sommets mélangé), {nf} éventails autour d'un échantillon, {nbox} boîtes contrôlées")
print("ECHECS :", fails)

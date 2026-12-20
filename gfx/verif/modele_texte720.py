#!/usr/bin/env python3
# =============================================================================
#  IM-1, carte graphique, étape 2 : MODÈLE du texte 80×30 en 720p (vérificateur)
# =============================================================================
#  Écrit d'après le rapport 16 §8.2 seul (pas d'après le code de la carte) :
#    case de 16×24 pixels : ×2 en horizontal ; la ligne de sortie k (0 … 23) de la case vaut
#    police[⌊2k/3⌋] OU police[⌊(2k+1)/3⌋] ; curseur sur les k où ⌊(2k+1)/3⌋ ≥ 14 (k = 21-23).
#  Mot de VRAM = {attribut[15:8], caractère[7:0]}, attribut = {fond[7:4], encre[3:0]} (comme la carte CPU, rapport 04).
#  Police : font_ref.hex, 256 × 16 octets, bit 7 = pixel de gauche (comme im1r_video).
#
#  Fichiers écrits (dossier donné en argument, par défaut build/verif) :
#    gtexte_vram.hex  2 400 mots de VRAM (0x8000 + i), un par ligne
#    gtexte_regs.hex  CURSOR_POS, CURSOR_CTRL, VID_COLORS, VID_MODE (un par ligne)
#    gtexte_720.hex   image attendue 1 280 × 720 : un chiffre hexa par pixel (n° de couleur CGA), ligne par ligne
#  Le banc tb_gtexte (tb_gvid.v) lit ces fichiers : VRAM et registres partent sur le bus vers la carte ; en 480p le
#  même contenu va dans la vidéo de la carte CPU (im1r_video), qui sert de référence.
#
#  Contrôle fait ici (propriété du §8.2 appliquée à font_ref.hex) : tout trait horizontal d'UNE ligne de police
#  (ligne r allumée, r-1 et r+1 éteintes dans la même colonne) fait exactement 2 lignes de sortie, et tout espace
#  d'une ligne (r éteinte entre deux lignes allumées) fait exactement 1 ligne. Le banc refait ce contrôle sur l'image
#  sortie par la carte.
# =============================================================================
import os
import random
import sys

CURSOR_POS = 15 * 80 + 34          # case (ligne 15, colonne 34)
CURSOR_CTRL = 1                    # visible, fixe (le clignotement n'a pas la même phase sur les deux cartes)
VID_COLORS = 0x5A                  # pas la valeur de reset (0x0F) : le mode texte ne doit pas s'en servir
VID_MODE = 0                       # texte


def lire_police(chemin):
    with open(chemin) as f:
        octets = [int(l.strip(), 16) for l in f if l.strip()]
    assert len(octets) == 4096, len(octets)
    return octets


def contenu_vram():
    """2 400 mots : les 256 caractères (chacun 9 ou 10 fois), attributs au hasard (graine fixe)."""
    rng = random.Random(1616)
    vram = []
    for i in range(2400):
        car = (i * 37 + 11) & 0xFF             # 37 premier avec 256 : tous les caractères
        attr = rng.getrandbits(8)
        vram.append((attr << 8) | car)
    # quelques cases choisies : jambages sous le curseur, traits isolés, encre = fond
    vram[CURSOR_POS] = 0x1E67              # « g » jaune sur bleu, sous le curseur
    vram[CURSOR_POS + 1] = 0x1E79          # « y »
    vram[0] = 0x0FDB                       # bloc plein, coin haut gauche
    vram[79] = 0x0FC4                      # trait horizontal, coin haut droit
    vram[2399] = 0x77C4                    # encre = fond (case uniforme)
    return vram


def ligne_police(k):
    return (2 * k) // 3, (2 * k + 1) // 3


def image_720(police, vram):
    """Liste de 720 lignes de 1 280 numéros de couleur."""
    img = []
    for y in range(720):
        row, k = divmod(y, 24)
        r0, r1 = ligne_police(k)
        ligne = []
        for col in range(80):
            idx = row * 80 + col
            mot = vram[idx]
            car, attr = mot & 0xFF, mot >> 8
            bits = police[car * 16 + r0] | police[car * 16 + r1]
            cur = (idx == CURSOR_POS) and (r1 >= 14) and (CURSOR_CTRL & 1)
            encre, fond = attr & 0xF, attr >> 4
            for px in range(8):
                allume = cur or ((bits >> (7 - px)) & 1)
                c = encre if allume else fond
                ligne.append(c)
                ligne.append(c)            # ×2 en horizontal
        img.append(ligne)
    return img


def controle_traits(police):
    """Traits d'une ligne -> 2 lignes de sortie ; espaces d'une ligne -> 1 ligne (§8.2)."""
    n_trait = n_espace = 0
    erreurs = []
    for car in range(256):
        for px in range(8):
            b = [(police[car * 16 + r] >> (7 - px)) & 1 for r in range(16)]
            out = [b[ligne_police(k)[0]] | b[ligne_police(k)[1]] for k in range(24)]
            for r in range(16):
                haut = b[r - 1] if r > 0 else 0
                bas = b[r + 1] if r < 15 else 0
                ks = [k for k in range(24) if r in ligne_police(k)]
                if b[r] and not haut and not bas:
                    n_trait += 1
                    k0, k1 = min(ks), max(ks)
                    lon = 0
                    k = k0
                    while k < 24 and out[k]:
                        lon += 1
                        k += 1
                    avant = out[k0 - 1] if k0 > 0 else 0
                    if lon != 2 or avant or len(ks) != 2 or k1 != k0 + 1:
                        erreurs.append(f"trait car {car:02X} col {px} ligne {r} : {lon} lignes")
                if (not b[r]) and 0 < r < 15 and b[r - 1] and b[r + 1]:
                    n_espace += 1
                    trou = [k for k in range(24) if not out[k] and min(ks) - 1 <= k <= max(ks) + 1]
                    if len(trou) != 1:
                        erreurs.append(f"espace car {car:02X} col {px} ligne {r} : {len(trou)} lignes")
    return n_trait, n_espace, erreurs


def main():
    racine = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
    dossier = sys.argv[1] if len(sys.argv) > 1 else os.path.join(racine, "build", "verif")
    os.makedirs(dossier, exist_ok=True)
    police = lire_police(os.path.join(racine, "font_ref.hex"))
    vram = contenu_vram()
    with open(os.path.join(dossier, "gtexte_vram.hex"), "w") as f:
        f.write("\n".join(f"{m:04X}" for m in vram) + "\n")
    with open(os.path.join(dossier, "gtexte_regs.hex"), "w") as f:
        f.write(f"{CURSOR_POS:04X}\n{CURSOR_CTRL:04X}\n{VID_COLORS:04X}\n{VID_MODE:04X}\n")
    img = image_720(police, vram)
    with open(os.path.join(dossier, "gtexte_720.hex"), "w") as f:
        for ligne in img:
            f.write("\n".join(f"{c:X}" for c in ligne) + "\n")
    n_trait, n_espace, erreurs = controle_traits(police)
    for e in erreurs[:10]:
        print("ERREUR", e)
    if erreurs:
        print(f"ECHEC modele_texte720 : {len(erreurs)} traits ou espaces faux")
        sys.exit(1)
    print(f"OK modele_texte720 : {len(vram)} mots de VRAM, image 1280x720 ecrite dans {dossier} ; "
          f"{n_trait} traits d'une ligne -> 2 lignes, {n_espace} espaces d'une ligne -> 1 ligne")


if __name__ == "__main__":
    main()

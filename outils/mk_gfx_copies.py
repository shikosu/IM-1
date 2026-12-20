#!/usr/bin/env python3
"""Génère gfx/tmds_gfx.v : l'encodeur TMDS de la CARTE GRAPHIQUE (rapport 16, étape 2).

Le code est celui, déjà validé sur l'écran, de im1_ref.v (section 6, module im1r_tmds_encoder). On le COPIE tel quel,
seul le nom change (im1r_tmds_encoder -> im1gfx_tmds_encoder), pour que le projet Gowin de la carte graphique reste
un projet à part, sans le CPU, et que les deux fichiers puissent être compilés ensemble dans les bancs (pas deux
modules du même nom). Même principe que outils/mk_es_audio.py pour la carte E/S.

    python3 outils/mk_gfx_copies.py            réécrit gfx/tmds_gfx.v
    python3 outils/mk_gfx_copies.py --check    vérifie que gfx/tmds_gfx.v est à jour (code de retour 1 sinon)

Il n'y a donc qu'UNE source à corriger : im1_ref.v. Après une correction de l'encodeur, relancer ce script.
La dernière ligne affichée commence par « OK » ou « PAS A JOUR ».
"""
import os, re, sys

ici = os.path.dirname(os.path.abspath(__file__))
racine = os.path.dirname(ici)
SRC = os.path.join(racine, "im1_ref.v")

EN_TETE = """\
// =============================================================================
//  tmds_gfx.v : encodeur TMDS de la CARTE GRAPHIQUE (rapport 16, étape 2)
// =============================================================================
//  FICHIER GÉNÉRÉ par outils/mk_gfx_copies.py à partir de im1_ref.v (section 6) : NE PAS L'ÉDITER ICI.
//  Seul le nom change (im1r_tmds_encoder -> im1gfx_tmds_encoder) ; le code est celui qui marche sur la carte CPU.
//  Corriger im1_ref.v, puis relancer : python3 outils/mk_gfx_copies.py
// =============================================================================
`timescale 1ns/1ps

"""

# (fichier produit, module de im1_ref.v, nouveau nom, début du titre de la section dans im1_ref.v)
COPIES = [
    ("gfx/tmds_gfx.v", "im1r_tmds_encoder", "im1gfx_tmds_encoder", "// 6. Encodeur TMDS"),
]


def extraire(module, nouveau, titre):
    with open(SRC, encoding="utf-8") as f:
        lignes = f.read().split("\n")
    it = next(i for i, l in enumerate(lignes) if l.startswith(titre))
    debut = it - 1
    assert lignes[debut].startswith("// ====="), "bandeau de la section « %s » introuvable" % titre
    im = next(i for i, l in enumerate(lignes) if re.match(r"module\s+%s\b" % module, l))
    fin = next(i for i in range(im, len(lignes)) if lignes[i].startswith("endmodule"))
    corps = "\n".join(lignes[debut:fin + 1]) + "\n"
    corps = re.sub(r"\b%s\b" % module, nouveau, corps)
    autres = sorted(set(re.findall(r"\bim1r_[A-Za-z0-9_]+", corps)))
    assert not autres, "dépendance vers d'autres modules de im1_ref.v : %s" % autres
    return EN_TETE + corps


def main():
    verifier = "--check" in sys.argv
    pas_a_jour = []
    for dst, module, nouveau, titre in COPIES:
        texte = extraire(module, nouveau, titre)
        chemin = os.path.join(racine, dst)
        if verifier:
            try:
                with open(chemin, encoding="utf-8") as f:
                    actuel = f.read()
            except FileNotFoundError:
                actuel = None
            if actuel != texte:
                pas_a_jour.append(dst)
        else:
            with open(chemin, "w", encoding="utf-8") as f:
                f.write(texte)
            print("%s ecrit (%d lignes)" % (dst, texte.count("\n")))
    if verifier:
        if pas_a_jour:
            print("PAS A JOUR : %s (relancer python3 outils/mk_gfx_copies.py)" % ", ".join(pas_a_jour))
            return 1
        print("OK : %s a jour" % ", ".join(c[0] for c in COPIES))
    return 0


if __name__ == "__main__":
    sys.exit(main())

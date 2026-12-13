#!/usr/bin/env python3
"""Génère es/usb_kbd_es.v : l'hôte USB low-speed (PHY, transactions, clavier) pour la CARTE E/S.

Étape 3 du rapport 15 : le clavier passe sur la carte E/S. Le code de l'hôte USB est celui, déjà validé, de
im1_ref.v (sections 8, 9 et 10). On le COPIE tel quel, seuls les noms changent (im1r_usb_* -> im1es_usb_*), pour
que le projet Gowin de la carte E/S reste un projet à part, sans le CPU, et que les deux fichiers puissent être
compilés ensemble dans les bancs de test (pas deux modules du même nom).

    python3 outils/mk_es_usb.py            réécrit es/usb_kbd_es.v
    python3 outils/mk_es_usb.py --check    vérifie que es/usb_kbd_es.v est à jour (code de retour 1 sinon)

Il n'y a donc qu'UNE source à corriger : im1_ref.v. Après une correction de l'hôte USB, relancer ce script.
"""
import os, re, sys

ici = os.path.dirname(os.path.abspath(__file__))
racine = os.path.dirname(ici)
SRC = os.path.join(racine, "im1_ref.v")
DST = os.path.join(racine, "es", "usb_kbd_es.v")

EN_TETE = """\
// =============================================================================
//  usb_kbd_es.v : hôte USB low-speed pour la CARTE E/S (rapport 15, étape 3)
// =============================================================================
//  FICHIER GÉNÉRÉ par outils/mk_es_usb.py à partir de im1_ref.v (sections 8, 9 et 10) : NE PAS L'ÉDITER ICI.
//  Seuls les noms changent (im1r_usb_* -> im1es_usb_*) ; le code est celui qui marche sur la carte CPU depuis le
//  03/12/2026. Corriger im1_ref.v, puis relancer : python3 outils/mk_es_usb.py
// =============================================================================
`timescale 1ns/1ps

"""


def extraire():
    with open(SRC, encoding="utf-8") as f:
        lignes = f.read().split("\n")
    # début : la ligne « ==== » juste avant « // 8. USB low-speed, couche 1 »
    i8 = next(i for i, l in enumerate(lignes) if l.startswith("// 8. USB low-speed, couche 1"))
    debut = i8 - 1
    assert lignes[debut].startswith("// ====="), "bandeau de la section 8 introuvable"
    # fin : le « endmodule » qui suit le module im1r_usb_kbd
    ik = next(i for i, l in enumerate(lignes) if re.match(r"module\s+im1r_usb_kbd\b", l))
    fin = next(i for i in range(ik, len(lignes)) if lignes[i].startswith("endmodule"))
    corps = "\n".join(lignes[debut:fin + 1]) + "\n"
    assert "im1r_usb_phy" in corps and "im1r_usb_xact" in corps
    corps = corps.replace("im1r_usb_", "im1es_usb_")
    autres = sorted(set(re.findall(r"\bim1r_[A-Za-z0-9_]+", corps)))
    assert not autres, "dépendance vers d'autres modules de im1_ref.v : %s" % autres
    return EN_TETE + corps


def main():
    texte = extraire()
    if "--check" in sys.argv:
        try:
            with open(DST, encoding="utf-8") as f:
                actuel = f.read()
        except FileNotFoundError:
            actuel = None
        if actuel != texte:
            print("ECHEC : es/usb_kbd_es.v n'est pas a jour (relancer outils/mk_es_usb.py)")
            return 1
        print("OK : es/usb_kbd_es.v est a jour")
        return 0
    with open(DST, "w", encoding="utf-8") as f:
        f.write(texte)
    print("es/usb_kbd_es.v ecrit (%d lignes)" % texte.count("\n"))
    return 0


if __name__ == "__main__":
    sys.exit(main())

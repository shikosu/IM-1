#!/usr/bin/env python3
"""Génère es/audio_es.v : la FIFO du son + l'émetteur I2S (MAX98357A) pour la CARTE E/S.

Étape 4 du rapport 15 : le son passe sur la carte E/S. Le code est celui, déjà validé, de im1_ref.v (section 7b,
module im1r_audio). On le COPIE tel quel, seul le nom change (im1r_audio -> im1es_audio), pour que le projet Gowin
de la carte E/S reste un projet à part, sans le CPU, et que les deux fichiers puissent être compilés ensemble dans
les bancs de test (pas deux modules du même nom).

    python3 outils/mk_es_audio.py            réécrit es/audio_es.v
    python3 outils/mk_es_audio.py --check    vérifie que es/audio_es.v est à jour (code de retour 1 sinon)

Il n'y a donc qu'UNE source à corriger : im1_ref.v. Après une correction du son, relancer ce script.
"""
import os, re, sys

ici = os.path.dirname(os.path.abspath(__file__))
racine = os.path.dirname(ici)
SRC = os.path.join(racine, "im1_ref.v")
DST = os.path.join(racine, "es", "audio_es.v")

EN_TETE = """\
// =============================================================================
//  audio_es.v : FIFO du son + émetteur I2S pour la CARTE E/S (rapport 15, étape 4)
// =============================================================================
//  FICHIER GÉNÉRÉ par outils/mk_es_audio.py à partir de im1_ref.v (section 7b) : NE PAS L'ÉDITER ICI.
//  Seul le nom change (im1r_audio -> im1es_audio) ; le code est celui qui marche sur la carte CPU. Corriger
//  im1_ref.v, puis relancer : python3 outils/mk_es_audio.py
// =============================================================================
`timescale 1ns/1ps

"""


def extraire():
    with open(SRC, encoding="utf-8") as f:
        lignes = f.read().split("\n")
    i7 = next(i for i, l in enumerate(lignes) if l.startswith("// 7b. Son"))
    debut = i7 - 1
    assert lignes[debut].startswith("// ====="), "bandeau de la section 7b introuvable"
    ia = next(i for i, l in enumerate(lignes) if re.match(r"module\s+im1r_audio\b", l))
    fin = next(i for i in range(ia, len(lignes)) if lignes[i].startswith("endmodule"))
    corps = "\n".join(lignes[debut:fin + 1]) + "\n"
    corps = corps.replace("im1r_audio", "im1es_audio")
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
            print("ECHEC : es/audio_es.v n'est pas a jour (relancer outils/mk_es_audio.py)")
            return 1
        print("OK : es/audio_es.v est a jour")
        return 0
    with open(DST, "w", encoding="utf-8") as f:
        f.write(texte)
    print("es/audio_es.v ecrit (%d lignes)" % texte.count("\n"))
    return 0


if __name__ == "__main__":
    sys.exit(main())

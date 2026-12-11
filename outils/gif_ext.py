#!/usr/bin/env python3
"""Fabrique le texte du lecteur de GIF pour la ROM d'extension du moniteur (commande `gif`, rapport 14 §5).

Source unique : exemples/gif.asm + outils/sdstream.asm (le programme .IMX validé). On en tire une version à mettre
dans outils/monitor_ext.asm (ROM 0x9000), en changeant seulement ce qui doit changer :
  - plus de « .org » ni de « .include » (le contenu de sdstream.asm est inséré tel quel) ;
  - SKIP = 1 : dans « gif nom.ima » il n'y a qu'un mot avant le nom (dans « run gif.imx nom.ima » : deux) ;
  - le message d'usage dit « gif fichier.ima » ;
  - TOUS les noms définis par le programme (étiquettes et .equ) reçoivent le préfixe « GX_ » : l'extension partage ses noms
    avec ceux du moniteur (BUF, VARS, putc, puts, build, close, api…) et mk_monitor_ext.py refuse les doublons.
Usage : appelé par outils/mk_monitor_ext.py (corps()) ; seul, il écrit le résultat sur la sortie standard.
"""
import os, re, sys

RACINE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PREFIXE = 'GX_'


def _separer(ligne):
    """Sépare une ligne en (code, commentaire) : le « ; » n'est un commentaire que hors des guillemets."""
    entre = False
    for i, c in enumerate(ligne):
        if c == '"':
            entre = not entre
        elif c == ';' and not entre:
            return ligne[:i], ligne[i:]
    return ligne, ''


def _renommer(code, noms):
    """Remplace les noms du programme dans le code, mais pas à l'intérieur des chaînes entre guillemets."""
    morceaux = re.split(r'("(?:[^"\\]|\\.)*")', code)
    for k in range(0, len(morceaux), 2):
        morceaux[k] = re.sub(r'\b[A-Za-z_]\w*\b', lambda m: PREFIXE + m.group(0) if m.group(0) in noms else m.group(0),
                             morceaux[k])
    return ''.join(morceaux)


def corps():
    src = open(os.path.join(RACINE, 'exemples', 'gif.asm'), encoding='utf-8').read()
    flux = open(os.path.join(RACINE, 'outils', 'sdstream.asm'), encoding='utf-8').read()
    lignes = []
    for l in src.split('\n'):
        if re.match(r'\s*\.include\s+"\.\./outils/sdstream\.asm"', l):
            lignes += flux.split('\n')
        else:
            lignes.append(l)
    # retouches propres à la version ROM
    sortie = []
    for l in lignes:
        if re.match(r'\s*\.org\b', l):
            continue
        if re.match(r'\s*\.equ\s+SKIP\b', l):
            l = '.equ SKIP,    1               ; « gif nom.ima » : un seul mot avant le nom du fichier'
        if l.startswith('m_use:'):
            l = 'm_use:  .string "usage : gif fichier.ima\\r"'
        sortie.append(l)
    # noms définis : étiquettes (« nom: » en début de ligne) et .equ
    noms = set()
    for l in sortie:
        code, _ = _separer(l)
        m = re.match(r'\s*([A-Za-z_]\w*)\s*:', code)
        if m:
            noms.add(m.group(1))
        m = re.match(r'\s*\.equ\s+([A-Za-z_]\w*)', code, flags=re.I)
        if m:
            noms.add(m.group(1))
    final = []
    for l in sortie:
        code, com = _separer(l)
        final.append(_renommer(code, noms) + com)
    entete = ['',
              '; =============================================================================',
              '; LECTEUR DE GIF (commande GIF) : texte GÉNÉRÉ par outils/gif_ext.py à partir de exemples/gif.asm et',
              '; outils/sdstream.asm. Ne pas modifier ici : modifier la source et relancer mk_monitor_ext.py.',
              '; Tous les noms portent le préfixe GX_ (ils ne doivent pas entrer en conflit avec ceux du moniteur).',
              '; =============================================================================']
    return '\n'.join(entete + final) + '\n'


if __name__ == '__main__':
    sys.stdout.write(corps())

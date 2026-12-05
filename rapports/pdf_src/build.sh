#!/bin/sh
# Reconstruit les deux PDF (XeLaTeX, polices Inter et DejaVu Sans Mono).
# Les bases v1 (chapitres 1 a 11, presentation v1) sont dans base/ : leurs sources LaTeX ont ete perdues.
set -e
cd "$(dirname "$0")"
for f in partII body_v2 cover_v2 tocII memsec pres_new pres_asm; do xelatex -interaction=nonstopmode $f.tex >/dev/null; xelatex -interaction=nonstopmode $f.tex >/dev/null; done
qpdf --empty --pages base/architecture_v1.pdf 3-6 -- oldtoc.pdf
qpdf --empty --pages cover_v2.pdf oldtoc.pdf tocII.pdf body_v2.pdf partII.pdf -- "IM-1 architecture complete.pdf"
cp pres_asm.pdf "IM-1 presentation IUT.pdf"

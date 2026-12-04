#!/usr/bin/env python3
"""Génère exemples/cube.asm (cube filaire qui tourne, port de cube.asm x86-64 vers l'IM-1).
Les tables (sinus, inverses) sont calculées ici et écrites dans le .asm : l'IM-1 n'a ni flottants ni division."""
import math, os
TILT = 20            # inclinaison fixe autour de X (indice de 0 à 255 ; 256 = un tour) — 0 = rotation seule autour de Y
FX = 60              # facteur de projection horizontal (cases) ; la verticale en prend la moitié (case = 8x16 pixels)
ZOFF = 224           # distance caméra (3,5 x 64)
sint = [round(256 * math.sin(2 * math.pi * i / 256)) for i in range(256)]
rtab = [round(FX * 256 / z) for z in range(96, 353)]         # z' de 96 à 352 (le cube occupe 113 à 335)
def words(t, per=8, fmt=str):
    return '\n'.join('        .word ' + ', '.join(fmt(v) for v in t[i:i + per]) for i in range(0, len(t), per))
here = os.path.dirname(__file__)
for tpl, dst in (('cube_template.asm', 'cube.asm'), ('cube_mv_template.asm', 'cube_mv.asm')):
    T = open(os.path.join(here, tpl), encoding='utf-8').read()
    T = T.replace('@TILT@', str(TILT)).replace('@ZOFF@', str(ZOFF)).replace('@FX@', str(FX))
    T = T.replace('@SINT@', words(sint)).replace('@RTAB@', words(rtab))
    open(os.path.join(here, '..', 'exemples', dst), 'w', encoding='utf-8').write(T)
    print('exemples/' + dst + ' écrit')

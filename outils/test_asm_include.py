#!/usr/bin/env python3
"""Test de la directive .include de im1asm.py (phase M4) : chemin relatif au fichier qui inclut, imbrication,
étiquettes partagées, adresses, erreurs (fichier absent, inclusion circulaire, trop de niveaux), et compatibilité :
un programme SANS .include s'assemble exactement comme avant.
Lancer : python3 outils/test_asm_include.py   (dernière ligne : « ECHECS : 0 »)"""
import os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from im1asm import Asm, AsmError, expand_includes
import asmpp

fails = 0
def bad(msg):
    global fails
    fails += 1
    print('ECHEC', msg)

def put(d, name, text):
    p = os.path.join(d, name)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    open(p, 'w', encoding='utf-8').write(text)

with tempfile.TemporaryDirectory() as d:
    put(d, 'main.asm', '        .org 0x1000\nstart:  LI R1, valeur\n        .include "lib/util.asm"\n        CALL double\n        HALT\n')
    put(d, 'lib/util.asm', '.equ valeur, 21\ndouble: ADD R1, R1, R1\n        RET\n        .include "tail.asm"   ; relatif au dossier lib/\n')
    put(d, 'lib/tail.asm', 'fin_lib: NOP\n')
    text = open(os.path.join(d, 'main.asm'), encoding='utf-8').read()
    a = Asm(text, d)
    mem = a.assemble()
    # même programme écrit à la main, sans include
    ref = Asm('.org 0x1000\nstart: LI R1, valeur\n.equ valeur, 21\ndouble: ADD R1, R1, R1\nRET\nfin_lib: NOP\nCALL double\nHALT\n').assemble()
    if mem != ref:
        bad('le programme avec .include ne donne pas le meme code que le programme a plat')
    if 'double' not in a.labels or 'fin_lib' not in a.labels:
        bad('etiquettes du fichier inclus absentes')
    if a.labels['double'] != 0x1002:
        bad(f"adresse de 'double' : {a.labels['double']:04X} au lieu de 1002")

    # le dossier de base est celui du fichier, pas le dossier courant
    cwd = os.getcwd()
    os.chdir(tempfile.gettempdir())
    try:
        Asm(text, d).assemble()
    except AsmError as e:
        bad(f'base_dir ignore : {e}')
    finally:
        os.chdir(cwd)

    # macros asmpp dans un fichier inclus : on développe les includes AVANT asmpp
    put(d, 'm.asm', '        .org 0x1000\n        .include "mac.asm"\n        HALT\n')
    put(d, 'mac.asm', '        BEQI R1, 5, R2, ici\nici:    NOP\n')
    t = expand_includes(open(os.path.join(d, 'm.asm'), encoding='utf-8').read(), d)
    try:
        Asm(asmpp.expand(t)).assemble()
    except AsmError as e:
        bad(f'macro dans un fichier inclus : {e}')

    # erreurs
    def expect_error(name, text, word):
        try:
            Asm(text, d).assemble()
            bad(f'{name} : aucune erreur')
        except AsmError as e:
            if word not in str(e):
                bad(f'{name} : message inattendu : {e}')
    expect_error('fichier absent', '.include "nexiste_pas.asm"\n', 'nexiste_pas')
    put(d, 'a.asm', '.include "b.asm"\n'); put(d, 'b.asm', '.include "a.asm"\n')
    expect_error('inclusion circulaire', '.include "a.asm"\n', 'circulaire')
    for i in range(12):
        put(d, f'n{i}.asm', f'.include "n{i + 1}.asm"\n' if i < 11 else 'NOP\n')
    expect_error('trop de niveaux', '.include "n0.asm"\n', 'niveaux')

    # .include dans une chaîne ou après une étiquette : ce n'est PAS une directive reconnue
    mem = Asm('.org 0x1000\ntxt: .string ".include \\"x\\""\nHALT\n', d).assemble()
    if len(mem) < 5:
        bad('un .include dans une chaine a ete pris pour une directive')

# sans .include : strictement le même texte
prog = '.org 0x1000\nLI R1, 5\nloop: ADDI R1, R1, -1\nBNE loop\nHALT\n'
if expand_includes(prog) != prog:
    bad('un texte sans .include doit rester identique')

print(f'ECHECS : {fails}')
sys.exit(1 if fails else 0)

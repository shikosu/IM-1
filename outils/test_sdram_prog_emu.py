#!/usr/bin/env python3
"""Vérifie dans l'émulateur le programme de test de la SDRAM destiné à la VRAIE carte : exemples/sdram_test.asm.

  1. le fichier livré est bien celui que génère outils/gen_sdram_test.py (pas modifié à la main) et s'assemble ;
  2. une version courte (banques 254, 255, 256 : tous les bits d'adresse de banque changent, 8 192 mots chacune)
     s'exécute dans l'émulateur avec le vrai moniteur : « RESULTAT : OK » et aucune ligne ERREUR ;
  3. le test SAIT détecter les pannes : on casse volontairement l'émulateur de trois façons et le programme doit
     répondre ECHEC en détaillant l'erreur (bit de donnée collé, banque repliée sur une autre, un seul bord de fenêtre) ;
  4. une SDRAM dont les registres de banque ne se relisent pas sur 9 bits est vue aussi.
Lancer : python3 outils/test_sdram_prog_emu.py     (dernière ligne : « ECHECS : 0 »)
"""
import os, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
import mkimx
import im1emu
from im1emu import Session

fails = 0


def check(c, m):
    global fails
    if not c:
        fails += 1
        print('ECHEC', m)


os.makedirs(os.path.join(ROOT, 'build'), exist_ok=True)

# ---- 1. le fichier livré est la sortie du générateur ----
gen = os.path.join(HERE, 'gen_sdram_test.py')
ref = os.path.join(ROOT, 'build', 'sdram_test_ref.asm')
subprocess.run([sys.executable, gen, '-o', ref], check=True, stdout=subprocess.DEVNULL)
check(open(ref, encoding='utf-8').read() == open(os.path.join(ROOT, 'exemples', 'sdram_test.asm'), encoding='utf-8').read(),
      'exemples/sdram_test.asm différent de la sortie de gen_sdram_test.py (relancer le générateur)')
data, org, n = mkimx.build(os.path.join(ROOT, 'exemples', 'sdram_test.asm'))
check(org == 0x1100 and n > 100, 'sdram_test.asm : adresse 0x1100 et taille plausible')
print('sdram_test.asm complet :', n, 'mots à 0x%04X' % org)


# ---- 2. version courte dans l'émulateur ----
def start(variant):
    asm = os.path.join(ROOT, 'build', 'sdram_test_court.asm')
    subprocess.run([sys.executable, gen, '--start', '254', '--nb', '3', '-o', asm], check=True, stdout=subprocess.DEVNULL)
    data, org, n = mkimx.build(asm)
    words = [int.from_bytes(data[i:i + 2], 'big') for i in range(0, len(data), 2)][1:]
    s = Session(os.path.join(ROOT, 'monitor_uart.hex'))
    for i, w in enumerate(words):
        s.cpu.mem[org + i] = w
    return s, org


def run(s, org, limit=60_000_000):
    s.cpu.uart_rx.extend(b'g %04X\r' % org)
    s.run(s.at_prompt, limit)
    return bytes(s.cpu.uart_tx).decode('latin-1')


s, org = start('juste')
out = run(s, org)
check('RESULTAT : OK' in out, 'SDRAM juste : verdict OK attendu\n' + out[-400:])
check('ERREUR' not in out, 'SDRAM juste : aucune ligne ERREUR attendue\n' + out[-400:])
for t in ('registres : fait', 'bords des fenetres : fait', 'passage 1', 'passage 2', 'duree :'):
    check(t in out, 'SDRAM juste : ligne « %s » absente' % t)
check(s.cpu.sdram_get((254 << 13) | 5) == (5 ^ ((254 * 0x9E37) & 0xFFFF) ^ 0xFFFF) & 0xFFFF,
      'SDRAM juste : contenu final de la banque 254 (motif inversé du passage 2)')
print('SDRAM juste        :', [l for l in out.splitlines() if 'RESULTAT' in l])


# ---- 3. pannes volontaires ----
def broken_run(kind):
    s, org = start(kind)
    cpu = s.cpu
    orig_get = cpu.sdram_get
    if kind == 'bit collé':                       # le bit 3 de la donnée est toujours lu à 0 dans la banque 255
        cpu.sdram_get = lambda a: orig_get(a) & ~8 if (a >> 13) == 255 else orig_get(a)
    elif kind == 'banque repliée':                # le bit 0 de l'adresse de banque est ignoré : 254 et 255 sont la même banque
        class Alias:
            def __init__(self, a): self.a = a
            def __getitem__(self, i): return self.a[i & ~(1 << 13)]
            def __setitem__(self, i, v): self.a[i & ~(1 << 13)] = v
        cpu.sdram = Alias(cpu._sd())
    elif kind == 'mot 0x1FFF':                    # le dernier mot de chaque fenêtre est perdu
        cpu.sdram_get = lambda a: 0 if (a & 0x1FFF) == 0x1FFF else orig_get(a)
    return run(s, org)


for kind in ('bit collé', 'banque repliée', 'mot 0x1FFF'):
    out = broken_run(kind)
    check('RESULTAT : ECHEC' in out, 'panne « %s » : verdict ECHEC attendu\n' % kind + out[-300:])
    check('ERREUR banque=' in out or 'ERREUR bord' in out, 'panne « %s » : une ligne ERREUR détaillée attendue' % kind)
    if kind == 'banque repliée':
        check('ERREUR banque=' in out, 'banque repliée : vue par les passages (le test des bords ne la voit pas)')
    print('panne %-14s :' % kind, [l for l in out.splitlines() if 'ERREUR' in l][:1], [l for l in out.splitlines() if 'RESULTAT' in l])

# ---- 4. registres de banque trop larges ----
s, org = start('registres')
cpu = s.cpu
orig_r = cpu.io_read
cpu.io_read = lambda r: (orig_r(r) | 0x0200) if r in (0x60, 0x61) else orig_r(r)  # relit 10 bits au lieu de 9
out = run(s, org)
check('ERREUR BANK0' in out and 'ERREUR BANK1' in out and 'RESULTAT : ECHEC' in out, 'registres de banque sur 10 bits : ECHEC attendu\n' + out[-300:])
print('registres 10 bits  :', [l for l in out.splitlines() if 'ERREUR' in l][:2])

print('ECHECS : %d' % fails)
sys.exit(1 if fails else 0)

#!/usr/bin/env python3
"""Souris et état des touches dans l'émulateur (rapport Irchystem 01 v1.2, §1 et §3) : registres 0xF003-0xF00F, bit 5 de USB_PORTS,
méthodes IM1.souris() et IM1.touche().

Chaque vérification passe par un PROGRAMME assemblé (outils/im1asm.py) qui lit les registres avec LW, comme le ferait la démo :
  - « relevé » : lit 0xF003-0xF00F (deux fois SOU_ETAT), KBD_STATUS, KBD_DATA et USB_PORTS, les range en RAM (0x0F80…) et s'arrête ;
  - « suiveur » : une boucle sans fin qui calcule d = SOU_X - ancien (et pareil pour Y) et cumule les appuis vus dans SOU_ETAT[6:4] ;
    le test glisse des rapports de souris entre deux tranches d'instructions (aucun mouvement perdu, aucun clic perdu, même lu rarement).
Les attentes sont écrites à la main d'après le contrat (modulo 65 536, bits des mots TOUCHES, valeurs 0x3D / 0x3F de USB_PORTS), pas
recalculées avec le code de l'émulateur.
Lancer : python3 outils/test_souris_emu.py     (dernière ligne : « ECHECS : 0 »)
"""
import os, random, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from im1asm import Asm
from im1emu import IM1, DiskKey, Halt

fails = 0


def check(name, cond, info=''):
    global fails
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond:
        fails += 1


def raises(f, *a):
    try:
        f(*a)
    except ValueError:
        return True
    return False


# ---- le programme « relevé » : ce qu'il range, à partir de 0x0F80 ----
T = 0x0F80
IDX = {'etat': 0, 'x': 1, 'y': 2, 'z': 3, 'rap': 4, 'touches': 5,       # touches : 8 mots (5 à 12)
       'etat2': 13, 'kbd_stat': 14, 'kbd_data': 15, 'usb': 16, 'fin': 17}


def releve_src():
    s = ['.org 0', f'        LI   R2, 0x{T:04X}', '        LI   R3, 0xF003']
    for i in range(13):                              # 0xF003 … 0xF00F : SOU_ETAT, SOU_X, SOU_Y, SOU_Z, SOU_RAP, 8 mots TOUCHES
        s += [f'        LW   R1, {i}(R3)', f'        SW   R1, {i}(R2)']
    s += ['        LW   R1, 0(R3)', '        SW   R1, 13(R2)']                           # SOU_ETAT une 2e fois
    s += ['        LI   R3, 0xF000', '        LW   R1, 0(R3)', '        SW   R1, 14(R2)',  # KBD_STATUS
          '        LW   R1, 1(R3)', '        SW   R1, 15(R2)',                            # KBD_DATA (retire un événement)
          '        LI   R3, 0xF080', '        LW   R1, 0(R3)', '        SW   R1, 16(R2)',  # USB_PORTS
          '        LI   R1, 0x600D', '        SW   R1, 17(R2)', '        HALT']
    return '\n'.join(s)


RELEVE = Asm(releve_src()).assemble()


def releve(cpu):
    """Fait lire les registres par le programme sur ce processeur (l'état de la souris et des touches est conservé)."""
    for a in range(T, T + 18):
        cpu.mem[a] = 0
    for a, w in RELEVE.items():
        cpu.mem[a] = w
    cpu.pc, cpu.halted = 0, False
    try:
        for _ in range(500):
            cpu.step()
    except Halt:
        pass
    r = {k: cpu.mem[T + i] for k, i in IDX.items() if k != 'touches'}
    r['touches'] = [cpu.mem[T + 5 + i] for i in range(8)]
    return r


def nouveau(cle=False):
    c = IM1()
    if cle:
        c.key = DiskKey(bytes(512 * 8))
    return c


# ---- 1. au reset : tout à 0 ----
c = nouveau()
r = releve(c)
check('programme de relevé arrivé au bout', r['fin'] == 0x600D)
check('reset : SOU_ETAT, SOU_X, SOU_Y, SOU_Z, SOU_RAP à 0', [r[k] for k in ('etat', 'x', 'y', 'z', 'rap', 'etat2')] == [0] * 6, r)
check('reset : TOUCHES (0xF008-0xF00F) à 0', r['touches'] == [0] * 8, r['touches'])
check('reset : KBD_STATUS = 0 et USB_PORTS = 0 (rien d\'émulé)', r['kbd_stat'] == 0 and r['usb'] == 0, r)
c = nouveau(cle=True)
check('reset avec clé USB émulée : USB_PORTS = 0x001B comme avant', releve(c)['usb'] == 0x001B)

# ---- 2. SOU_ETAT : prêt, boutons maintenant, appuis depuis la dernière lecture ----
c = nouveau()
c.souris(0, 0, 0)
r = releve(c)
check('1er rapport (0, 0, 0) : souris prête, SOU_ETAT = 0x0100', r['etat'] == 0x0100 and r['x'] == 0 and r['y'] == 0, r)
c.souris(5, -3, 1)
r = releve(c)
check('rapport (5, -3, gauche) : SOU_X = 5, SOU_Y = 0xFFFD', r['x'] == 5 and r['y'] == 0xFFFD, r)
check('bouton gauche tenu, deux lectures de suite : 0x0111 puis 0x0101',
      r['etat'] == 0x0111 and r['etat2'] == 0x0101, f"{r['etat']:04X} {r['etat2']:04X}")
c.souris(7, 7, 1)                                    # la souris bouge, le bouton reste tenu : pas un nouvel appui
c.souris(-2, 0, 1)
r = releve(c)
check('bouton tenu pendant des mouvements : toujours 0x0101 (pas de nouvel appui)', r['etat'] == 0x0101 and r['x'] == 10, f"{r['etat']:04X} {r['x']}")
c.souris(0, 0, 0b010)                                # gauche relâché, droit enfoncé : un appui du droit
c.souris(0, 0, 0)                                    # relâché avant la lecture : le clic court ne doit pas être perdu
r = releve(c)
check('clic court entre deux lectures : appuis = droit, maintenant = 0', r['etat'] == 0x0120 and r['etat2'] == 0x0100,
      f"{r['etat']:04X} {r['etat2']:04X}")
c.souris(1, 1, 0b100)
c.souris(1, 1, 0b111)
r = releve(c)
check('milieu puis les trois : maintenant 7, appuis 7 (milieu, puis gauche et droit)', r['etat'] == 0x0177, f"{r['etat']:04X}")
c.souris(0, 0, 0b010)
c.souris(0, 0, 0)
c.souris(0, 0, 0b010)
r = releve(c)
check('deux appuis du même bouton entre deux lectures : un seul bit', r['etat'] == 0x0122, f"{r['etat']:04X}")
c.souris(0, 0, 0b1111_1000)                          # seuls les 3 bits bas sont des boutons
r = releve(c)
check('bits de boutons au-delà de 3 ignorés', r['etat'] == 0x0100, f"{r['etat']:04X}")
c = nouveau()
c.souris(0, 0, 1)
check('1er rapport avec un bouton enfoncé : c\'est un appui', releve(c)['etat'] == 0x0111)

# ---- 3. SOU_X, SOU_Y : compteurs qui débordent, jamais remis à 0 par une lecture ----
c = nouveau()
c.souris(0, 0, 0)
for i in range(600):
    c.souris(127, -128, 0)
r = releve(c)
check('600 rapports (127, -128) : SOU_X = 76 200 mod 65 536 = 10 664', r['x'] == 10664, r['x'])
check('SOU_Y = -76 800 mod 65 536 = 54 272', r['y'] == 54272, r['y'])
r = releve(c)
check('une lecture ne remet pas SOU_X ni SOU_Y à 0', r['x'] == 10664 and r['y'] == 54272)
c = nouveau()
c.souris(-1, 0, 0)
check('SOU_X = 0xFFFF après -1 depuis 0 (modulo 65 536)', releve(c)['x'] == 0xFFFF)
c.souris(1, 0, 0)
check('… et revient à 0 avec +1', releve(c)['x'] == 0)
check('dx ou dy hors de -128…127 refusé', raises(c.souris, 128, 0, 0) and raises(c.souris, 0, -129, 0) and raises(c.souris, 200, 200, 0))
check('un rapport refusé ne change rien', releve(c)['x'] == 0 and releve(c)['y'] == 0)

# ---- 4. souris retirée ----
c = nouveau()
c.souris(9, 8, 3)
c.souris_retire()
r = releve(c)
check('sans souris prête : SOU_ETAT = 0, SOU_X et SOU_Y gardent leur valeur', r['etat'] == 0 and r['etat2'] == 0 and r['x'] == 9 and r['y'] == 8, r)
c.souris(1, 1, 0)
r = releve(c)
check('rebranchée : prête, un vieux clic ne revient pas', r['etat'] == 0x0100 and r['x'] == 10 and r['y'] == 9, r)
c.souris(0, 0, 1)
c.souris_retire()
c.souris(0, 0, 1)
check('un bouton tenu au débranchement compte un nouvel appui au rebranchement', releve(c)['etat'] == 0x0111)

# ---- 4b. molette : SOU_Z et SOU_RAP (contrat v1.2) ----
c = nouveau()
c.souris(3, 4, 0)
r = releve(c)
check('rapport sans dz (3 octets) : SOU_Z = 0, SOU_RAP = 0x0003', (r['z'], r['rap']) == (0, 0x0003), r)
for dz, z, rap in ((1, 0x0001, 0x0104), (-1, 0x0000, 0xFF04), (-128, 0xFF80, 0x8004), (127, 0xFFFF, 0x7F04), (1, 0x0000, 0x0104), (0, 0x0000, 0x0004)):
    c.souris(0, 0, 0, dz)
    r = releve(c)
    check(f'dz = {dz} : SOU_Z = {z:04X}, SOU_RAP = {rap:04X}', (r['z'], r['rap']) == (z, rap), (hex(r['z']), hex(r['rap'])))
check('la molette ne change ni SOU_X, ni SOU_Y, ni SOU_ETAT', (r['x'], r['y'], r['etat']) == (3, 4, 0x0100), r)
c.souris(10, -20, 1, dz=-5)
r = releve(c)
check('déplacement, bouton et molette dans le même rapport', (r['x'], r['y'], r['etat'], r['z'], r['rap']) == (13, 0xFFF0, 0x0111, 0xFFFB, 0xFB04), r)
c.souris(1, 0, 1)
r = releve(c)
check('puis un rapport de 3 octets : SOU_Z inchangé, SOU_RAP = 0x0003', (r['x'], r['z'], r['rap']) == (14, 0xFFFB, 0x0003), r)
r = releve(c)
check('une lecture ne change ni SOU_Z ni SOU_RAP', (r['z'], r['rap']) == (0xFFFB, 0x0003), r)
check('dz hors de -128…127 refusé, sans rien changer', raises(c.souris, 1, 1, 0, 128) and raises(c.souris, 1, 1, 0, -129)
      and (lambda q: (q['x'], q['z'], q['rap'], q['etat']))(releve(c)) == (14, 0xFFFB, 0x0003, 0x0101))
c.souris(0, 0, 0, 2)
c.souris_retire()
r = releve(c)
check('souris retirée : SOU_Z garde sa valeur, SOU_RAP = 0', (r['z'], r['rap'], r['etat']) == (0xFFFD, 0, 0), r)
c.souris(0, 0, 0, 1)
r = releve(c)
check('rebranchée : SOU_Z poursuit', (r['z'], r['rap']) == (0xFFFE, 0x0104), r)
c = nouveau()
for i in range(600):
    c.souris(0, 0, 0, 127)
check('600 rapports de dz = 127 : SOU_Z = 76 200 mod 65 536 = 10 664', releve(c)['z'] == 10664)
c.touche(0x04, True)
r = releve(c)
check('une touche du clavier ne change ni SOU_Z ni SOU_RAP', (r['z'], r['rap']) == (10664, 0x7F04), r)

# ---- 5. TOUCHES et KBD_DATA ----
c = nouveau()
c.touche(0x04, True)                                 # A : mot 0, bit 4
r = releve(c)
check('touche 0x04 enfoncée : 0xF008 = 0x0010, autres mots à 0', r['touches'] == [0x0010, 0, 0, 0, 0, 0, 0, 0], r['touches'])
check('… et événement KBD_DATA 0x0004 (KBD_STATUS = 1, lu par le programme)', r['kbd_stat'] == 1 and r['kbd_data'] == 0x0004, r)
c.touche(0xE1, True)                                 # Maj gauche
c.touche(0x1D, True)                                 # Z : mot 1, bit 13
r = releve(c)
check('Maj g. + touche 0x1D : 0xF009 = 0x2000, 0xF00F = 0x0002', r['touches'] == [0x0010, 0x2000, 0, 0, 0, 0, 0, 0x0002], r['touches'])
check('l\'événement porte les modificateurs : 0x021D ; enfoncer le modificateur n\'a pas fait d\'événement',
      r['kbd_data'] == 0x021D and r['kbd_stat'] == 1 and not c.kbd, (r['kbd_stat'], hex(r['kbd_data']), c.kbd))
c.touche(0x6F, True)                                 # dernier code normal : mot 6, bit 15
c.touche(0xE7, True)                                 # Cmd droit : bit 7
c.touche(0xE0, True)                                 # Ctrl gauche : bit 0
r = releve(c)
check('touche 0x6F : 0xF00E = 0x8000 ; Cmd d. + Ctrl g. : 0xF00F = 0x0083 (bits [15:8] à 0)',
      r['touches'][6] == 0x8000 and r['touches'][7] == 0x0083, [hex(t) for t in r['touches']])
check('0x6F avec Maj g. : événement 0x026F (les modificateurs sont ceux d\'avant : Cmd d. et Ctrl g. viennent après)',
      r['kbd_data'] == 0x026F, hex(r['kbd_data']))
n = len(c.kbd)
c.touche(0x04, True)
check('touche déjà enfoncée : pas de 2e événement', len(c.kbd) == n)
c.touche(0x04, False)
c.touche(0xE1, False)
r = releve(c)
check('relâcher efface le bit et ne fait pas d\'événement', r['touches'][0] == 0 and r['touches'][7] == 0x0081 and r['kbd_stat'] == 0, r['touches'])
c.touche(0x04, True)
check('enfoncée de nouveau : nouvel événement, sans Maj : 0x8104', releve(c)['kbd_data'] == 0x8104)
check('codes 0-3, 0x70-0x7F, 0x80-0xDF, 0xE8 et plus refusés (les codes 0 à 3 ne mettent jamais de bit à 1)',
      all(raises(c.touche, k, True) for k in (0, 1, 2, 3, 0x70, 0x7F, 0x80, 0xDF, 0xE8, 0x100)))
c.clavier_retire()
check('clavier retiré : TOUCHES = 0', releve(c)['touches'] == [0] * 8)

# toutes les touches, une par une : le bon bit et un seul
ok = True
for code in list(range(0x04, 0x70)) + list(range(0xE0, 0xE8)):
    c = nouveau()
    c.touche(code, True)
    t = releve(c)['touches']
    if code >= 0xE0:
        want = [0] * 7 + [1 << (code - 0xE0)]
    else:
        want = [0] * 8
        want[code >> 4] = 1 << (code & 15)
    if t != want:
        ok = False
        print('   code', hex(code), [hex(x) for x in t])
check('chacun des 108 codes normaux et 8 modificateurs allume exactement son bit', ok)

# ---- 6. la souris n'est pas un clavier ----
c = nouveau()
c.souris(3, 3, 7)
r = releve(c)
check('une souris seule ne met pas KBD_STATUS à 1 et ne touche pas TOUCHES', r['kbd_stat'] == 0 and r['touches'] == [0] * 8)
c = nouveau()
c.touche(0x05, True)
r = releve(c)
check('un clavier seul laisse la souris à 0', (r['etat'], r['x'], r['y']) == (0, 0, 0))

# ---- 7. USB_PORTS, bit 5 ----
c = nouveau()
c.souris(0, 0, 0)
check('sans clé émulée : souris low-speed sur le port 1 = 0x003D', releve(c)['usb'] == 0x003D, hex(releve(c)['usb']))
c.usb_souris_fs = True
check('… full-speed = 0x003F', releve(c)['usb'] == 0x003F)
c.usb_souris_port = 2
check('… sur le port 2 = 0x3F00', releve(c)['usb'] == 0x3F00)
c.souris_retire()
check('… souris retirée : USB_PORTS = 0', releve(c)['usb'] == 0)
c = nouveau(cle=True)
c.souris(0, 0, 0)
check('clé sur le port 1 + souris low-speed : 0x3D1B', releve(c)['usb'] == 0x3D1B, hex(releve(c)['usb']))
c.usb_souris_fs = True
check('… souris full-speed : 0x3F1B', releve(c)['usb'] == 0x3F1B)
c.key.present = False
check('… clé débranchée : seule la souris reste (0x3F00)', releve(c)['usb'] == 0x3F00)
c.key.present = True
c.souris_retire()
check('… souris retirée : 0x001B comme avant', releve(c)['usb'] == 0x001B)

# ---- 8. un programme qui suit la souris en lisant rarement ----
SUIV = Asm("""
.org 0
        LI   R2, 0x0F80           ; 0x0F80 somme des dx, 0x0F81 somme des dy, 0x0F82 appuis vus (OU), 0x0F83 tours de boucle
        LI   R3, 0xF003
        LW   R4, 1(R3)            ; ancien SOU_X
        LW   R5, 2(R3)            ; ancien SOU_Y
boucle: LW   R1, 1(R3)
        SUB  R6, R1, R4           ; d = SOU_X - ancien (modulo 65 536)
        MOV  R4, R1
        LW   R7, 0(R2)
        ADD  R7, R7, R6
        SW   R7, 0(R2)
        LW   R1, 2(R3)
        SUB  R6, R1, R5
        MOV  R5, R1
        LW   R7, 1(R2)
        ADD  R7, R7, R6
        SW   R7, 1(R2)
        LW   R1, 0(R3)            ; SOU_ETAT : [6:4] = appuis depuis la dernière lecture
        LW   R7, 2(R2)
        OR   R7, R7, R1
        SW   R7, 2(R2)
        LW   R7, 3(R2)
        ADDI R7, R7, 1
        SW   R7, 3(R2)
        B    boucle
""").assemble()
rnd = random.Random(20261221)
for dur in (3, 40, 1000):                            # tranches de 3, 40 ou 1000 instructions entre deux rapports
    c = nouveau()
    for a, w in SUIV.items():
        c.mem[a] = w
    c.souris(0, 0, 0)
    while c.pc != 6:                                 # le début du programme lit l'ancienne valeur avant le 1er tour
        c.step()
    sx = sy = 0
    vus = 0
    for k in range(300):
        for _ in range(dur):
            c.step()
        if k % 7 == 3:                               # un clic très court : enfoncé puis relâché sans instruction entre les deux
            b = 1 << rnd.randrange(3)
            c.souris(0, 0, b)
            c.souris(0, 0, 0)
            vus |= b
            for _ in range(60):                      # assez pour qu'il relise SOU_ETAT
                c.step()
        dx, dy = rnd.randrange(-128, 128), rnd.randrange(-128, 128)
        c.souris(dx, dy, 0)
        sx += dx
        sy += dy
    for _ in range(200):
        c.step()
    while c.pc != 6:                                 # on s'arrête au début d'un tour (étiquette « boucle ») : somme complète
        c.step()
    check(f'suiveur, {dur} instructions entre rapports : somme des dx et des dy exacte (modulo 65 536)',
          c.mem[0x0F80] == sx & 0xFFFF and c.mem[0x0F81] == sy & 0xFFFF, (c.mem[0x0F80], sx & 0xFFFF, c.mem[0x0F81], sy & 0xFFFF))
    check(f'suiveur, {dur} instructions : tous les boutons cliqués ont été vus', (c.mem[0x0F82] >> 4) & 7 == vus,
          (hex(c.mem[0x0F82]), hex(vus)))
    check(f'suiveur, {dur} instructions : il a bien tourné', c.mem[0x0F83] > 0)

# ---- 9. ce qui existe ne change pas ----
c = nouveau()
c.kbd.append(0x0004)
r = releve(c)
check('événement posé à la main dans IM1.kbd : KBD_STATUS = 1, KBD_DATA = 0x0004, souris et touches à 0',
      r['kbd_stat'] == 1 and r['kbd_data'] == 0x0004 and r['etat'] == 0 and r['touches'] == [0] * 8)
c = IM1()
c.io_write(0x03, 0xFFFF)
c.io_write(0x08, 0xFFFF)
c.io_write(0x04, 0xFFFF)
c.io_write(0x06, 0xFFFF)
c.io_write(0x07, 0xFFFF)
check('registres en lecture seule : une écriture ne change rien', (c.io_read(3), c.io_read(4), c.io_read(6), c.io_read(7), c.io_read(8)) == (0,) * 5)

print('ECHECS :', fails)
sys.exit(1 if fails else 0)

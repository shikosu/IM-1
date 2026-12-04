"""Outils communs aux tests du système de fichiers : images FAT32, carte émulée, appels de l'API depuis un programme."""
import os, subprocess, sys, struct, tempfile
sys.path.insert(0, os.path.dirname(__file__))
import im1emu
from im1asm import Asm

HEX = 'monitor_uart.hex'


def make_image(path, size_mb=40, spc=1, files=None, label='IM1'):
    with open(path, 'wb') as f:
        f.truncate(size_mb * 1024 * 1024)
    subprocess.run(['mkfs.fat', '-F', '32', '-s', str(spc), '-R', '32', '-n', label, path], check=True, capture_output=True)
    for name, data in (files or {}).items():
        tmp = tempfile.NamedTemporaryFile(delete=False)
        tmp.write(data); tmp.close()
        subprocess.run(['mcopy', '-i', path, tmp.name, '::' + name], check=True)
        os.unlink(tmp.name)


def load_card(path, offset=0, mbr=False):
    """Charge une image dans un dict de secteurs ; offset : décalage (en secteurs) de la partition ; mbr : ajoute un MBR."""
    sectors = {}
    total = 0
    with open(path, 'rb') as f:
        lba = 0
        while True:
            b = f.read(512)
            if not b:
                break
            if any(b):
                sectors[lba + offset] = b
            lba += 1
        total = lba
    if mbr:
        m = bytearray(512)
        e = bytearray(16)
        e[4] = 0x0C
        struct.pack_into('<II', e, 8, offset, total)
        m[446:462] = e
        m[510:512] = b'\x55\xaa'
        sectors[0] = bytes(m)
    return sectors


def dump_card(card, path, offset=0, total_sectors=None):
    """Écrit la partition (à partir du secteur `offset`) de la carte émulée dans un fichier image."""
    n = total_sectors
    with open(path, 'wb') as f:
        f.truncate(n * 512)
        for lba, data in card.sectors.items():
            if offset <= lba < offset + n:
                f.seek((lba - offset) * 512)
                f.write(data)


def new_session(sectors):
    card = im1emu.SDCard(sectors)
    return im1emu.Session(HEX, card), card


def run_api(sess, calls, data=None):
    """Exécute dans l'émulateur une suite d'appels de l'API fichiers (jump table 0x15), comme le ferait un programme.
    calls : liste de (op, R2, R3, R4) ; R2/R3/R4 peuvent être des noms de données (étiquettes) ou des nombres.
    data : dict nom → liste de mots (1 caractère par mot pour les noms), placés à partir de 0x2000.
    Retourne la liste des (R1, R2) renvoyés par chaque appel."""
    lines = ['.org 0x1000', 'PUSH R7']
    for k, (op, r2, r3, r4) in enumerate(calls):
        lines += [f'LLI R1, {op}', f'LI R2, {r2}', f'LI R3, {r3}', f'LI R4, {r4}', 'LLI R5, 0x15', 'JALR R7, R5, 0',
                  f'LI R5, 0x{0x1F00 + 2 * k:04X}', 'SW R1, 0(R5)', 'SW R2, 1(R5)']
    lines += ['POP R7', 'RET', '.org 0x2000']
    for name, words in (data or {}).items():
        lines.append(f'{name}:')
        for k in range(0, len(words), 8):
            lines.append('.word ' + ', '.join(str(w) for w in words[k:k + 8]))
    mem = Asm('\n'.join(lines)).assemble()
    cpu = sess.cpu
    for a, w in mem.items():
        cpu.mem[a] = w & 0xFFFF
    for k in range(len(calls)):
        cpu.mem[0x1F00 + 2 * k] = 0xDEAD
    out = sess.line('g 1000')
    return [(cpu.mem[0x1F00 + 2 * k], cpu.mem[0x1F01 + 2 * k]) for k in range(len(calls))], out


def cstr(text):
    return [ord(c) for c in text] + [0]


def chars(data):
    return [b for b in data]


def fsck(img):
    r = subprocess.run(['fsck.fat', '-n', img], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def mcat(img, name, offset=None):
    target = f'{img}@@{offset * 512}' if offset else img
    r = subprocess.run(['mcopy', '-i', target, '::' + name, '-'], capture_output=True)
    return r.returncode, r.stdout


def mls(img, offset=None):
    target = f'{img}@@{offset * 512}' if offset else img
    r = subprocess.run(['mdir', '-b', '-i', target, '::'], capture_output=True, text=True)
    return r.stdout.split()

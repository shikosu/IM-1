# Génère font_ref.hex (police provisoire Latin-1 8x16) depuis la police console Lat15-Fixed16
import gzip, struct, sys
data = gzip.open('/usr/share/consolefonts/Lat15-Fixed16.psf.gz').read()
# Format PSF1 : 36 04, mode, taille ; mode bit0 = 512 glyphes, bit1 = table unicode
assert data[0:2] == b'\x36\x04'
mode, bpg = data[2], data[3]
assert bpg == 16
n = 512 if mode & 1 else 256
hsz = 4
glyphs = [data[hsz + i*bpg: hsz + (i+1)*bpg] for i in range(n)]
# table unicode : pour chaque glyphe, valeurs u16 terminées par 0xFFFF (0xFFFE = séquences)
uni = {}
p = hsz + n*bpg
for gi in range(n):
    seq = False
    while True:
        (u,) = struct.unpack('<H', data[p:p+2]); p += 2
        if u == 0xFFFF: break
        if u == 0xFFFE: seq = True; continue
        if not seq: uni.setdefault(u, gi)
# Fichier VOLONTAIREMENT sans commentaire ni repere d'adresse @ : le $readmemh de Gowin lit les
# adresses @xxx avec la largeur de la donnee (8 bits) et les tronque (@100 -> @00) => police corrompue.
# 4096 octets consecutifs, 1 par ligne, adresse d'un caractere = code x 16, bit 7 = pixel de gauche.
out = []
missing = []
for code in range(256):
    if 0x20 <= code < 0x7F or code >= 0xA0:
        gi = uni.get(code)
        if gi is None:
            missing.append(code); rows = bytes(16)
        else:
            rows = glyphs[gi]
    else:
        rows = bytes(16)
    out += [f'{b:02X}' for b in rows]
open(sys.argv[1], 'w').write('\n'.join(out) + '\n')
print('glyphes manquants :', [hex(c) for c in missing])
# apercu
def show(c):
    gi = uni[c]
    for b in glyphs[gi]: print(''.join('#' if b & (0x80 >> i) else '.' for i in range(8)))
show(ord('H')); show(0xE9)

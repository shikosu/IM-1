# Génère la section « tables AZERTY » du moniteur (HID usage → Latin-1)
N = {}; S = {}
def k(code, n, s=None):
    N[code] = n; S[code] = n if s is None else s
# lettres (position QWERTY US → lettre AZERTY)
az = {0x04:'q',0x05:'b',0x06:'c',0x07:'d',0x08:'e',0x09:'f',0x0A:'g',0x0B:'h',0x0C:'i',0x0D:'j',
      0x0E:'k',0x0F:'l',0x11:'n',0x12:'o',0x13:'p',0x14:'a',0x15:'r',0x16:'s',0x17:'t',0x18:'u',
      0x19:'v',0x1A:'z',0x1B:'x',0x1C:'y',0x1D:'w',0x33:'m'}
for c, l in az.items(): k(c, ord(l), ord(l.upper()))
top = ['&','é','"',"'",'(','-','è','_','ç','à']          # rangée des chiffres sans Maj
for i in range(10): k(0x1E+i, ord(top[i]), ord('1234567890'[i]))
k(0x28, 0x0D); k(0x29, 0x1B); k(0x2A, 0x08); k(0x2B, 0x09); k(0x2C, 0x20)
k(0x2D, ord(')'), ord('°')); k(0x2E, ord('='), ord('+'))
k(0x2F, ord('^'), ord('¨')); k(0x30, ord('$'), ord('£'))
k(0x31, ord('*'), ord('µ')); k(0x32, ord('*'), ord('µ'))
k(0x10, ord(','), ord('?')); k(0x34, ord('ù'), ord('%')); k(0x35, ord('²'), 0)
k(0x36, ord(';'), ord('.')); k(0x37, ord(':'), ord('/')); k(0x38, ord('!'), ord('§'))
k(0x64, ord('<'), ord('>'))
# pavé numérique : chiffres avec ou sans Maj
k(0x54, ord('/')); k(0x55, ord('*')); k(0x56, ord('-')); k(0x57, ord('+')); k(0x58, 0x0D)
for i in range(9): k(0x59+i, ord('1')+i)
k(0x62, ord('0')); k(0x63, ord('.'))
# touches d'édition : codes internes (Ctrl-A/B/D/E/F/N/P) lus par readline du moniteur UART ;
# le moniteur v0.1 de référence (monitor_ref.asm) les ignore
EDIT = {0x4A: 1, 0x4C: 4, 0x4D: 5, 0x4F: 6, 0x50: 2, 0x51: 14, 0x52: 16}   # Début, Suppr, Fin, →, ←, ↓, ↑


def packed(base_n):
    """Tables compactées : 2 caractères par mot (code HID pair = octet haut), codes 0x00-0x65 (51 mots chacune).
    Renvoie (texte asm, adresse de TAB_S)."""
    out = []
    n = 0x66 // 2
    for lab, T in (('TAB_N', {**N, **EDIT}), ('TAB_S', {**S, **EDIT})):
        out.append(f'{lab}:')
        for c in range(0, 0x66, 2):
            out.append(f'        .word 0x{(T.get(c, 0) << 8) | T.get(c + 1, 0):04X}     ; HID 0x{c:02X}-0x{c + 1:02X}')
    return '\n'.join(out), base_n + n

if __name__ == '__main__':
    def name(v):
        if v == 0: return '-'
        return {0x0D:'Entree',0x1B:'Echap',0x08:'Retour arriere',0x09:'Tab',0x20:'Espace'}.get(v, f"'{chr(v)}'")
    out = ['', '; =============================================================================',
           '; Tables HID → caractère pour clavier AZERTY français (Latin-1). 0 = pas de caractère.',
           '; Généré par tools/gen_tables.py. Flèches, F1-F12, Suppr… : 0 (ignorées en v0.1).',
           '; =============================================================================']
    for title, base, T in (('sans Maj', 0x0E00, N), ('avec Maj', 0x0E80, S)):
        out.append(f'; ---- {title} ----')
        out.append(f'.org 0x{base:04X}')
        for c in range(128):
            v = T.get(c, 0)
            out.append(f'        .word 0x{v:02X}          ; HID 0x{c:02X} → {name(v)}')
    print('\n'.join(out))

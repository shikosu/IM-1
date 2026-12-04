#!/usr/bin/env python3
"""asmpp.py : petit pré-processeur de macros pour l'assembleur IM-1 (im1asm.py n'a pas de macros).

Macros (chacune se développe en quelques instructions ; elles DÉTRUISENT les registres indiqués) :

  LDV  Rd, VAR           Rd ← mémoire[VAR]                 (LI Rd,VAR ; LW Rd,0(Rd))       détruit : Rd
  STV  Rs, VAR, Rt       mémoire[VAR] ← Rs                 (LI Rt,VAR ; SW Rs,0(Rt))       détruit : Rt

Nombres de 32 bits = 2 mots consécutifs en mémoire : VAR (poids faible), VAR+1 (poids fort).
  CP32  d, s             d ← s                             détruit R1-R3
  ADD32 d, s             d ← d + s                         détruit R1-R3
  SUB32 d, s             d ← d - s                         détruit R1-R3
  ADDK  d, k             d ← d + k   (k : constante 0..65535)    détruit R1-R3
  SUBK  d, k             d ← d - k                         détruit R1-R3
  SHL32 d, n             d ← d << n                        détruit R1-R3
  SHR32 d, n             d ← d >> n                        détruit R1-R3
  CMP32 a, b             R1 ← 0 si a = b, 1 si a > b, 0xFFFF si a < b (non signé)   détruit R1-R3
  CLR32 d                d ← 0                             détruit R1

Branchements avec une constante (utilisés par l'éditeur) :
  BEQI Rs, k, Rt, etiquette    si Rs = k          (LLI/LI Rt,k ; CMP Rs,Rt ; BEQ)   détruit Rt
  BNEI, BLTUI, BGEUI           idem pour ≠, < non signé, ≥ non signé
"""
import re

SIMPLE = {
    'CP32': 'm32cp', 'ADD32': 'm32add', 'SUB32': 'm32sub', 'CMP32': 'm32cmp',
}
WITHK = {'ADDK': 'm32addk', 'SUBK': 'm32subk', 'SHL32': 'm32shl', 'SHR32': 'm32shr'}


def expand(text):
    out = []
    for raw in text.split('\n'):
        code, sep, comment = raw.partition(';')
        m = re.match(r'^(\s*)([A-Za-z0-9_]+:\s*)?(LDV|STV|CP32|ADD32|SUB32|CMP32|ADDK|SUBK|SHL32|SHR32|CLR32|BEQI|BNEI|BLTUI|BGEUI)\s+(.*?)\s*$', code)
        if not m:
            out.append(raw)
            continue
        ind, label, mn, args = m.group(1), m.group(2) or '', m.group(3), m.group(4)
        a = [x.strip() for x in args.split(',')]
        note = f'   ; {raw.strip()}'
        lines = []
        if mn == 'LDV':
            lines = [f'LI   {a[0]}, {a[1]}', f'LW   {a[0]}, 0({a[0]})']
        elif mn == 'STV':
            lines = [f'LI   {a[2]}, {a[1]}', f'SW   {a[0]}, 0({a[2]})']
        elif mn in SIMPLE:
            lines = [f'LI   R1, {a[0]}', f'LI   R2, {a[1]}', f'CALL {SIMPLE[mn]}']
        elif mn in WITHK:
            lines = [f'LI   R1, {a[0]}', (f'LLI  R2, {a[1]}' if a[1].isdigit() and int(a[1]) < 256 else f'LI   R2, {a[1]}'), f'CALL {WITHK[mn]}']
        elif mn in ('BEQI', 'BNEI', 'BLTUI', 'BGEUI'):
            k = a[1]
            small = k.isdigit() and int(k) < 256 or (k.lower().startswith('0x') and int(k, 16) < 256) or (len(k) == 3 and k[0] == "'" and k[2] == "'")
            br = {'BEQI': 'BEQ', 'BNEI': 'BNE', 'BLTUI': 'BLTU', 'BGEUI': 'BGEU'}[mn]
            lines = [(f'LLI  {a[2]}, {k}' if small else f'LI   {a[2]}, {k}'), f'CMP  {a[0]}, {a[2]}', f'{br}  {a[3]}']
        elif mn == 'CLR32':
            lines = [f'LI   R1, {a[0]}', 'SW   R0, 0(R1)', 'SW   R0, 1(R1)']
        first = True
        for l in lines:
            if first:
                out.append(f'{ind}{label}{l}{note}')
                first = False
            else:
                out.append(f'{ind}{l}')
    return '\n'.join(out)


if __name__ == '__main__':
    import sys
    print(expand(open(sys.argv[1], encoding='utf-8').read()))

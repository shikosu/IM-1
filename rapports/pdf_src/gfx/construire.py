#!/usr/bin/env python3
"""Construit « IM-1 carte graphique.pdf » :  python3 rapports/pdf_src/gfx/construire.py
  1. contenu/*.txt (balisage simple, voir convertir) + figures.py + extraits EXACTS des sources du dépôt → document.html (effacé à la fin)
  2. Chromium sans fenêtre (variable CHROMIUM, sinon celui de Playwright) → PDF ; mise_en_page.js coupe les pages et fait le sommaire
Les images de img/ sont fabriquées par images.py. Aucun paquet Python n'est nécessaire ici.
"""
import glob, html, os, re, subprocess, sys
ICI = os.path.dirname(os.path.abspath(__file__))
RACINE = os.path.abspath(os.path.join(ICI, '..', '..', '..'))
sys.path.insert(0, ICI)
import figures
SORTIE = os.path.join(RACINE, 'rapports', 'IM-1 carte graphique.pdf')

REFS = {}            # étiquette → numéro affiché
FIGS = set()

MOTS_V = r'\b(module|endmodule|input|output|inout|wire|reg|signed|parameter|localparam|integer|assign|always|posedge|negedge|if|else|begin|end|case|endcase|default|function|endfunction|generate|endgenerate|genvar|for)\b'
MOTS_A = r'\b(ADD|ADDI|SUB|AND|OR|XOR|LW|SW|LI|LLI|LUI|CMP|B|BEQ|BNE|BLT|BGE|JAL|JALR|RET|CALL|PUSH|POP|TST|NOP)\b'


def colorer(l, lang):
    sep = {'v': '//', 'asm': ';', 'sh': '#', 'cst': '//'}.get(lang, '//')
    m = re.search(r'(?:^|(?<=\s))' + re.escape(sep) if lang == 'asm' else re.escape(sep), l)
    code, com = (l[:m.start()], l[m.start():]) if m else (l, '')
    code = html.escape(code, quote=False)
    if lang == 'v':
        code = re.sub(MOTS_V, r'<b>\1</b>', code); code = re.sub(r"(\d+'s?[bdh][0-9A-Fa-f_]+)", r'<u>\1</u>', code)
    elif lang == 'asm':
        code = re.sub(MOTS_A, r'<b>\1</b>', code); code = re.sub(r'(\.(?:word|equ|org|string))', r'<b>\1</b>', code); code = re.sub(r'(0x[0-9A-Fa-f]+)', r'<u>\1</u>', code)
    return code + (f'<i>{html.escape(com, quote=False)}</i>' if com else '')


def typo(s):
    s = re.sub(r' ([:;?!»%])', ' \\1', s); s = s.replace('« ', '« ')
    s = re.sub(r'(?<=\d) × (?=\d)', '\u00a0×\u00a0', s); s = re.sub(r'\b([Cc]hapitre|figure|annexe) (?=<a|\d|[A-D]\b)', '\\1\u00a0', s)
    s = re.sub(r'(?<=\d) (?=\d{3}(?!\d))', ' ', s)
    s = re.sub(r'(?<=\d) (?=(MHz|GHz|kHz|Hz|ns|µs|ms|s|pt|Mo|Ko|Kbit|Mbit|Mbit/s|Gbit/s|Mo/s|bits|mots|cycles|pixels|broches|lignes|Mpx/s|images|%|×|V|cm)\b)', ' ', s)
    return s.replace("'", '’')


def en_ligne(s):
    morceaux = re.split(r'(`[^`]+`)', s); out = []
    for m in morceaux:
        if m.startswith('`') and len(m) > 1:
            out.append('<code>' + html.escape(m[1:-1], quote=False) + '</code>'); continue
        m = html.escape(m, quote=False)
        m = re.sub(r'\[\[(.+?)\]\]', lambda k: f'<a href="#{ancre(k[1])}">{REFS.get(k[1], "??")}</a>', m)
        m = typo(m)
        m = m.replace('[À VÉRIFIER]', '<span class="av">[À VÉRIFIER]</span>')
        m = re.sub(r'~(.+?)~', r'<sub>\1</sub>', m); m = re.sub(r'\^(.+?)\^', r'<sup>\1</sup>', m)
        out.append(m)
    s = ''.join(out)
    s = re.sub(r'\*\*(.+?)\*\*', r'<b>\1</b>', s)
    return re.sub(r'(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])', r'<i>\1</i>', s)


def ancre(e):
    return 'r-' + re.sub(r'\W', '-', e)


def extrait(chemin, a, b, lang, legende):
    L = open(os.path.join(RACINE, chemin), encoding='utf-8').read().split('\n')[a - 1:b]
    marge = min(len(l) - len(l.lstrip()) for l in L if l.strip())
    corps = ''.join(f'<div data-n="{a + i}">{colorer(l[marge:], lang) or " "}</div>' for i, l in enumerate(L))
    ou = f'<code>{html.escape(chemin)}</code>, lignes {a} à {b}'
    return f'<figure class="code"><div class="l">{corps}</div><figcaption>{en_ligne(legende)} {ou}.</figcaption></figure>'


def convertir(texte, chap, collecte):
    """Balisage : # chapitre | ## section | ### sous-section | - liste | 1. liste | | tableau | ::: couleur Titre … ::: |
    {{fig nom étiquette|légende}} {{img nom largeur étiquette|légende}} {{duo a b étiquette|sous-a|sous-b|légende}}
    {{code chemin a b lang|légende}} | ``` … ``` | $$ formule $$ | **gras** *italique* `code` [[étiquette]] ; titre {#étiquette}"""
    out, L, i, n2, n3 = [], texte.split('\n'), 0, 0, 0
    nf = [0]

    def numfig(e):
        nf[0] += 1
        num = f'{chap}.{nf[0]}'
        if e: REFS[e] = num
        return num

    def leg(num, e, t):
        return f'<figcaption id="{ancre(e)}"><b>Fig. {num}.</b> {en_ligne(t)}</figcaption>'
    while i < len(L):
        l = L[i]
        if not l.strip(): i += 1; continue
        m = re.match(r'(#{1,3}) (.+?)(?: \{#(\S+)\})?$', l)
        if m:
            d, t, e = len(m[1]), m[2], m[3]
            if d == 1: num = str(chap)
            elif d == 2: n2 += 1; n3 = 0; num = f'{chap}.{n2}'
            else: n3 += 1; num = f'{chap}.{n2}.{n3}'
            if e: REFS[e] = num
            idh = ancre(e) if e else f'h-{num}'
            out.append(f'<h{d} id="{idh}"><span class="n">{num}</span>{en_ligne(t)}</h{d}>'); i += 1; continue
        if l.startswith('::: '):
            _, coul, t = l.split(' ', 2); j = i + 1
            while L[j].strip() != ':::': j += 1
            out.append(f'<div class="boite {coul}"><div class="t">{en_ligne(t)}</div>{convertir(chr(10).join(L[i + 1:j]), chap, None)}</div>'); i = j + 1; continue
        if l.startswith('```'):
            lang = l[3:].strip(); j = i + 1
            while not L[j].startswith('```'): j += 1
            out.append('<figure class="code ici"><div class="l">' + ''.join(f'<div>{colorer(x, lang) or " "}</div>' for x in L[i + 1:j]) + '</div></figure>'); i = j + 1; continue
        if l.startswith('$$'):
            out.append(f'<div class="formule">{en_ligne(re.sub(r" {2,}", chr(0x2003), l.strip("$ ")))}</div>'); i += 1; continue
        if l.startswith('{{'):
            while '}}' not in l: i += 1; l += ' ' + L[i]
            tete, *reste = l.strip()[2:-2].split('|'); a = tete.split()
            if a[0] == 'fig':
                num = numfig(a[2]); FIGS.add(a[1]); out.append(f'<figure>{getattr(figures, a[1])()}{leg(num, a[2], reste[0])}</figure>')
            elif a[0] == 'img':
                num = numfig(a[3]); px = 'pix' if a[1] in ('txt_ou', 'tramage_avec', 'arete', 'tex_source') else ''
                out.append(f'<figure class="{px}"><img src="img/{a[1]}.png" style="width:{a[2]}pt">{leg(num, a[3], reste[0])}</figure>')
            elif a[0] == 'duo':
                num = numfig(a[3])
                out.append(f'<figure class="pix"><div class="duo">' + ''.join(f'<div><img src="img/{x}.png">{en_ligne(t)}</div>' for x, t in zip(a[1:3], reste)) + f'</div>{leg(num, a[3], reste[2])}</figure>')
            elif a[0] == 'code':
                out.append(extrait(a[1], int(a[2]), int(a[3]), a[4], reste[0]))
            i += 1; continue
        if l.startswith('|'):
            larg = None
            if l.startswith('|='): larg = l[2:].split(); i += 1
            T = []
            while i < len(L) and L[i].startswith('|'): T.append([c.strip() for c in re.split(r'(?<!\\)\|', L[i].strip()[1:-1])]); i += 1
            col = ''.join(f'<col style="width:{w}%">' for w in larg) if larg else ''
            out.append(f'<table class="{"plein" if larg else ""}">' + (f'<colgroup>{col}</colgroup>' if col else '') + '<thead><tr>' + ''.join(f'<th>{en_ligne(c)}</th>' for c in T[0]) + '</tr></thead><tbody>'
                       + ''.join('<tr>' + ''.join(f'<td>{en_ligne(c.replace(chr(92) + "|", "|"))}</td>' for c in r) + '</tr>' for r in T[1:]) + '</tbody></table>'); continue
        m = re.match(r'(- |\d+\. )', l)
        if m:
            ol = l[0] != '-'; it = []
            while i < len(L) and L[i].strip():
                k = re.match(r'(- |\d+\. )(.*)', L[i])
                if k: it.append(k[2])
                else: it[-1] += ' ' + L[i].strip()
                i += 1
            out.append(('<ol>' if ol else '<ul>') + ''.join(f'<li>{en_ligne(x)}</li>' for x in it) + ('</ol>' if ol else '</ul>')); continue
        P = []
        while i < len(L) and L[i].strip() and not re.match(r'(#{1,3} |- |\d+\. |\||\{\{|:::|```|\$\$)', L[i]): P.append(L[i].strip()); i += 1
        while i < len(L) and not L[i].strip(): i += 1
        intro = i < len(L) and (L[i].startswith('$$') or P[-1].endswith(':'))      # reste avec ce qu'il annonce
        out.append(f'<p{" class=intro" if intro else ""}>{en_ligne(" ".join(P))}</p>')
    return '\n'.join(out)


def corps():
    out = []
    for f in sorted(glob.glob(os.path.join(ICI, 'contenu', '*.txt'))):
        nom = os.path.basename(f)[:-4]; k = nom.split('_')[0]
        chap = int(k) if k.isdigit() else k
        t = open(f, encoding='utf-8').read(); titre = re.match(r'# (.+?)(?: \{#\S+\})?\n', t)[1]
        tete = typo(('Chapitre ' if k.isdigit() else 'Annexe ') + f'{chap}. {titre}')
        out.append(f'<section data-tete="{html.escape(tete)}">{convertir(t, chap, None)}</section>')
    return '\n'.join(out)


def main():
    corps(); c = corps()                       # deux passages : le premier donne les numéros des renvois
    assert '??' not in c, re.findall(r'.{60}\?\?', c)[:5]
    couv = open(os.path.join(ICI, 'couverture.html'), encoding='utf-8').read()
    page = f'<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8"><title>IM-1 : la carte graphique</title><link rel="stylesheet" href="style.css"></head><body><div id="doc">{couv}</div><div id="source">{c}</div><script src="mise_en_page.js"></script></body></html>'
    tmp = os.path.join(ICI, 'document.html')
    open(tmp, 'w', encoding='utf-8').write(page)
    chrom = os.environ.get('CHROMIUM') or sorted(glob.glob(os.path.expanduser('~/Library/Caches/ms-playwright/chromium_headless_shell-*/*/chrome-headless-shell')))[-1]
    base = [chrom, '--headless', '--disable-gpu', '--allow-file-access-from-files', '--virtual-time-budget=30000', '--enable-logging=stderr']
    # 1er passage : le script coupe les pages, Chromium rend la page finie ; 2e passage : cette page, sans script, devient le PDF
    r = subprocess.run(base + ['--window-size=1000,1400', '--dump-dom', 'file://' + tmp], capture_output=True, text=True)
    for l in r.stderr.split('\n'):
        k = re.search(r'CONSOLE.*?"(.*?)", source', l)
        if k: print(k[1])
    assert 'data-pret="1"' in r.stdout, 'la mise en page ne s\'est pas terminée'
    open(tmp, 'w', encoding='utf-8').write(re.sub(r'<script.*?</script>', '', r.stdout, flags=re.S))
    subprocess.run(base + ['--no-pdf-header-footer', '--generate-pdf-document-outline', '--print-to-pdf=' + SORTIE, 'file://' + tmp], capture_output=True, text=True)
    os.remove(tmp)
    inutiles = {n for n, f in vars(figures).items() if n.startswith('f_')} - FIGS
    if inutiles: print('figures non utilisées :', inutiles)
    print(SORTIE, os.path.getsize(SORTIE) // 1024, 'Ko')


if __name__ == '__main__':
    main()

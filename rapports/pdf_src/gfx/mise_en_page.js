// Coupe le contenu de #source en pages A4, numérote les pages, puis remplit le sommaire.
// Aucun outil extérieur : une page = une <div class="page"> de la taille exacte d'une feuille.
// Tout est fait d'un coup au chargement (« load » attend les images et les polices) : Chromium imprime juste après.
window.addEventListener('load', () => {
  if (document.fonts.status !== 'loaded') console.log('ATTENTION : polices pas encore chargées');
  const src = document.getElementById('source'), doc = document.getElementById('doc');
  const pages = []; let cur = null, chap = null, retenues = [];
  const neuve = (ouverture) => {
    const p = document.createElement('div'); p.className = 'page';
    const c = document.createElement('div'); c.className = 'corps'; p.append(c); doc.append(p);
    pages.push({ p, c, chap, ouverture }); cur = c;
  };
  const deborde = () => cur.scrollHeight > cur.clientHeight + 0.5;
  const titre = e => e && /^H[23]$/.test(e.tagName);
  function pageSuivante() {
    // un titre ne reste jamais seul en bas de page
    const avec = [];
    while (titre(cur.lastElementChild) || (cur.lastElementChild && cur.lastElementChild.classList.contains('intro'))) { avec.unshift(cur.lastElementChild); cur.lastElementChild.remove(); }
    neuve(false);
    const f = retenues; retenues = [];
    if (f.some(x => avec.includes(x.apres))) { for (const x of avec) cur.append(x); avec.length = 0; }   // la figure reste sous son titre
    for (const x of f) poser(x, true);
    for (const x of avec) cur.append(x);
  }
  function couperListe(b, corps) {            // tableau ou liste : on remplit la page, le reste passe à la suivante
    const reste = b.cloneNode(true), R = corps(reste), B = corps(b);
    R.replaceChildren(); let n = 0;
    while (B.children.length > 1 && deborde()) { R.prepend(B.lastElementChild); n++; }
    if (deborde()) { while (R.firstElementChild) B.append(R.firstElementChild); return null; }
    if (B.children.length < 2) { while (R.firstElementChild) B.append(R.firstElementChild); return null; }
    if (reste.tagName === 'OL') reste.start = (b.start || 1) + B.children.length;
    return n ? reste : null;
  }
  function poser(b, force) {
    cur.append(b);
    if (!deborde()) return;
    const libre = cur.children.length > 1;
    let reste = null;
    if (b.tagName === 'TABLE' && b.tBodies[0].children.length > 5) reste = couperListe(b, e => e.tBodies[0]);
    else if (b.tagName === 'UL' || b.tagName === 'OL') reste = couperListe(b, e => e);
    if (reste) { pageSuivante(); poser(reste); return; }
    if (!libre) { console.log('TROP HAUT ' + b.outerHTML.slice(0, 90)); return; }
    b.remove();
    if (b.tagName === 'FIGURE' && !force && !b.classList.contains('ici') && !(cur.lastElementChild.classList.contains('intro'))) { b.apres = titre(cur.lastElementChild) ? cur.lastElementChild : null; retenues.push(b); return; }  // figure flottante
    pageSuivante(); poser(b, force);
  }
  for (const s of [...src.children]) {
    chap = s; retenues = [];
    neuve(true);
    for (const b of [...s.children]) poser(b);
    while (retenues.length) { const f = retenues; retenues = []; for (const x of f) { cur.append(x); if (deborde()) { x.remove(); neuve(false); cur.append(x); } } }
  }
  src.remove();
  const no = new Map();
  pages.forEach((g, i) => {
    const n = i + 1; g.n = n; g.p.classList.add(n % 2 ? 'impaire' : 'paire');
    const pied = document.createElement('div'); pied.className = 'pied'; pied.textContent = n; g.p.append(pied);
    if (!g.ouverture) { const t = document.createElement('div'); t.className = 'tete'; t.textContent = n % 2 ? 'IM‑1 · la carte graphique' : g.chap.dataset.tete; g.p.append(t); }
    g.c.querySelectorAll('h1,h2,h3').forEach(h => no.set(h, n));
    const u = g.c.lastElementChild.getBoundingClientRect(), k = g.c.getBoundingClientRect();
    const vide = Math.round((k.bottom - u.bottom) * .75); if (vide > 150) console.log('VIDE page ' + n + ' : ' + vide + ' pt');
  });
  // ---- sommaire ----
  const avant = pages[0].p; let t = null, romain = ['i', 'ii', 'iii', 'iv'], nt = 0;
  const nouv = () => {
    const p = document.createElement('div'); p.className = 'page tdm'; t = document.createElement('div'); t.className = 'corps'; p.append(t);
    const f = document.createElement('div'); f.className = 'pied romain'; f.textContent = romain[nt++]; p.append(f); doc.insertBefore(p, avant);
  };
  nouv(); t.innerHTML = '<h1>Table des matières</h1>';
  for (const [h, n] of no) {
    const l = document.createElement('a'); l.href = '#' + h.id;
    const num = h.querySelector('.n').textContent, tx = [...h.childNodes].filter(x => !(x.classList && x.classList.contains('n'))).map(x => x.textContent).join('');
    l.className = { H1: 'c', H2: 's', H3: 'ss' }[h.tagName];
    l.innerHTML = h.tagName === 'H1' ? `<span><span class="num">${num}</span> ${tx}</span><span>${n}</span>`
      : `<span class="num">${num}</span><span>${tx}</span><span class="pts">${'.'.repeat(120)}</span><span>${n}</span>`;
    t.append(l);
    if (t.scrollHeight > t.clientHeight) { l.remove(); nouv(); t.append(l); }
  }
  console.log('PAGES ' + pages.length + ' + ' + nt + ' de sommaire');
  document.title = document.title; document.body.dataset.pret = '1';
});

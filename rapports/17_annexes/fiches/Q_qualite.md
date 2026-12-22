# Fiche Q — Qualité d'image

Pages : « p.158 (PDF 175) » = imprimée puis PDF. Coûts en cases Gowin, calés sur GOWIN_PAR_MODULE.md, tous [ESTIMATION].
Budget : ≈ 440 cases, 14 BSRAM et 9 macros DSP libres. **Q-3 + Q-4 tiennent aujourd'hui (≈ 140-220). Q-1 + Q-2 (≈ 600-900) exigent que
l'agent A libère de la logique** (les 12 diviseurs pèsent 1 668 cases). Tout est conditionné à un bit d'état ou un code neuf : images actuelles inchangées.

## Signalement (rapport 16)
§15.3, l.844 : « le damier ne doit pas nager (u, v interpolés comme z) ». C'est contradictoire : u, v affines **nagent** sur une face
inclinée (RTR3 p.838-839, fig. 18.6). z est juste parce qu'il vaut K·65536/ze (∝ 1/w), pas u. Écart à mi-travée entre sommets de profondeurs
w0, w1 = r·w0 : 1/2 − 1/(1+r). Pour r = 1,5 : 0,10 de la travée = 6,4 texels sur 64 ; pour r = 2 : 10,7 texels.

---

### Q-1 : textures en perspective correcte, **par pixel**, sans travées (table d'inverses + DSP), en réutilisant z
- Source : RTR3 §18.2, p.838-840 (PDF 855-857), fig. 18.6-18.7.
- Livre : u/w, v/w et 1/w s'interpolent linéairement à l'écran ; puis (u/w)/(1/w) = u, avec une division par pixel.
- Déduction : z (`ucur0`, 16.16) **est déjà** 1/w à une constante près. Aucun attribut ni diviseur de gradient en plus : on remplace
  les attributs u, v par U = u·z/65536, V = v·z/65536 (16 bits, même chemin). La « division par pixel » devient une table 1/m en BSRAM
  et un MULT18 par coordonnée, en pipeline : 1 pixel/cycle. Découper en travées de 8/16 devient inutile (il faudrait des divisions
  par travée ET une seconde interpolation, donc plus de logique).
- Branchement (tri_gfx.v) : setup, avant les numérateurs de `M_SET` (l.665-675), 3 cycles en plus : (u_i·z_i), (v_i·z_i) sur les 2
  multiplieurs (opérandes non signés 16 bits dans 18 signés), résultat >> 16 réécrit dans `vu0..vv2` (l.174). Étages neufs entre `ucur4/5`
  et `upix/vpix` (l.361). `M_FL/F_ADDR` (l.716) attend que le pipeline pixel soit vide.
- Formules (nouveau `SET_STATE[6]`) :
```
  setup : U_i = (u_i · z_i) >> 16 ; V_i = (v_i · z_i) >> 16        (puis interpolés exactement comme u, v aujourd'hui)
  Z = ucur0 borné à [65536, 2^32-1] (négatif → 65536) ; Uq, Vq = ucur4/5 bornés à [0, 2^32-1]
  e = rang du 1 de tête de Z (16..31)
  m  = (Z  << (31-e))[30:21]          10 bits sous le 1 de tête
  Au = (Uq << (31-e))[31:15]          17 bits (U ≤ z dans le triangle : saturer à 2^17-1 si des bits sortent) ; Av idem
  T[m] = floor(2^28 / (2049 + 2m))    1 024 mots de 17 bits, 65 552..131 008 → 1 BSRAM (ROM)
  u_pix = min(65535, (Au · T[m]) >> 17) ; v_pix idem → masque et tidx inchangés
```
  Étages : (a) bornes + e ; (b) 3 décaleurs ; (c) lecture T ; (d) 2 multiplications. +4 cycles de latence ; couleur, z, slot retardés d'autant.
- Vérifié à la main : U/Z = 0,5 (e = 31, m = 0) → Au = 32768, T = 131008, u_pix = 32752 (attendu 32768 : −2^-11).
- Précision : erreur relative ≤ 2^-11, soit ≤ 0,04 texel pour u ≤ 64 texels. L'arrondi de U aux sommets ajoute ≤ 65536/z LSB (1/256 de
  texel) : ≤ 1/16 texel si z ≥ 4096, donc ze ≤ 16·K. **K doit aussi être < ze** (sinon z sature à 65535, R28, et la perspective est
  fausse) : choisir K ≈ plus petit ze de la scène. Avec `TRI_2D`/`TRI_TEX` direct, le CPU doit fournir z ∝ 1/w.
- Gain : image juste (jusqu'à 10 texels d'erreur supprimés, calcul ci-dessus). Coût en temps : setup 96 → ≈ 99-103 cycles (+3 à 7 %),
  0 cycle par pixel, +4 cycles par travée.
- Coût : **+500 à 700 cases** (décaleurs z ≈ 75, U et V ≈ 110 chacun ; encodeur de priorité et bornes ≈ 40 ; multiplexeurs de
  réécriture vu/vv ≈ 100 et des opérandes ≈ 60 ; contrôle ≈ 20), **+1 BSRAM, +1 macro DSP**.
- Bit exact : oui avec le modèle (tout est entier, troncatures écrites) ; image différente de l'affine seulement si bit 6 = 1.
- Risques : timing du décaleur (le couper en 2 étages si besoin) ; sans Z ni transparence, la 1re lecture des tampons suit de ≈ 6 cycles
  le dernier pixel (commentaire l.343) : l'attente du pipeline vide est obligatoire. Dépend de A (logique) ; si A change les
  diviseurs, rien ne change ici. Mipmap : les gradients portent alors sur U, V (voir Q-7).
- Test : quadrilatère damier incliné r = 2, RTL = modèle, et modèle comparé à u exact en flottant (écart ≤ 1 texel) ; cas e = 16 et 31,
  z saturé, mutant « table sans le +1 du milieu d'intervalle ».

### Q-2 : sommets texturés dans le cache (`VERTEX_TEX` + `TRI` texturé)
- Source : RTR3 p.838-839 (PDF 855-856) : chaque sommet porte position, w et (u, v) à travers la géométrie.
- Constat RTL : `im1gfx_geo` n'émet que des `TRI_2D` (en-tête 0x1000, geo_gfx.v l.327). Un objet texturé 3D oblige le CPU à projeter
  lui-même et à envoyer 19 mots par triangle : Q-1 sert peu sans ceci.
- Branchement : cache (l.123) de 4 à 8 mots par entrée (xs, ys, zs, c, u, v) ; codes 0x17 `VERTEX_TEX` (p = n ; x y z c u v, 7 mots)
  et 0x18 `TRI3_TEX` (2 mots, comme `TRI`). La géométrie émet 0x16 + 18 mots ; l'ordre par sommet x y z c u v est exactement celui de
  `TRI_TEX`, donc `txmap` (moteur_gfx.v) est réutilisé et `tri_tx = 1`. Mettre à jour `plen`, `known`, `is3d` (l.225).
  Un sommet écrit par `VERTEX` garde les anciens u, v (le modèle doit faire pareil).
- Gain CPU (2 M mots/s), maillage à V ≈ T/2 : par triangle 2 + 7/2 = 5,5 mots au lieu de 19, soit 364 k contre 105 k tri/s côté
  liaison (la carte mesure 181,8 k petits tri/s non texturés). Et plus aucune projection ni division côté CPU.
- Coût : **+100 à 180 cases** (compteurs d'émission 12 → 18, codes, décodage), **+1 BSRAM** (2 048 × 18), 0 DSP.
- Bit exact : oui (même rastériseur ; nouveaux codes seulement).
- Risques : chemins `od`/`rdq` inchangés ; TRI3_TEX émet 6 mots de plus. Dépend de l'encodage des codes avec les autres agents.
- Test : cube texturé en `VERTEX_TEX`/`TRI3_TEX` = même image que les `TRI_TEX` calculés par le modèle.

### Q-3 : mélange additif et 25 / 75 % (sans DSP)
- Source : RTR3 p.135-139 (PDF 152-156), éq. 5.17-5.18.
- Livre : « over » dépend de l'ordre (arrière vers avant) ; l'additif est indépendant de l'ordre et convient aux lueurs, fumées, feux.
- Déduction : la couleur de la cible est déjà lue (9e, phase 3, `qC`). Seule la fonction de sortie change.
- Branchement : `moy` (tri_gfx.v l.473-477) et `wdata` (l.619) ; nouveaux `SET_STATE[8:7]`, latchés au `go` avec `tr` ; `st` passe à 9 bits.
  Valable si `SET_STATE[5]` = 1. (`BLIT` : mêmes modes dans p[3:2], facultatif, dans moteur_gfx.v.)
```
  00 : moy(s,d)                  (actuel)       01 : moy(moy(s,d), d)   = 25 % de s
  10 : moy(moy(s,d), s)  = 75 % de s            11 : R = min(31, Rs+Rd) ; V = min(63, Vs+Vd) ; B = min(31, Bs+Bd)
```
- Gain : 4 effets au lieu d'1 ; débit identique à 9e mesuré (+27 à +41 % de cycles sur 4 859 px par rapport à l'opaque).
- Coût : **+100 à 160 cases** (2 pixels : second `moy` ≈ 64, additionneurs saturés ≈ 70, multiplexeurs), 0 BSRAM, 0 DSP.
  Un alpha à 16 niveaux demanderait 6 multiplications par cycle (3 macros) et un étage de plus sur `wdata` : non retenu.
- Bit exact : oui (formules entières) ; modes nouveaux seulement.
- Risques : timing BSRAM → 2 additionneurs → `wdata` ; si trop long, précalculer d'un cycle l'adresse `ra` (l.451). L'additif se dessine
  écriture Z coupée. Test : valeurs à la main (additif F800 + 0800 = F800), recouvrement de 2 triangles dans les 2 ordres.

### Q-4 : filtrage « bilinéaire » par tramage des coordonnées de texture
- Source : poids bilinéaires, RTR3 p.158-159 (PDF 175-176), éq. 6.1, et FCG4 p.264 (PDF 279). Le tramage des coordonnées n'est **pas**
  dans ces pages : c'est ma déduction.
- Déduction : choisir au hasard ordonné l'un des 4 voisins avec une probabilité égale à son poids bilinéaire donne, en moyenne sur un
  motif 4×4, le même résultat, pour 1 seul texel lu.
- Branchement : entre `upix/vpix` et `tuu/tvv` (tri_gfx.v l.361, avant les masques) ; nouveau `SET_STATE[9]`.
```
  x0=px[0], y0=py[0], x1=px[1], y1=py[1]
  ru = {x0^y0, y0} ; rv = {x1^y1, y1}            (0..3 ; les 16 couples (ru, rv) apparaissent une fois par tuile 4×4)
  u' = (u_pix + 64·ru - 96) mod 65536 ; v' = (v_pix + 64·rv - 96) mod 65536
  tu = (u' >> 8) & (W-1) ; tv = (v' >> 8) & (H-1)
```
  Les décalages −96, −32, +32, +96 (1/256 de texel) sont les 4 milieux de [−128, +128[ : floor(u − 0,5 + r), r uniforme.
- Gain : supprime les gros carrés en agrandissement ; 0 cycle en plus. Résultat granuleux (motif visible à ×2 en 720p) : à juger à l'écran.
- Coût : **+40 à 60 cases** (2 additionneurs 16 bits), 0 BSRAM, 0 DSP.
- Bit exact : oui. Risque : chemin `ucur4` → saturation → addition → masque avant `p1_ti` (registre de plus si besoin). Compatible Q-1.
- Test : texture 8×8 damier agrandie ×16 : la proportion de texels blancs par tuile 4×4 suit la distance au bord.
- **Vrai bilinéaire, pour mémoire** : 4 bancs de 1 024 × 16 selon (tv[0], tu[0]) = **les mêmes 4 BSRAM** qu'aujourd'hui ; adresse
  d'un banc {tv>>1, tu>>1}, +1 sur la moitié quand le texel de base est impair ; `LOAD_TEX` range alors les 2 texels d'un mot dans les 2
  bancs de colonne de la ligne. Mais 3 interpolations × 3 composantes = 9 multiplications par pixel (≈ 5 macros) et les permutations
  4:1 : ≈ 300-450 cases. Trop cher pour ce budget → 134K.

### Q-5 : éclairage diffus par sommet calculé sur la carte (`VERTEX_N`)
- Source : RTR3 §5.5, p.115 (PDF 132) ; FCG4 p.176 (PDF 191) : évaluer au sommet puis interpoler (Gouraud).
- Déduction : le multiplieur de la géométrie est **inoccupé pendant les 74 cycles de division** (29 + 29 + 16, geo_gfx.v l.293). Les 6
  multiplications d'un éclairage y tiennent : 0 cycle de plus sur les 99 d'un `VERTEX` projeté.
- Branchement : geo_gfx.v, opérandes `ma/mb` (l.103), en parallèle de `P_DIV`, couleur `vc` remplacée avant `P_WC`. Commandes
  `SET_LIGHT` (Lx Ly Lz en Q1.14 **dans le repère de l'objet**, ambiante 0-256) et `VERTEX_N` (x y z, {nx,ny}, {nz,0}, couleur ;
  normale en s8 Q1.7). Le CPU ramène la lumière dans le repère objet une fois par objet (L_obj = Rᵀ·L).
```
  d = nx·Lx + ny·Ly + nz·Lz                        (Q2.21, signé)
  I = min(256, max(0, d >> 13) + amb)              (256 = pleine lumière)
  C8' = (C8 · I) >> 8 pour R, V, B (C8 = couleur 565 étendue) ; couleur rangée = {R8'[7:3], V8'[7:2], B8'[7:3]}
```
- Gain : le CPU n'a plus à calculer de couleur par sommet (3 + 3 multiplications logicielles) : non chiffré. Liaison : 7 mots au lieu de 5.
- Coût : **+150 à 250 cases** (multiplexeurs d'opérandes, registres de la lumière et de la normale, saturation), 0 BSRAM, 0 DSP
  (MULT réutilisé ; l'accumulateur `acc` est libre après les produits de matrice).
- Bit exact : oui (formules entières ; nouveaux codes). Risque : ombrage quantifié en 565 au sommet ; une grande face manque les reflets
  (RTR3 p.115). Dépend : partage le codage des codes avec Q-2.
- Test : sphère à normales connues, couleurs du cache relues = modèle ; n·L < 0 → ambiante seule.

### Q-6 : réflexion par texture sphérique (environnement / « matcap »)
- Source : RTR3 §8.4, p.302-304 (PDF 319-321), éq. 8.28-8.32 ; FCG4 p.272-273 (PDF 287-288).
- Livre : une image de sphère miroir indexée par le vecteur réfléchi r : u = rx/(2m) + 0,5, m = √(rx² + ry² + (rz+1)²).
- Déduction : avec v = (0,0,1) et |n| = 1, r = (2nz·nx, 2nz·ny, 2nz² − 1) donne m = 2nz, donc **u = nx/2 + 0,5** exactement (nz > 0) :
  ni racine ni division, seulement la normale dans le repère de la caméra. La texture peut contenir les reflets spéculaires (fig. 8.12),
  d'où un spéculaire par pixel gratuit.
- Branchement : avec Q-2 + Q-5 : 6 produits (2 lignes de matrice × n) dans la même fenêtre de divisions, résultat écrit dans les mots u, v
  du cache. Pour une texture de 64 texels : u = clamp(nx_e + 16384, 0, 32767) >> 1 ; v = clamp(16384 − ny_e, 0, 32767) >> 1, avec
  nx_e = (m00·nx + m01·ny + m02·nz) >> 7 (Q2.14). Variante 32 texels : >> 2.
- Gain : métal / brillance sans un mot de plus venu du CPU par rapport à `VERTEX_N`.
- Coût : **+60 à 100 cases** en plus de Q-2 + Q-5 ; 0 BSRAM, 0 DSP. Bit exact : oui.
- Risques : projection caméra orthographique (approximation près des bords) ; u, v interpolés affinement, bit 6 (Q-1) à 0 de préférence.
- Test : sphère avec texture « cible » : le centre de la texture tombe au sommet face caméra.

### Q-7 : textures palettisées 4/8 bits et plusieurs textures (atlas)
- Source : RTR3 p.174-175 (PDF 191-192) (compression à taux fixe, DXT1 = 4 bits/texel) ; p.163-166 (PDF 180-183) et FCG4 p.265-266
  (PDF 280-281) (mipmaps). La palette est ma déduction (préférée à BC1).
- Déduction : un bloc BC1 = 64 bits par 4×4 texels, qu'il faudrait lire en un cycle puis interpoler ; une palette donne le même
  4 bits/texel avec une lecture de BSRAM de plus.
- Capacité des 4 BSRAM actuels : 16 bits : 4 096 texels (64×64) ; 8 bits : 8 192 (128×64) ; 4 bits : 16 384 (128×128, ou 16 textures 32×32).
- Branchement : après `tq` (tri_gfx.v l.401, étage P2) un étage palette ; `im1gfx_texmem` garde ses 2 × 2 048 × 16. 8 bits : mot = idx>>2,
  banc = idx[1], octet = idx[0] ; 4 bits : un choix 4:1 en plus. Palette 256 × 16 (1 BSRAM ; en 4 bits, 16 sous-palettes), chargée par
  un `LOAD_PAL` sur le chemin de `LOAD_TEX` (moteur_gfx.v l.392). `SET_TEX` (1 mot) : base dans la mémoire de texture, W, H, format
  → addition de la base à `tidx`. `tx_wl` passe à 3 bits pour W = 128.
- Gain : ×2 à ×4 de texels ; `LOAD_TEX` 64×64 en 4 bits = 512 mots au lieu de 2 048 (≈ 600 cycles au lieu de 2 227-2 397) ; changer de
  texture sans recharger (64×64 16 bits : ≈ 31 µs par rechargement). **Mipmaps** : la chaîne d'une 32×32 (1 365 texels) tient dans
  l'atlas ; niveau choisi **par objet** par le CPU avec `SET_TEX` (0 case). La chaîne d'une 64×64 (5 461) ne tient qu'en 8/4 bits.
  Filtrer les niveaux en espace linéaire dans l'outil PC (RTR3 p.164, PDF 181).
- Coût : **+100 à 180 cases**, **+1 BSRAM**, 0 DSP. Bit exact : oui en 16 bits inchangé ; formats nouveaux sinon.
- Risques : 1 étage de latence (voir attente de Q-1) ; raccords visibles entre objets de niveaux différents.
- Test : même image en 16 bits et en 8 bits avec palette exacte ; 2 textures alternées sans `LOAD_TEX`.

### Q-8 : brouillard par pixel, table indexée par z
- Source : RTR3 §10.15, p.496-498 (PDF 513-515), éq. 10.13-10.16.
- Livre : c = f·c_surface + (1−f)·c_brouillard ; f vient souvent d'une table ; z de tampon n'est pas une distance linéaire.
- Déduction : la table absorbe la non-linéarité (z ∝ 1/ze) : le CPU y met la courbe voulue (linéaire ou exponentielle).
- Branchement : f = T[min(255, zpix >> 7)] (256 × 6 bits, 0..32 ; z ≥ 32 640 = plus proche case) lu en parallèle du texel ; mélange
  sur les 8 bits **après** modulation et **avant** tramage (tri_gfx.v l.409-417), un étage de plus. `SET_STATE[10]` force `usec = 1`
  (l.629). `SET_FOG` : couleur + table (128 mots). `CLEAR` avec la couleur du brouillard.
  `C' = Fc + (((C − Fc) · f) >> 5)` par composante (décalage arithmétique).
- Gain : profondeur visible et plan lointain masqué ; 0 cycle par pixel. Sans matériel, seul un brouillard **noir** par sommet est
  possible (le CPU assombrit les couleurs ; la modulation de texture le propage).
- Coût : **+150 à 220 cases**, +1 BSRAM, +2 macros DSP (3 MULT18). Bit exact : oui.
- Risques : index z grossier au loin (K = 256 : ze > 2 048 → z < 8 192 → 64 cases utiles) ; choisir K. Priorité la plus basse.
- Test : rampe de z, f = 0 → couleur du brouillard exacte, f = 32 → couleur intacte.

## Idées écartées
- MSAA 4× / SSAA 2×2 : couleur ×2 + Z ≈ 5,5 Mo sur 8, et la réduction seule ≈ 576 k cycles (461 k lus + 115 k écrits) sur 1,24 M par image (≈ 47 %).
- A-buffer (RTR3 p.129-130, PDF 146-147) : nombre de fragments par pixel non borné, listes en SDRAM incompatibles avec le pipeline séquentiel.
- Couverture → alpha sur les arêtes (RTR3 p.138-139, PDF 155-156) : deux voisins à 50 % ne couvrent que 75 % (coutures), et il faut trier.
- Bilinéaire exact : 9 multiplications par pixel, ≈ 300-450 cases (voir Q-4).
- Travées de 8/16 pixels pour la perspective : plus de logique et de cycles que la table par pixel (Q-1).
- Compression BC1/DXT par blocs : 64 bits à lire par texel + interpolations ; la palette fait aussi bien (Q-7).
- Cache de texture vers la SDRAM : une seule banque ouverte, pipeline sans attente ; à ≈ 1 raté / 4 px, ≈ (8+5+10)/4 ≈ 6 cycles/px en plus (hypothèse).
- Mipmap par pixel / trilinéaire : niveau par pixel + +1/3 de mémoire, 8 lectures en trilinéaire ; par objet suffit (Q-7).
- Gamma (RTR3 p.141-145, PDF 158-162) : mélange linéaire = tables aller/retour sur 2 pixels par cycle ; corriger les images côté PC.
- Tramage à la sortie vidéo : la source est déjà en RGB565, la recopie de bits en 888 n'a rien à tramer (le tramage 9a est au bon endroit).

## Plus tard (134K)
Vrai bilinéaire sur 4 bancs puis trilinéaire ; cache de texture 4×4 vers la SDRAM avec préchargement (RTR3 p.847-848, PDF 864-865).
Perspective aussi pour les couleurs ; alpha 8 bits texel par texel ; mipmap choisi par triangle ou par pixel.
MSAA 4× avec Z par tuiles en BSRAM ; éclairage spéculaire par pixel ; gamma correct.

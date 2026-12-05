# IM-1 — Rapport 09 : lire une vidéo avec son (mode graphique + I2S)

> Faire jouer une vraie vidéo, image **et** son, à ton IM-1, sur la carte actuelle (une seule Tang Nano 20K).
> Exemple qui sert de fil rouge : **Bad Apple!!** (480 × 360, noir et blanc, 30 img/s, 3 min 39 s, 8,3 Mo en `.mp4`).
> Statut : **v1.0 (05/12/2026)**. Matériel, émulateur, convertisseur et lecteur écrits **et testés en simulation** ; **essayé sur la carte le 5 décembre 2026 (film en noir et blanc : image propre, son très bon)** ; la couleur n'est pas encore documentée sur la carte.

---

## 0. Ce que tu as demandé (05/12/2026)

| Question | Ta réponse |
|---|---|
| But | convertir sur le Mac en quelque chose que le CPU sait lire, et le sortir **avec le son** |
| Conversion sur le Mac | oui |
| Où afficher | sur la carte **actuelle** |
| Son | oui, **sur la carte** (l'ampli MAX98357A intégré) |
| Fluidité | 25 img/s si c'est possible |
| Matériel | tout sur la même carte ; on peut ajouter du Verilog |
| Vidéo | 8,3 Mo, 360p, noir et blanc |

---

## 1. Pourquoi on ne lit pas le `.mp4` directement

Un `.mp4` est une **boîte** qui contient une piste vidéo compressée en **H.264** et une piste son en **AAC**. Ouvrir la boîte, ce n'est rien. Le travail, c'est de **décompresser** :

| | IM-1 | Décodeur H.264, même en petit (320 × 240) |
|---|---|---|
| Calcul | 25,2 MHz ÷ 3 à 5 cycles ≈ **5 à 8 millions d'instructions/s**, 16 bits | des **centaines** de millions d'opérations/s, en 32 bits |
| Mémoire de programme | ~27 K mots | des dizaines de milliers de lignes de C (H.264 + AAC) |

L'écart est de plus de 100 fois. C'est pourquoi les vieilles machines (C64, ZX Spectrum, Amiga) qui jouent Bad Apple utilisent toujours **un format maison préparé sur un PC**. On fait pareil :

```
 ─────────────── MAC ───────────────                 ──────────────── IM-1 ────────────────
 badapple.mp4                                         run play.imx badapple.imv
   │ ffmpeg : 30 img/s, 256×192, 1 bit/pixel                │  PLAY.IMX lit le fichier en flux (CMD18)
   │          son mono 15 750 Hz, 8 bits                     ▼
   │ mkimv.py : ne garde que ce qui CHANGE          ┌── image ──► VRAM (mode graphique) ──► HDMI
   ▼                                                │
 BADAPPLE.IMV (14,4 Mo) ──► carte microSD FAT32 ────┤
                                                    └── son ────► FIFO ──► I2S ──► MAX98357A ──► haut-parleur
```

---

## 2. Les trois choix qui rendent tout ça possible

### 2.1 Image : 256 × 192, 1 bit par pixel… dans la VRAM qui existe déjà

```
256 × 192 pixels × 1 bit = 49 152 bits = 3 072 mots de 16 bits = EXACTEMENT la VRAM actuelle (3 blocs BSRAM)
```

Pas un seul bloc BSRAM en plus : la même mémoire sert **soit** au texte (80 × 30 cases), **soit** à l'image. Un registre choisit (`VID_MODE`). Analogie : c'est la même feuille de papier quadrillé, que tu lis soit comme une grille de lettres, soit comme une grille de points.

Chaque pixel est **doublé** (2 × 2 pixels d'écran) : l'image fait 512 × 384, centrée dans 640 × 480, avec une bordure de la couleur du fond. 256 × 192 est du **4:3**, exactement comme Bad Apple (480 × 360) : aucune bande noire. C'est aussi, à un pixel près, l'écran du ZX Spectrum.

```
 x :  0        64                                   576      640
 y : 0 ┌────────────────────────────────────────────────────────┐
       │                    bordure (fond)                      │
    48 │        ┌──────────────────────────────────────┐        │
       │        │ image 256 × 192, chaque pixel = 2×2  │        │
       │        │ mot k = ligne k/16, colonne 16·(k%16)│        │
       │        │ bit 15 du mot = pixel de GAUCHE      │        │
   432 │        └──────────────────────────────────────┘        │
   480 └────────────────────────────────────────────────────────┘
```

### 2.2 Son : 15 750 Hz, une fréquence qui « tombe juste »

L'ampli MAX98357A de la carte reçoit le son en **I2S** (3 fils : BCLK, WS, DIN). Il lui faut une fréquence d'échantillonnage de sa liste (8, 16, 32, 44,1, 48 kHz… à quelques % près). On choisit :

```
25 200 000 Hz ÷ 50 = 504 000 Hz = BCLK          (division ENTIÈRE : aucune gigue)
504 000 Hz ÷ 32    = 15 750 Hz  = fs            (32 BCLK par trame : 16 bits gauche + 16 bits droite)
15 750 ÷ 30 img/s  = 525 échantillons par image (nombre entier !)
15 750 ÷ 60 Hz     = 262,5 échantillons par balayage
```

15 750 Hz est à −1,6 % de 16 kHz : dans la plage « 16 kHz » de l'ampli. Le **même quartz** cadence l'écran (60,000 Hz) et le son (15 750 Hz) : ils ne peuvent **jamais** se décaler l'un par rapport à l'autre, même au bout de 3 minutes 39.

Les échantillons sont stockés sur **8 bits** (2 par mot) : 15,75 Ko/s, la qualité d'un vieux jeu vidéo, largement suffisante pour un haut-parleur de carte.

### 2.3 Fluidité : 30 img/s plutôt que 25

Ta vidéo est en 30 img/s. L'écran tourne à 60 Hz. À 30 img/s, chaque image reste exactement **2 balayages** : mouvement parfaitement régulier. À 25 img/s il faudrait alterner 2, 3, 2, 2, 3 balayages (saccades), et `mkimv.py` devrait jeter des images. Le budget (§5) montre que 30 tient largement.

---

## 3. Partie A — Le matériel (Verilog, `im1_ref.v`)

### 3.1 Nouveaux registres d'E/S

| Adresse | Nom | Accès | Contenu |
|---|---|---|---|
| `0xF012` | `VID_MODE` | L/É | [0] 0 = texte 80 × 30, **1 = graphique 256 × 192** |
| `0xF013` | `VID_COLORS` | L/É | [7:4] couleur du **fond** (bits à 0 et bordure), [3:0] couleur de l'**encre** (bits à 1). Reset : `0x0F` (blanc sur noir) |
| `0xF014` | `VID_FRAME` | L | compteur d'images (16 bits) : **+1 au début de chaque blanking vertical** (fin de la ligne 479), 60 fois par seconde |
| `0xF070` | `AUD_CTRL` | L/É | [0] **PLAY** (la FIFO se vide au rythme de fs), [1] **AMP** (= broche PA_EN, ampli allumé), [6:4] **VOL** (atténuation : chaque pas = ÷ 2), [7] en écriture : **vider** la FIFO |
| `0xF071` | `AUD_DATA` | É | ajoute un mot = **2 échantillons** 8 bits non signés (`0x80` = silence), octet **haut** joué en premier |
| `0xF072` | `AUD_STAT` | L | [10:0] mots dans la FIFO (0 … 1 024), [14] débordement, [15] **sous-débit** (PLAY = 1 et FIFO vide) ; [15:14] remis à 0 à la lecture |
| `0xF053` | `SD_WORD` | L/É | carte SD par **mots** (§3.5) : écrire = lancer un échange de 16 bits ; lire = le dernier mot reçu **et** lancer le suivant |
| `0xF055` | `SD_WLAST` | L | le dernier mot reçu, **sans** rien relancer |

Tout le reste de la carte mémoire est inchangé (les registres `0xF060`–`0xF062` restent réservés à la SDRAM du rapport 08).

### 3.2 Le contrôleur vidéo : un deuxième chemin dans le même pipeline

Le pipeline du rapport 04 a 3 étages. Le mode graphique ajoute un chemin **à côté** du chemin texte, avec le même retard, et un multiplexeur choisit :

```
          étage t                      étage t+1                    étage t+2
 x, y ─┬─► index texte (row*80+col) ─┐                     ┌─► police[car, ligne] ─► bit ─┐
       │                             ├─►MUX─► VRAM ─► mot ─┤                              ├─►MUX─► couleur ─► palette ─► TMDS
       └─► adresse image             │ VID_MODE           └─► registre (mot, n° du bit) ─┘ VID_MODE
           {gy[8:1], gx[8:5]}  ──────┘
           gx = x−64, gy = y−48 ; bit = gx[4:1] ; dans l'image ? (64 ≤ x < 576, 48 ≤ y < 432)
```

- **Adresse** : `{gy[8:1], gx[8:5]}`. gy/2 = ligne de l'image (8 bits), gx/32 = n° du mot dans la ligne (4 bits). Pas de multiplication : 16 mots par ligne, c'est un simple collage de bits.
- **Bit** : `gx[4:1]` = position du pixel dans le mot (0 = bit 15 = gauche).
- Le **curseur** est masqué en mode graphique.
- Coût : quelques dizaines de LUT, **0 bloc BSRAM**.

### 3.3 Le son : `im1r_audio` (FIFO + émetteur I2S)

```
 CPU ─SW─► AUD_DATA ─► FIFO 1 024 × 16 (1 bloc BSRAM) ─► mot ─► octet haut puis bas ─► signé 16 bits ─►>>VOL─► registre à décalage ─► DIN
                                                                                                            BCLK ÷50, WS ÷32 ─────────► BCLK, WS
```

Chronogramme d'une trame (format I2S « Philips » : WS change **un BCLK avant** le bit de poids fort) :

```
 BCLK  _|‾|_|‾|_|‾|_ … _|‾|_|‾|_|‾|_|‾|_ … _|‾|_|‾|_|‾|_
 WS    ‾‾|_____________ … _______|‾‾‾‾‾‾‾‾ … ________|____     (0 = gauche, 1 = droite)
 DIN   LSB| G15 | G14 | … | G1 | G0 | D15 | … | D1 | D0 | G15…
       période : 31    0     1        14   15    16       30   31
```

- DIN change sur le **front descendant**, l'ampli lit sur le **front montant**.
- Le même échantillon part sur les deux voies (l'ampli joue la gauche ou la moyenne selon SD_MODE).
- **BCLK et WS ne s'arrêtent jamais** (ils dépendent seulement de la PLL vidéo, pas du bouton S1) : la datasheet interdit de les couper quand l'ampli est allumé. C'est `PA_EN` (= SD_MODE) qui allume ou éteint l'ampli ; il vaut 0 au reset.
- FIFO vide avec PLAY = 1 → l'ampli reçoit du silence et le drapeau **sous-débit** passe à 1 : le lecteur s'en sert pour compter les coupures.

**Broches** (dans `im1_ref.cst`) : `hp_bck` 56, `hp_ws` 55, `hp_din` 54, `pa_en` 51. ⚠️ Relevées dans le brochage d'un projet public pour la Tang Nano 20K, **pas dans le schéma officiel** : à vérifier au premier essai (comme les broches SD l'étaient).

### 3.5 Lire la carte par mots : `SD_WORD`

Avec `SD_DATA`, le CPU fait tout lui-même pour chaque octet : lancer l'échange, attendre (≈ 33 cycles), lire, recommencer. Un mot coûte ainsi ≈ 135 cycles, dont la moitié à attendre.

`SD_WORD` confie ça à un petit **séquenceur** : il enchaîne seul les 2 octets (0xFF envoyés, 2 octets reçus), et surtout **lire un mot relance aussitôt l'échange du suivant**. Pendant que le CPU range le mot dans la VRAM, les 16 bits suivants arrivent déjà. Analogie : au lieu d'aller chercher chaque assiette à la cuisine, tu as un serveur qui t'en apporte une nouvelle dès que tu prends la précédente.

```
 séquenceur :  repos ──(lire/écrire SD_WORD)──► octet haut ──(fini)──► octet bas ──(fini)──► repos
                                                   sd_word[15:8]          sd_word[7:0]
 SD_STATUS[0] = 1 pendant tout ce temps : le programme attend 0 avant de lire.
```

- Mesuré dans `tb_sdword_ref` : **66 cycles** pour 16 bits (le SPI à 6,3 MHz en est la limite : 2 × 32).
- Le CRC à la fin d'un secteur : lire le dernier mot de données lance l'échange des 2 octets de CRC ; on les lit avec `SD_WLAST`, qui ne relance rien. On repasse alors en mode octet (`SD_DATA`) pour attendre le jeton du secteur suivant.
- Coût : un compteur d'état de 2 bits, un registre de 16 bits, un multiplexeur sur l'octet envoyé.

**Pourquoi l'avoir ajouté ?** La première version du lecteur lisait par `SD_DATA`. Le test du film entier (§8.1) a montré que sur la pire image, le dessin se faisait rattraper par le balayage (1,4 ms de trop : un bout d'image en retard pendant 1/60 s). Avec `SD_WORD`, le pire dessin passe de 16 ms à environ 8 ms.

### 3.6 Ressources

| | Avant | Après |
|---|---|---|
| BSRAM | 38 / 46 (rapport Gowin du 05/12) | **39 / 46** (+1 : FIFO du son) ; avec l'extension `0x9000` du rapport 08 : 43 / 46 |
| LUT | — | + quelques centaines (FIFO, compteurs, multiplexeurs) : à lire dans le rapport Gowin |

---

## 4. Partie B — Le format `.IMV`

Tous les nombres sont des **mots de 16 bits, octet haut d'abord** (comme les `.IMX` et les secteurs de la carte).

### 4.1 En-tête : le 1er secteur (256 mots)

| Mot | Contenu | Bad Apple |
|---|---|---|
| 0-1 | `'IM' 'V1'` = `0x494D 0x5631` | |
| 2 | version | 1 |
| 3, 4 | largeur, hauteur | 256, 192 |
| 5 | images par seconde | 30 |
| 6 | fréquence du son | 15 750 |
| 7-8 | nombre d'images (32 bits, poids faible d'abord) | 6 572 |
| 9 | drapeaux : bit 0 = il y a du son | 1 |
| 10 | couleurs pour `VID_COLORS` | `0x0F` |

### 4.2 Un enregistrement par image

```
 ┌───┬─────────────────────┬──────────────────────────────────────────┬────────┐
 │ n │ n mots de son        │ jetons de l'image                        │ 0x0000 │
 └───┴─────────────────────┴──────────────────────────────────────────┴────────┘
```

| Jeton | Bits | Effet |
|---|---|---|
| **SAUTE** n | `00nn nnnn nnnn nnnn` | les n mots suivants de l'écran ne changent pas |
| **COPIE** n | `01nn …` | les n mots qui suivent dans le fichier vont à l'écran |
| **REMPLIT** n | `10nn …` | le mot qui suit est écrit n fois |
| fin d'image | `0x0000` | (le reste de l'écran ne change pas) |
| fin du fichier | `0xC000` | après la dernière image |

Exemple : passer d'un écran où seule la ligne 10 change, avec 4 mots modifiés au milieu :

```
 SAUTE 166 (= 10 lignes × 16 + 6)   COPIE 4, w1, w2, w3, w4   0x0000      → 7 mots au lieu de 3 072
```

C'est l'idée des vieux formats d'animation FLI/FLC : on ne stocke que la **différence** avec l'image précédente. Pour Bad Apple : **1 670 octets par image en moyenne** au lieu de 6 144 (×3,7), la pire image fait 4 608 octets.

### 4.3 Le décalage du son (l'astuce qui évite les coupures)

Si l'enregistrement k contenait le son de l'image k, la FIFO serait **vide** au moment où l'image k commence : le temps de lire ce son sur la carte, l'ampli manquerait d'échantillons. Donc `mkimv.py` **avance le son d'une image** :

```
 enregistrement 0 : son des images 0 ET 1     image 0
 enregistrement 1 : son de l'image 2          image 1
 enregistrement k : son de l'image k+1        image k
```

Quand l'image k s'affiche, le son de l'image k+1 est **déjà** dans la FIFO (entre 525 et 1 575 échantillons d'avance, soit 263 à 788 mots : la FIFO de 1 024 mots ne déborde jamais).

---

## 5. Partie C — Le budget temps (le cœur du problème)

À 30 img/s, une image dure **1/30 s = 840 000 cycles**.

### 5.1 Lire la carte

Le lecteur n'utilise **pas** l'API du moniteur (elle charge tout un fichier en RAM). Il lui demande seulement où commence le fichier, puis :

1. il parcourt lui-même la **FAT** pour découper le fichier en **morceaux contigus** (en général un seul) ;
2. il lit chaque morceau d'un seul trait avec **CMD18** (« lire plusieurs secteurs ») : la carte envoie les secteurs à la suite, sans commande ni attente entre deux secteurs.

Avec `SD_WORD` (§3.5), un mot coûte **≈ 70 à 80 cycles** : le SPI à 6,3 MHz en impose 66, et le CPU range le mot précédent pendant ce temps.

### 5.2 Le pire cas de Bad Apple

| Poste | Mots | Cycles |
|---|---|---|
| Pire image (4 608 octets) | 2 304 | 2 304 × ~80 + jetons ≈ 200 000 (mesuré : environ 8 ms) |
| Son d'une image (525 échantillons) | 263 | 263 × ~90 ≈ 24 000 |
| **Total** | | **≈ 225 000 sur 840 000 (27 %)** |

Même le pire cas laisse près des trois quarts du temps libre. En moyenne (1 670 octets par image), le CPU travaille environ 10 % du temps et attend le reste.

### 5.3 La course avec le balayage

On n'a **qu'une** image en mémoire (pas de double tampon : il faudrait 3 blocs de plus). On dessine donc **pendant** que l'écran s'affiche, mais en partant au bon moment :

```
 VID_FRAME +1 (fin de la ligne 479)
   │◄─ 45 lignes de blanking ─►│◄─ 48 lignes de bordure ─►│◄──── image : 2 lignes d'écran par ligne d'image ────►
   │ 1,4 ms                    │ 1,5 ms                    │ 63,5 µs par ligne d'image
   ▼
   le lecteur commence à écrire la ligne 0 de l'image avec 2,9 ms d'avance, et avance en moyenne plus vite que
   le balayage (pire image : ≈ 40 µs par ligne d'image contre 63,5 µs) : il ne se fait jamais rattraper.
```

Le test de l'émulateur vérifie cette règle **mot par mot** : chaque écriture dans l'image doit arriver avant que le balayage n'affiche sa ligne.

---

## 6. Partie D — Le lecteur `PLAY.IMX` (`exemples/play.asm`)

```
 run play.imx badapple.imv
   │
   ├─ nom = 3e mot de la ligne (BUF 0x0F10)
   ├─ API 0x15 : monter, nom, taille   → le moniteur a trouvé le 1er cluster (FS_CL)
   ├─ build : parcours de la FAT       → table des morceaux (secteur, nombre), 62 au plus
   ├─ en-tête (256 mots)               → vérifie 'IMV1', 256 × 192, fps
   ├─ VRAM à 0, VID_MODE = 1, FIFO vidée, ampli allumé
   │
   └─ pour chaque image k :
        ├─ n, puis n mots → AUD_DATA          (son de l'image k+1)
        ├─ attendre VID_FRAME = cible          (cible += 60/fps : +2 à 30 img/s)
        │     déjà dépassée ? → compteur « en retard »
        ├─ k = 0 : PLAY (le son démarre avec la 1re image)
        │  sinon : AUD_STAT[15] ? → compteur « coupures »
        ├─ dessiner : SAUTE / COPIE / REMPLIT jusqu'à 0x0000
        └─ une touche ? → arrêt
   fin : laisser finir le son, CMD12, ampli éteint, mode texte, bilan :
        « badapple.imv : 6572 images, 0 en retard, 0 coupure(s) du son »
```

Détails :
- **Registres** : R4 = variables (`0x6000`), R5 = `0xF050` (carte SD), jamais modifiés ; `getw` (mot suivant du fichier) ne détruit que R1 et R2, ce qui laisse R3 pour l'adresse dans la VRAM.
- **Fin de secteur** : `getw` compte les 256 mots du secteur ; au bout, il lit le CRC par `SD_WLAST`, attend le jeton `0xFE` du secteur suivant (par `SD_DATA`), puis relance `SD_WORD`. Au bout d'un morceau : `CMD12` (arrêt), puis `CMD18` sur le morceau suivant.
- **COPIE rapide** : les mots à copier sont lus par paquets (jusqu'au bout du secteur en cours) dans une boucle de 8 instructions qui lit `SD_WORD` directement ; seul le mot qui franchit un bord de secteur passe par `getw`.
- **Sécurités** : un jeton qui ferait écrire hors de l'image arrête la lecture (erreur `2007`) ; une chaîne de FAT incohérente ou en boucle aussi (`2005`).
- **Codes d'erreur** (affichés en hexadécimal) : `2001` CMD17 refusée, `2002` jeton de données absent, `2003` CMD18 refusée, `2004` fichier en plus de 62 morceaux (recopie-le sur une carte peu remplie), `2005` FAT incohérente, `2006` pas un `.IMV` 256 × 192, `2007` données d'image incohérentes ; `fichier : erreur 1002` = introuvable (codes du moniteur).
- Taille : **1 083 mots** (`0x1000`–`0x143A`).

---

## 7. Mode d'emploi

### Sur le Mac

```bash
brew install ffmpeg                                   # une fois
cd ~/Documents/IM-1
python3 outils/mkimv.py ~/Downloads/badapple.mp4 BADAPPLE.IMV --verifier
python3 outils/mkimx.py exemples/play.asm exemples/PLAY.IMX   # (déjà construit dans le dépôt)
```

Options de `mkimv.py` : `--debut 30 --duree 10` (un extrait), `--seuil 100` (plus de blanc), `--tramage` (pour une vidéo en niveaux de gris), `--sans-son`, `--fps 15`.

Copie `PLAY.IMX` et `BADAPPLE.IMV` sur la carte microSD **FAT32** avec le Finder. Conseil : une carte fraîchement formatée → le fichier est en un seul morceau.

### Sur l'IM-1

```
> run play.imx badapple.imv
```

Une touche (clavier USB ou terminal) arrête. À la fin, le bilan s'affiche.

### Premier essai sur la carte : dans quel ordre vérifier

1. **Le son seul** : au moniteur, `w f070 3` (PLAY + AMP), puis quelques `w f071 c040`… → un « tic ». Rien ? Vérifie les 4 broches du son (§3.3), puis `AUD_STAT` (`r f072`) : le niveau doit descendre.
2. **Le mode graphique seul** : `w f012 1` → l'écran du moniteur devient des points (c'est le texte vu comme une image : normal). `w f012 0` pour revenir.
3. **Un extrait court** : `mkimv.py … --duree 5`, puis le film entier.
4. Le bilan dit « en retard » ou « coupures » ? Note les chiffres : l'émulateur dit 0 et 0, un écart viendrait de la carte SD (latence entre deux secteurs plus longue que prévu).

---

## 8. Tests (tous verts le 05/12/2026)

| Test | Ce qu'il vérifie |
|---|---|
| `tb_gfx_ref` (Verilog) | une image entière décodée pixel par pixel depuis les sorties TMDS : bordure, doublement 2 × 2, couleurs, bits hors image jamais affichés, curseur masqué, `VID_FRAME` +1 pile à la fin de la ligne 479 |
| `tb_audio_ref` (Verilog) | un **décodeur I2S indépendant** (modèle de l'ampli) : période BCLK = 50 cycles, fs = 15 750 Hz, mots de 16 bits, gauche = droite, octet haut d'abord, volume, FIFO sans PLAY, sous-débit, débordement à 1 025 mots, vidage, flux continu, PA_EN |
| `tb_sdword_ref` (Verilog) | lecture par mots contre un **esclave SPI de test** indépendant : 3 octets par `SD_DATA`, 40 mots par `SD_WORD`, `SD_WLAST`, puis un octet par `SD_DATA` (la suite continue sans trou, 86 octets exactement) ; durée d'un échange de 16 bits = 66 cycles |
| `tb_core_av_ref` (Verilog) | le **vrai CPU** exécute un programme (`outils/test_av_prog.py`) : mode graphique, 3 072 mots dessinés et vérifiés à l'écran, registres relus, attente de 2 images avec `VID_FRAME`, 32 échantillons sortis par l'I2S. Le même programme tourne dans l'émulateur, avec les mêmes résultats |
| `test_play_emu` (émulateur, cycles exacts) | vidéo de synthèse très chargée (mire qui bouge + bip) : 90 images **identiques au décodeur Python**, aucune en retard, **aucune écriture après le passage du balayage**, son complet et sans trou, son et image qui démarrent ensemble ; un fichier **coupé en 12 morceaux** (clusters de 512 octets, morceau au-delà du secteur 65 535) ; l'arrêt par une touche ; les erreurs (sans nom, fichier absent, pas un `.IMV`) |
| `test_play_emu BADAPPLE.IMV` | **les 6 572 images de Bad Apple**, de bout en bout : voir §8.1 |

Les bancs ont été vérifiés en **injectant des fautes** : octets du son inversés → 296 erreurs détectées ; bits de l'image inversés → 96 832 erreurs détectées.

### 8.1 Bad Apple en entier dans l'émulateur

`python3 outils/test_play_emu.py BADAPPLE.IMV` : la carte virtuelle (FAT32, clusters de 32 Ko) contient `PLAY.IMX` et le `.IMV` de 14,4 Mo ; le moniteur exécute `run play.imx badapple.imv`, cycle par cycle.

| Mesure | Résultat |
|---|---|
| Images dessinées | **6 572 / 6 572**, chacune **identique** à celle du décodeur Python de référence |
| Cadence | toutes au bon balayage (2 balayages par image), **0 en retard** |
| Pire dessin | **8,2 ms** après le début du blanking ; le balayage n'a jamais rattrapé l'écriture (marge minimale 2,9 ms) |
| Son | **3 450 300 échantillons**, tous joués dans l'ordre, **aucun trou** ; démarrage 0,05 ms après la 1re image |
| Bilan affiché | `badapple.imv : 6572 images, 0 en retard, 0 coupure(s) du son` |

Avant `SD_WORD` (lecture par `SD_DATA`), le même test donnait un pire dessin de 16,1 ms et une écriture 1,4 ms après le passage du balayage : c'est ce qui a motivé le §3.5.

---

## 8bis. Premier essai sur la vraie carte (05/12/2026)

**Résultat : ça marche.** Le son sort proprement et l'image est propre. Ce qui a été relevé, dans l'ordre où ça s'est présenté :

| Constat | Cause | Réglage |
|---|---|---|
| Gowin refuse `hp_bck` (56), `hp_ws` (55), `hp_din` (54) : erreurs `PR2017` « dedicated pin (SSPI) » | Ces trois broches servent aussi à configurer le FPGA (mode SSPI) ; Gowin les réserve par défaut | *Project → Configuration → Place & Route → Dual-Purpose Pin* : cocher **Use SSPI as regular IO** |
| Le moniteur affiche « v0.1 » et `run play.imx` n'existe pas | Le projet Gowin chargeait `monitor_ref.hex` (sans carte SD ni UART) | Mettre `monitor_uart.hex` (v0.2 FAT32) dans `MONITOR_HEX` de `im1r_top`, l'ajouter au projet, **resynthétiser** : le `.hex` est figé dans le bitstream |
| Son d'abord bruité, quel que soit le fichier, le volume ou l'ordre des octets | **Le haut-parleur n'était pas branché correctement** : les deux sorties de l'ampli (MAX98357A est un pont, pas de masse commune) doivent aller aux deux bornes du haut-parleur. Avec un contact approximatif sur une seule sortie, on entend le PWM de l'ampli | Relier les **deux** sorties au haut-parleur (adaptateur ou fils soudés). Le son est alors de très bonne qualité |

**Les broches son 54 / 55 / 56 / 51 sont confirmées** (`hp_din`, `hp_ws`, `hp_bck`, `pa_en`).

### Ce que la chasse au « bruit » a permis de vérifier
Le trajet complet du son a été contrôlé avant de trouver la vraie cause, ce qui lui donne de la valeur :
- le Verilog simulé sort exactement les échantillons de la mémoire pour de la vraie musique (`tb_snip_ref.v` : 2 460 échantillons, 0 écart) ;
- une note pure (`exemples/tone.asm`), une mélodie synthétique et la musique du film (`exemples/SNIP.IMX`, 6 modes) passent par la même chaîne ;
- `mkimv.py` sait fabriquer un son plus doux pour un petit haut-parleur : `--clair` (graves coupés à 200 Hz, pointes écrasées, dither) ou `--passe-haut 200`, `--dither`, `--gain -6`. Le son du film a plus de 95 % de son énergie sous 200 Hz : un petit haut-parleur ne sait pas les rendre, mais ce n'était pas la cause du bruit ici.
- `play.asm` : constante `PVOL` (0x03 = plein volume, 0x13 = ÷2, 0x23 = ÷4).

**Leçon** : une note pure est un signal qui se répète ; un défaut qui se répète à l'identique s'entend comme un timbre, pas comme du bruit. Pour juger un chemin audio, il faut un signal qui ne se répète pas (musique ou mélodie).

## 9. Pour aller plus loin

| Idée | Gain | Coût |
|---|---|---|
| SPI à 12,6 MHz (SCK = horloge ÷ 2) | lecture 2× plus rapide | à valider sur la carte (marges de temps de la carte SD) |
| 2 bits par pixel (4 niveaux de gris) en 256 × 192 | vraies nuances | 6 144 mots : il faut la SDRAM (rapport 08) ou baisser la résolution |
| Son en ADPCM 4 bits | 2× moins de place | un décodeur en assembleur (MUL aide) |
| Double tampon dans la SDRAM | plus jamais de course avec le balayage | après la phase M5 du rapport 08 |
| La carte graphique séparée (2e Tang Nano) | couleurs, plus grande résolution | ton projet de cartes reliées |

---

## 10. Fichiers

| Fichier | Rôle |
|---|---|
| `im1_ref.v` | `im1r_video` (mode graphique, `VID_FRAME`), **`im1r_audio`** (nouveau), registres et séquenceur `SD_WORD` dans `im1r_core`, ports `hp_*` / `pa_en` dans `im1r_top` |
| `im1_ref.cst` | 4 broches du son |
| `tb_av_ref.v` | `tb_gfx_ref`, `tb_audio_ref`, `tb_core_av_ref`, `tb_sdword_ref` |
| `outils/mkimv.py` | convertisseur Mac → `.IMV` (+ décodeur Python de référence, `--verifier`) |
| `exemples/play.asm`, `exemples/PLAY.IMX` | le lecteur |
| `outils/im1emu.py` | registres vidéo/son, FIFO cadencée, `SD_WORD`/`SD_WLAST`, `CMD18`/`CMD12`, `sd_timing`, cartes lues depuis un fichier image |
| `outils/test_av_prog.py`, `outils/test_play_emu.py` | tests |

## 11. Lectures

- Datasheet **MAX98357A** (Analog Devices) : interface I2S, fréquences acceptées, rôle de SD_MODE, ordre de démarrage des horloges.
- Spécification **SD Physical Layer Simplified**, chapitre 7 (mode SPI) : CMD17, CMD18, CMD12, jeton `0xFE`.
- Harris & Harris, chap. 9 (E/S mappées en mémoire), comme le rapport 03.
- Le format **FLC** d'Autodesk Animator : même idée de « delta » entre images.

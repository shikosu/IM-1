# Rapport 10 — Convertir une vidéo (même en couleur) pour l'IM-1

> Exemple suivi : `テイカー_低下_-_重音テト.mp4` — 640 × 360, 30 images/s, 2 min 54 s, H.264 + AAC stéréo, **en couleur**.
> Outil : `outils/mkimv.py`. Résultat : `TETO.IMV` (7,1 Mo), joué par `PLAY.IMX`.

## 1. Ce que l'IM-1 sait afficher (et donc ce qu'il faut fabriquer)

| | Source (.mp4) | Ce que l'IM-1 affiche |
|---|---|---|
| Taille | 640 × 360 | **256 × 192**, chaque pixel doublé en 512 × 384 |
| Couleur | 16 millions de couleurs | **1 bit par pixel** : 2 couleurs parmi 16 (fond + encre) pour tout l'écran |
| Cadence | 30 images/s | 30 images/s (2 balayages de l'écran par image) |
| Son | AAC 44,1 kHz stéréo | **8 bits mono, 15 750 Hz** |
| Codage | H.264 (décoder = trop lourd) | Jetons maison : SAUTE / COPIE / REMPLIT |

La contrainte vient de la mémoire d'écran : 3 072 mots de 16 bits = 49 152 bits = exactement 256 × 192 × 1 bit. Aucune mémoire de plus. Une vraie couleur demande plus de mémoire (SDRAM : voir rapport 08 et §9 du rapport 09).

## 2. Les 5 étapes de la conversion

```
 .mp4 couleur 640x360 30 img/s
   │ 1  fps          ffmpeg garde 30 images par seconde
   │ 2  scale + pad  640x360 → tient dans 256x192 (ici 256x144 + bandes noires de 24 pixels)
   │ 3  gris         R, V, B → un seul niveau de gris (pondération)
   │ 4  1 bit        gris → noir/blanc : seuil, ou tramage de Bayer (motif de points)
   │ 5  jetons       on ne garde que ce qui CHANGE d'une image à l'autre
   ▼
 .IMV  = en-tête (256 mots) + par image : [mots de son] [jetons] 0x0000
```

### Étape 2 — garder les proportions
Une vidéo 16:9 (640 × 360) ne remplit pas l'écran 4:3 (256 × 192) : ffmpeg la réduit à 256 × 144 et ajoute 24 pixels noirs en haut et en bas (`scale=…:force_original_aspect_ratio=decrease` puis `pad`).

### Étape 3 — de la couleur au gris
Par défaut : 0,30 R + 0,59 V + 0,11 B (comme l'œil). Conséquence : **le rouge devient sombre**. Les cheveux rouges du personnage sortent presque noirs. `--melange 0.55,0.35,0.10` donne plus de poids au rouge.

### Étape 4 — du gris au noir et blanc
| Méthode | Option | Rendu | Pour cette vidéo |
|---|---|---|---|
| Seuil | `--trame seuil --seuil 128` | silhouettes dures, plus de gris | un fond gris moyen devient entièrement blanc ou noir : on perd tout |
| Diffusion d'erreur | `--trame ed` | fin mais **scintille** (le bruit change à chaque image) | mauvais : l'image change partout à chaque image, fichier énorme |
| **Bayer** | `--trame bayer` | les gris deviennent des **motifs de points fixes** | **le meilleur** : un gris uniforme donne toujours le même motif, donc rien à réécrire entre deux images |

### Étape 5 — les jetons
Pour chaque image, `mkimv.py` compare les 3 072 mots avec l'image d'avant :

| Jeton | Sens |
|---|---|
| `00nn` SAUTE n | n mots inchangés : rien à faire |
| `01nn` COPIE n | n mots différents, ils suivent |
| `10nn` REMPLIT n | n mots identiques, un seul mot suit |
| `0000` | fin de l'image |

Plus l'image est stable, plus le fichier est petit. Ici : **832 octets par image en moyenne**, 4 124 octets pour la pire (le film Bad Apple : 1 670 en moyenne, 4 608 pour la pire).

## 3. Commandes

```bash
cd ~/Documents/IM-1
# la conversion utilisée ici (≈ 1 min 30) :
python3 outils/mkimv.py "~/Downloads/テイカー_低下_-_重音テト.mp4" TETO.IMV --trame bayer --melange 0.55,0.35,0.10 --verifier

# essayer d'abord sur 15 secondes :
python3 outils/mkimv.py video.mp4 TEST.IMV --debut 30 --duree 15 --trame bayer
```

| Option | Rôle |
|---|---|
| `--trame seuil` / `bayer` / `ed` | méthode noir et blanc (défaut : seuil) |
| `--seuil 128` | niveau de coupure du mode seuil (0 à 255) |
| `--melange R,V,B` | poids des couleurs dans le gris (défaut : 0,30 / 0,59 / 0,11) |
| `--contraste`, `--gamma` | corrigent la vidéo avant la conversion (>1 éclaircit avec gamma) |
| `--couleurs F:E` | couleurs d'affichage **fond:encre**, un chiffre hexa chacun (0 noir, 1 bleu foncé … C rouge clair, F blanc) |
| `--debut`, `--duree` | extrait en secondes |
| `--clair` | son adapté à un petit haut-parleur (graves coupés, pointes écrasées) |
| `--sans-son` | image seule |
| `--verifier` | relit le .IMV et le compare à l'image d'origine |

## 4. Résultats sur cette vidéo (émulateur, comptage des cycles réels)

- 5 221 images, toutes identiques au décodeur de référence ;
- 0 image en retard, 0 coupure du son ;
- dessin le plus long : 7,0 ms, marge sur le balayage : 4,4 ms ;
- 2 741 024 échantillons de son sans trou.

## 5. Les 16 couleurs

Voir le rapport 11 : `--couleur-case` donne 2 couleurs par case de 8 × 8 pixels (1 bloc de mémoire en plus).

## 6. Ce qui n'est pas possible aujourd'hui

- **Une vraie vidéo en couleurs** : le matériel n'a qu'un bit par pixel. `--couleurs` choisit seulement les deux couleurs de tout l'écran (par exemple fond noir, encre rouge clair `0:C`).
- Des **niveaux de gris** sans tramage : 4 niveaux demanderaient 2 bits par pixel = 6 144 mots de VRAM, donc la SDRAM de la carte (piste du rapport 09).

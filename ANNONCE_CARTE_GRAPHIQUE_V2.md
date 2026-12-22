# La carte graphique version 2 est prête

*22 décembre 2026. Pour ceux qui travaillent sur la carte graphique et sur l'OS.*

**La nouvelle carte graphique est écrite, testée en simulation et synthétisée.** Elle tient dans la Tang Nano 20K (61 % de la logique, aucune violation de temps, en 720p comme en 480p). **Elle tourne sur les vraies cartes en 720p depuis le 22/12/2026.**

La documentation complète est dans [`rapports/18_carte_graphique_v2.md`](rapports/18_carte_graphique_v2.md).

## Ce qui est nouveau

| Pour… | Il y a… |
|---|---|
| aller plus vite | triangles 1,7 fois plus rapides, jusqu'à 5,8 fois s'ils sont fins et obliques ; lignes horizontales 9 fois plus rapides |
| la 3D texturée | perspective corrigée, filtrage par tramage, `VERTEX_TEX` et `TRI3_TEX`, plusieurs textures chargées à la fois (`SET_TEX`) |
| les effets | mélange à 25, 50 et 75 %, mélange additif |
| le texte | `SET_TEXT`, puis `GLYPH` : un mot par caractère |
| soulager le CPU | `CALL` : la carte lit elle-même une liste de commandes rangée en SDRAM |

## Ce que ça change pour vous

**Vos programmes actuels** donnent la même image, si les bits 6 à 15 de `SET_STATE` sont à 0. Les nouveautés sont désactivées au démarrage.

**Pour l'OS** :

1. lire `GFX_CAPS` (`0xF0B4`) : 2 = version 2, 0 = ancienne carte ;
2. ranger dans des listes ce qui ne change pas (fenêtres, icônes, fonds) et les redessiner avec `CALL` : 4 mots au lieu de centaines ;
3. écrire le texte avec `SET_TEXT` et `GLYPH` ;
4. dans l'émulateur, utiliser `GfxCard(etape=12)`.

**Pour la carte graphique** : `gfx/tri_gfx.v` a été réécrit, `moteur_gfx.v`, `geo_gfx.v` et `gfx_ref.v` ont été modifiés. La version d'avant est dans `build/lot1/`.

## Essayer

```sh
openFPGALoader -b tangnano20k --ftdi-serial 685377B6BD4D build/syn17/v2_720/gfx/impl/pnr/v2_720.fs
python3 outils/im1send.py exemples/gfx_v2.asm --follow
```

La démo montre un sol en perspective, un cube texturé, un halo et du texte. Le CPU n'envoie que 40 mots par image. Elle doit finir par `RESULTAT : OK`.

## À savoir

- Essayée sur les vraies cartes le 22/12/2026 en 720p : `gfx_cube.asm`, `gfx_tex.asm` et `gfx_v2.asm` finissent par `RESULTAT : OK` (mesures dans le rapport 18). La version 480p n'a pas été essayée.
- La marge de temps en 720p est de 0,68 ns, au-dessus de notre limite de 0,5 ns mais plus petite qu'avant (2,08 ns). Refaire la synthèse après chaque modification du Verilog.
- Il reste 746 cases logiques sous le plafond de 65 %.
- Prochaine grosse amélioration possible : garder 4 banques de SDRAM ouvertes.

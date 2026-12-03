# IM-1 — Rapport 04 : vidéo HDMI en mode texte

> Partir de ton projet `FPAG-HDMI_Test` (mire 640×480 qui fonctionne) pour obtenir un **terminal 80 × 30 caractères** alimenté par la VRAM.
> Deux chantiers : **(A)** remplacer l'IP Gowin chiffrée `DVI_TX_Top` par ton propre émetteur TMDS ; **(B)** remplacer `mire.v` par un générateur de texte.
> ✅ L'encodeur TMDS du §3 a été simulé et comparé à l'algorithme de la norme DVI 1.0 sur 20 000 pixels aléatoires : 0 erreur, décodage correct, disparité bornée à ±8.

---

## 1. Ce qu'on garde et ce qu'on remplace

```
 FPAG-HDMI_Test (aujourd'hui)                  IM-1 (cible)
 ─────────────────────────────                 ──────────────────────────────────────
 Gowin_rPLL   27 → 126 MHz        ── garder ──► idem (c'est une primitive rPLL)
 Gowin_CLKDIV 126 → 25,2 MHz      ── garder ──► idem (primitive CLKDIV)
 vga_timing.v                     ── garder ──► idem (ton code)
 mire.v                           ── remplacer ► text_gen.v  (VRAM + police + palette)
 DVI_TX_Top (IP chiffrée)         ── remplacer ► hdmi_tx.v = 3 × tmds_encoder
                                                   + 4 × OSER10 + 4 × TLVDS_OBUF
 fpga_project.cst                 ── garder ──► idem (mêmes broches 33 à 40)
```

**Conseil de méthode** : fais le chantier A **en premier**, en gardant la mire. Si la mire s'affiche toujours avec ton `hdmi_tx.v`, ton émetteur est validé. Ensuite seulement, tu remplaces la mire par le texte. Ne change qu'une chose à la fois.

---

## 2. Comment marche le HDMI (en vrai : du DVI)

Ton signal est du **DVI** transporté sur un connecteur HDMI. Les écrans HDMI l'acceptent. (Le « vrai » HDMI ajoute des paquets de données pour le son, inutiles ici.)

```
           pixel R (8 bits) ──► encodeur TMDS ──► 10 bits ──► sérialiseur ──► paire D2 (rouge)
           pixel V (8 bits) ──► encodeur TMDS ──► 10 bits ──► sérialiseur ──► paire D1 (vert)
 pixel B + hsync + vsync    ──► encodeur TMDS ──► 10 bits ──► sérialiseur ──► paire D0 (bleu)
           horloge pixel    ──────────────────► 1111100000 ──► sérialiseur ──► paire CLK
```

- **TMDS** = *Transition Minimized Differential Signaling*. Chaque octet devient un symbole de **10 bits**, conçu pour (1) limiter les transitions (moins de rayonnement parasite) et (2) équilibrer les 0 et les 1, ce qu'on appelle l'équilibre DC.
- Pendant les zones **invisibles** (`de = 0`), on n'envoie pas de pixels mais **4 codes de contrôle** spéciaux. Sur le canal bleu, ils transportent `hsync` et `vsync`.
- **Débit** : 10 bits par pixel × 25,2 MHz = **252 Mbit/s par paire**. Le sérialiseur `OSER10` travaille en DDR (2 bits par période) à 126 MHz : 2 × 126 = 252 ✓. C'est pour ça que ta PLL produit 126 MHz = 5 × 25,2 MHz.

---

## 3. L'encodeur TMDS (module complet, vérifié)

```verilog
module tmds_encoder (
    input  wire       clk,       // horloge pixel 25,2 MHz
    input  wire       rst_n,
    input  wire [7:0] d,         // composante couleur (8 bits)
    input  wire [1:0] c,         // {C1, C0} : bits de contrôle (synchros sur le bleu)
    input  wire       de,        // 1 = pixel visible
    output reg  [9:0] q          // symbole TMDS de 10 bits
);
    // ---- Étape 1 : minimisation des transitions (8 -> 9 bits) ----
    wire [3:0] n1_d = d[0]+d[1]+d[2]+d[3]+d[4]+d[5]+d[6]+d[7];       // nombre de 1
    wire use_xnor = (n1_d > 4'd4) || (n1_d == 4'd4 && d[0] == 1'b0);
    wire [8:0] qm;
    assign qm[0] = d[0];
    genvar i;
    generate for (i = 1; i < 8; i = i + 1) begin : g_qm
        assign qm[i] = use_xnor ? ~(qm[i-1] ^ d[i]) : (qm[i-1] ^ d[i]);
    end endgenerate
    assign qm[8] = ~use_xnor;                  // mémorise la méthode utilisée

    // ---- Étape 2 : équilibrage DC (9 -> 10 bits) ----
    wire [3:0] n1_qm = qm[0]+qm[1]+qm[2]+qm[3]+qm[4]+qm[5]+qm[6]+qm[7];
    wire signed [4:0] n1s  = {1'b0, n1_qm};
    wire signed [4:0] diff = n1s + n1s - 5'sd8;   // N1 - N0 = N1 - (8 - N1)
    reg  signed [4:0] cnt;   // disparité accumulée (nb de 1 - nb de 0 déjà envoyés)

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt <= 5'sd0; q <= 10'd0;
        end else if (!de) begin                   // zone invisible : codes de contrôle
            cnt <= 5'sd0;
            case (c)
                2'b00:   q <= 10'b1101010100;
                2'b01:   q <= 10'b0010101011;
                2'b10:   q <= 10'b0101010100;
                default: q <= 10'b1010101011;
            endcase
        end else if (cnt == 0 || diff == 0) begin  // pas de déséquilibre à corriger
            q   <= {~qm[8], qm[8], qm[8] ? qm[7:0] : ~qm[7:0]};
            cnt <= qm[8] ? cnt + diff : cnt - diff;
        end else if ((cnt > 0 && diff > 0) || (cnt < 0 && diff < 0)) begin
            q   <= {1'b1, qm[8], ~qm[7:0]};       // on inverse pour rééquilibrer
            cnt <= cnt + (qm[8] ? 5'sd2 : 5'sd0) - diff;
        end else begin
            q   <= {1'b0, qm[8], qm[7:0]};        // on garde tel quel
            cnt <= cnt - (qm[8] ? 5'sd0 : 5'sd2) + diff;
        end
    end
endmodule
```

**Explication bloc par bloc :**

- **Étape 1 — `qm`** : chaque bit de `qm` dépend du précédent (XOR ou XNOR en chaîne). Ça transforme les zones où les bits alternent souvent en zones plus calmes. Le choix XOR/XNOR se fait selon le nombre de 1 dans le pixel : c'est la règle exacte de la norme DVI. Le bit 8 indique au récepteur quelle méthode a été utilisée.
- **Étape 2 — `cnt`** : c'est un « compte en banque » de 1 et de 0. Si on a déjà envoyé plus de 1 que de 0 (`cnt > 0`) et que le symbole suivant contient lui aussi plus de 1 (`diff > 0`), on **inverse** ses 8 bits de données (le bit 9 = 1 le signale au récepteur). En moyenne, la ligne reste équilibrée.
- **`signed`** : `cnt` et `diff` peuvent être négatifs. En Verilog, il faut les déclarer `signed`, sinon `cnt < 0` est toujours faux et l'équilibrage ne marche plus. C'est un piège classique en Verilog.
- **Codes de contrôle** : les 4 valeurs sont imposées par la norme. Pour le canal bleu, `c = {vsync, hsync}`. Pour le vert et le rouge, `c = 2'b00`.
- **Latence** : 1 cycle (sortie registrée), identique sur les 3 canaux. Ils restent donc alignés.

---

## 4. Sérialisation et sortie différentielle

```verilog
module tmds_lane (
    input  wire       pix_clk,      // 25,2 MHz
    input  wire       serial_clk,   // 126 MHz (5 × pix_clk)
    input  wire       rst_n,
    input  wire [9:0] sym,          // symbole à envoyer
    output wire       out_p, out_n  // paire différentielle vers le connecteur
);
    wire s;
    OSER10 u_ser (
        .Q(s),
        .D0(sym[0]), .D1(sym[1]), .D2(sym[2]), .D3(sym[3]), .D4(sym[4]),
        .D5(sym[5]), .D6(sym[6]), .D7(sym[7]), .D8(sym[8]), .D9(sym[9]),
        .PCLK(pix_clk), .FCLK(serial_clk), .RESET(~rst_n)
    );
    TLVDS_OBUF u_buf (.I(s), .O(out_p), .OB(out_n));
endmodule
```

- **`OSER10`** : primitive Gowin qui prend 10 bits en parallèle à chaque `PCLK` et les sort un par un, en commençant par `D0`. Le TMDS s'envoie **bit de poids faible en premier**, donc `D0 = sym[0]`.
- **`TLVDS_OBUF`** : sortie différentielle (deux broches en opposition). Ce sont les deux primitives qu'utilise l'IP Gowin de ton projet : je les ai trouvées dans `dvi_tx/dvi_tx.vo`.
- **Canal horloge** : une 4ᵉ instance avec `sym = 10'b1111100000` constant. On obtient un signal carré à 25,2 MHz.
- ⚠️ **À vérifier dans la documentation Gowin des E/S programmables (GPIO User Guide)** : les paramètres exacts de `OSER10` (ex. `GSREN`, `LSREN`) pour ta version d'outil. Les noms de ports ci-dessus sont les noms standard.

### Le module `hdmi_tx` qui remplace `DVI_TX_Top`

Garde **les mêmes ports que `DVI_TX_Top`** (`I_rgb_r`, `I_rgb_hs`, `O_tmds_data_p`…). Ainsi tu ne touches pas à `top.v`, tu changes juste le nom du module instancié. Le mappage des canaux est déjà dans ton `.cst` : `tmds_d_p[0]` (broches 35/36) = bleu, `[1]` = vert, `[2]` = rouge.

---

## 5. Le mode texte 80 × 30

### Géométrie

```
 640 pixels / 8 pixels par caractère  = 80 colonnes
 480 lignes / 16 lignes par caractère = 30 rangées      → 2 400 cases

 Pour un pixel (x, y) :
   col   = x[9:3]        (x / 8)
   row   = y[9:4]        (y / 16)
   px    = x[2:0]        colonne du pixel dans le caractère (0..7)
   line  = y[3:0]        ligne du pixel dans le caractère (0..15)
   index = row * 80 + col  = (row << 6) + (row << 4) + col     ← pas de multiplieur !
```

### Format d'une case de VRAM (16 bits)

```
  15    12 11     8 7               0
 ┌────────┬────────┬─────────────────┐
 │ fond   │ texte  │ code caractère  │
 │ (0-15) │ (0-15) │ (ASCII 0-255)   │
 └────────┴────────┴─────────────────┘
   ex. 0x0F48 = 'H' (0x48), texte blanc (F), fond noir (0)
```

### Palette 16 couleurs (valeurs CGA classiques) [PROPOSITION]

| Code | Couleur | RVB | Code | Couleur | RVB |
|---|---|---|---|---|---|
| 0 | noir | `000000` | 8 | gris foncé | `555555` |
| 1 | bleu | `0000AA` | 9 | bleu clair | `5555FF` |
| 2 | vert | `00AA00` | A | vert clair | `55FF55` |
| 3 | cyan | `00AAAA` | B | cyan clair | `55FFFF` |
| 4 | rouge | `AA0000` | C | rouge clair | `FF5555` |
| 5 | magenta | `AA00AA` | D | magenta clair | `FF55FF` |
| 6 | marron | `AA5500` | E | jaune | `FFFF55` |
| 7 | gris clair | `AAAAAA` | F | blanc | `FFFFFF` |

### La police (font ROM) — gabarit pour la dessiner toi-même

**Taille maximale d'un caractère : 8 pixels de large × 16 pixels de haut.** C'est la taille d'une case de l'écran (640 / 80 = 8 et 480 / 30 = 16). Tout ce que tu dessines en dehors n'existe pas.

Mais si tu remplis toute la case, deux lettres voisines se touchent et deux lignes de texte se collent. On réserve donc des **marges** :

```
            colonne : 0 1 2 3 4 5 6 7          bit de l'octet : 7 6 5 4 3 2 1 0
                      ─────────────── ─
 ligne  0  ┐          . . . . . . . │ .   ← marge haute / accents des majuscules (É, À)
 ligne  1  ┘          . . . . . . . │ .
 ligne  2  ┐          # # . . . # # │ .   ← haut des majuscules, chiffres, ascendantes (b d f h k l t)
 ligne  3  │          # # . . . # # │ .
 ligne  4  │          # # . . . # # │ .      accents des minuscules (é è à ù) : lignes 2 à 4
 ligne  5  │          # # . . . # # │ .   ← haut des minuscules « courtes » (a c e m n o r s u…)
 ligne  6  │ corps    # # # # # # # │ .
 ligne  7  │          # # . . . # # │ .
 ligne  8  │          # # . . . # # │ .
 ligne  9  │          # # . . . # # │ .
 ligne 10  │          # # . . . # # │ .
 ligne 11  ┘          # # . . . # # │ .   ← LIGNE DE BASE : bas de toutes les lettres
 ligne 12  ┐          . . . . . . . │ .   ← jambages (g j p q y), cédille (ç)
 ligne 13  │          . . . . . . . │ .
 ligne 14  ┘          . . . . . . . │ .   (le curseur souligné s'affiche sur les lignes 14-15)
 ligne 15             . . . . . . . │ .   ← interligne : toujours vide
                      └── dessin ──┘ └ colonne 7 : toujours vide (espace entre lettres)
```

| Zone | Lignes | Colonnes |
|---|---|---|
| **Zone de dessin maximale conseillée** | 0 à 14 (15 lignes) | 0 à 6 (**7 colonnes**) |
| Majuscules et chiffres | 2 à 11 (**10 lignes de haut**) | 0 à 6 |
| Minuscules « courtes » | 5 à 11 (7 lignes) | 0 à 6 |
| Jambages | 12 à 14 | |
| Toujours vides | ligne 15 et colonne 7 | |

**Exception** : les caractères de dessin de cadres (traits ─ │ ┌ …), si tu en fais un jour, utilisent toute la case (8 × 16) pour se raccorder entre eux.

**Codage** : chaque ligne du dessin devient un octet, **colonne 0 = bit 7** (le pixel le plus à gauche). Le « H » ci-dessus donne :

| Ligne | Dessin | Binaire | Hexa |
|---|---|---|---|
| 0–1 | `........` | 0000 0000 | `00` |
| 2–5 | `##...##.` | 1100 0110 | `C6` |
| 6 | `#######.` | 1111 1110 | `FE` |
| 7–11 | `##...##.` | 1100 0110 | `C6` |
| 12–15 | `........` | 0000 0000 | `00` |

**Le fichier `sw/font.hex`** (déjà créé dans ton dépôt, tout à `00`) contient 256 blocs de 16 octets. Chaque bloc commence par un commentaire et une adresse : caractère n → adresse n × 16, en hexa. Exemple : 'A' = 0x41 → `@410`. Tu remplaces les `00` par tes dessins. Les commentaires `//` sont permis par `$readmemh`. Dessine sur papier quadrillé (8 × 16 cases), puis traduis ligne par ligne.

**Ordre conseillé** : l'espace (0x20, tout vide, déjà fait) → les chiffres 0–9 (utiles pour l'hexa du moniteur) → A–F → les autres majuscules → la ponctuation → les minuscules → les accents.

**Les accents français [PROPOSITION]** : on utilise les codes de la norme **Latin-1 (ISO-8859-1)**, qui sont standard, plutôt que des codes inventés :

| Car. | Code | Car. | Code | Car. | Code | Car. | Code |
|---|---|---|---|---|---|---|---|
| à | `E0` | ç | `E7` | è | `E8` | é | `E9` |
| ê | `EA` | ë | `EB` | î | `EE` | ï | `EF` |
| ô | `F4` | ù | `F9` | û | `FB` | â | `E2` |
| É | `C9` | À | `C0` | ° | `B0` | ² | `B2` |
| £ | `A3` | § | `A7` | µ | `B5` | ¨ | `A8` |

Les codes 0x00–0x1F et 0x7F sont des codes de contrôle (Entrée, Retour arrière…). Ils ne s'affichent pas, tu peux les laisser vides.

### Couleurs : confirmé
Les 16 couleurs (4 bits de fond + 4 bits de texte par case) **tiennent dans le FPGA** : la VRAM de 16 bits par case occupe 3 blocs BSRAM, déjà comptés dans le budget (37 sur 46). La palette ne coûte que quelques LUT.

---

## 6. Le pipeline du générateur de texte

Les BSRAM ont **un cycle de latence**. On ne peut donc pas obtenir la couleur d'un pixel dans le même cycle que sa position. On construit un petit pipeline de 2 étages et on **retarde les synchros d'autant** :

```
 cycle t      : x, y (de vga_timing) → index → adresse VRAM
 cycle t+1    : VRAM rend {attr, car}  → adresse police = {car, line}
 cycle t+2    : police rend 8 bits     → bit = police[7 - px] → couleur = bit ? texte : fond
                                          → vers les encodeurs TMDS

 hsync, vsync, de, px, line, attr : retardés pour arriver au cycle t+2 avec le bon pixel
```

```verilog
    // Retard des signaux de contrôle (2 étages)
    reg [1:0] hs_d, vs_d, de_d;
    reg [2:0] px_d1, px_d2;
    reg [7:0] attr_d2;
    always @(posedge pix_clk) begin
        hs_d  <= {hs_d[0], hs};
        vs_d  <= {vs_d[0], vs};
        de_d  <= {de_d[0], de};
        px_d1 <= x[2:0];  px_d2 <= px_d1;
        attr_d2 <= vram_q[15:8];          // vram_q est déjà en retard d'1 cycle
    end
    wire pixel_on = font_q[3'd7 - px_d2];
    wire [3:0] color = pixel_on ? attr_d2[3:0] : attr_d2[7:4];   // texte : fond
```

Si les colonnes de texte apparaissent **décalées d'un ou deux pixels**, ou si un caractère « déborde » sur son voisin, c'est presque toujours un retard mal compté. Vérifie-le en simulation : regarde `de_d[1]` et le premier pixel d'une ligne.

Remarque : hors de la zone visible, `x` monte jusqu'à 799 et `y` jusqu'à 524. L'index calculé dépasse alors 2 400, mais ça n'a aucune importance : `de = 0`, rien n'est affiché.

### Curseur matériel

- Si `index == CURSOR_POS` **et** `line >= 14` (soulignement) **et** le clignotement est dans sa phase « allumé » → on force `pixel_on = 1`.
- Clignotement : compter les images (fronts de `vsync`). Le bit 5 du compteur change toutes les 32 images, soit environ 0,53 s à 60 Hz.
- Attention : la comparaison `index == CURSOR_POS` doit être faite **au cycle t**, puis retardée de 2 cycles comme le reste.

---

## 7. Défilement de l'écran (*scroll*)

Quand le curseur dépasse la 30ᵉ ligne, il faut tout remonter d'une ligne.

| Méthode | Principe | Coût |
|---|---|---|
| **Logicielle** (v1, proposée) | le moniteur recopie 2 320 cases vers le haut, puis efface la dernière ligne | ≈ 2 320 × (LW 5 + SW 3 + 2 ADDI 6 + BNE 3 = 17 cycles) ≈ 40 000 cycles ≈ **1,6 ms**, invisible à l'œil |
| **Matérielle** (évolution) | registre `SCROLL_ROW` : la vidéo lit la VRAM comme un tampon circulaire, `row_affichée = (row + SCROLL_ROW) mod 30` | instantané, mais l'adressage se complique pour le logiciel |

Commence par la méthode logicielle : elle est simple, et c'est un bon programme de test pour le CPU.

---

## 8. Plan de travail vidéo

1. Simuler `tmds_encoder` seul (le banc de test peut comparer à un tableau de valeurs connues).
2. Écrire `tmds_lane` + `hdmi_tx`, remplacer `DVI_TX_Top` dans `FPAG-HDMI_Test` → **la mire doit s'afficher à l'identique**.
3. Écrire `text_gen` avec une VRAM **pré-remplie** par `$readmemh` (ex. « IM-1 » au milieu de l'écran, toutes les couleurs sur une ligne) et la police.
4. Ajouter le curseur.
5. Brancher le port CPU de la VRAM (rapport 03) : c'est le CPU qui écrit le texte.

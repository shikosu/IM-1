# IM-1 — Rapport 08 : SDRAM 8 Mo et mini compilateur C

> Plan pour (1) brancher les **8 Mo de SDRAM** intégrés à la puce de la Tang Nano 20K et (2) écrire un **petit compilateur C qui tourne sur l'IM-1**.
> Statut : **[PROPOSITION] v0.1 (05/12/2026)**. Les décisions du §0 sont prises ; celles du §8 restent à valider.
> Principe (comme le rapport 07) : **toujours avoir quelque chose qui marche**. Chaque phase a un critère « c'est fini quand… ».

---

## 0. Décisions déjà prises (05/12/2026)

| Question | Choix |
|---|---|
| Où tourne le compilateur ? | **Seulement sur l'IM-1** : `cc hello.c` se lance depuis le moniteur. Le Mac sert seulement à *fabriquer* le compilateur (assembleur `im1asm.py`, émulateur `im1emu.py`), pas à compiler du C. |
| Instructions nouvelles ? | **Oui, quelques ajouts** dans les opcodes réservés → ISA **v1.1** (multiplication et division, §3.5). |
| Niveau de C | **Small-C + `struct`** : `int`, `char`, `unsigned`, pointeurs, tableaux, fonctions, `struct`, `typedef`, `switch`, `#define` simple, `#include`. **Pas de `float`.** |
| Vue de la SDRAM | **Fenêtres de banques** : une zone d'adresses montre un morceau de SDRAM choisi par un registre. On y accède avec des `LW` / `SW` normaux. |

---

## 1. Vue d'ensemble : ce que tu auras à la fin

```
  ┌───────────────────────── IM-1 (Tang Nano 20K) ─────────────────────────┐
  │                                                                         │
  │  > vi hello.c          ← tu écris ton C avec ton éditeur               │
  │  > run cc.imx hello.c  ← compilateur : HELLO.C  → HELLO.S (assembleur) │
  │  > run as.imx hello.s  ← assembleur  : HELLO.S  → HELLO.IMX            │
  │  > run hello.imx       ← ton programme tourne                          │
  │                                                                         │
  │  CPU 16 bits ── BSRAM 64 Ko (code)  ── SDRAM 8 Mo (tables, textes)     │
  │                                         └─ via 2 fenêtres de banques   │
  └─────────────────────────────────────────────────────────────────────────┘
```

Rôle de chaque mémoire, pour imager : la **BSRAM** est ton bureau (rapide, petit) : le code qui s'exécute y reste. La **SDRAM** est le grand placard : le compilateur y range le texte source, la table des symboles et le code produit. La **carte SD** est la bibliothèque : les fichiers qui restent quand on éteint.

---

## 2. Carte mémoire après les changements

```
 Adresse (mot)                                       Matériel
 0x0000 ┌──────────────────────────────────┐
        │ Moniteur (protégé en écriture)   │       BSRAM (existant)
 0x0F00 │ variables moniteur               │
 0x1000 ├──────────────────────────────────┤
        │ RAM utilisateur : programmes      │       BSRAM (existant)
        │ (cc.imx, as.imx, tes .IMX)        │       ~27 K mots utilisables
 0x7C00 │ tampons secteur, historique, pile │
 0x7FFF ├──────────────────────────────────┤
 0x8000 │ VRAM 80 × 30                      │       BSRAM (existant)
 0x9000 ├──────────────────────────────────┤
        │ EXTENSION MONITEUR (4 K mots)     │  ◄──  BSRAM, 4 des 8 blocs libres   [NOUVEAU]
        │ protégée, préchargée, exécutable  │       (§3.6)
 0xA000 ├──────────────────────────────────┤
        │ FENÊTRE 0 (8 K mots)              │  ◄──  SDRAM, banque = BANK0          [NOUVEAU]
 0xC000 ├──────────────────────────────────┤
        │ FENÊTRE 1 (8 K mots)              │  ◄──  SDRAM, banque = BANK1          [NOUVEAU]
 0xE000 ├──────────────────────────────────┤
        │ réservé                           │
 0xF000 ├──────────────────────────────────┤
        │ E/S (+ BANK0, BANK1, SDRAM_STAT)  │       registres                      [NOUVEAU]
 0xF100 │ réservé                           │
 0xFFFF └──────────────────────────────────┘
```

**Pourquoi deux fenêtres de 8 K mots plutôt qu'une de 16 K ?** Pour **copier d'une banque à l'autre** sans passer par la BSRAM : le compilateur lit la source dans la fenêtre 0 pendant qu'il écrit le code produit dans la fenêtre 1.

**Le calcul qui tombe juste** : 8 Mo = 4 194 304 mots de 16 bits = **512 banques × 8 192 mots**. Un registre de banque de 9 bits (0 à 511) suffit pour atteindre toute la SDRAM.

```
 adresse SDRAM (22 bits, en mots) = { BANKn[8:0] , adresse_CPU[12:0] }
                                       9 bits        13 bits  = 22 bits → 4 M mots
```

---

## 3. Partie A — Le matériel

### 3.1 La SDRAM intégrée : ce qu'il faut savoir

| Caractéristique | Valeur | Remarque |
|---|---|---|
| Capacité | 64 Mbit = **8 Mo** | dans le même boîtier que le FPGA |
| Largeur | **32 bits** | un mot SDRAM = **2 mots IM-1** ; les masques `DQM` choisissent la moitié écrite |
| Organisation | 4 bancs × 2 048 lignes × 256 colonnes | **à confirmer dans la doc Gowin** (valeur donnée par la communauté) |
| Contrôleur | **aucun en dur** | il faut l'écrire dans le FPGA (c'est la phase M3) |
| Broches | noms réservés dans le sommet : `O_sdram_clk`, `O_sdram_cke`, `O_sdram_cs_n`, `O_sdram_ras_n`, `O_sdram_cas_n`, `O_sdram_wen_n`, `O_sdram_addr[10:0]`, `O_sdram_ba[1:0]`, `O_sdram_dqm[3:0]`, `IO_sdram_dq[31:0]` | **à vérifier** dans l'exemple SDRAM de nand2mario et la doc Gowin avant de câbler |

**Ce qu'une SDRAM demande** (pour toutes les SDRAM SDR, pas seulement celle-ci) :

1. **Initialisation** à la mise sous tension : attendre ~200 µs, `PRECHARGE ALL`, plusieurs `AUTO REFRESH`, puis `LOAD MODE REGISTER` (latence CAS, longueur de rafale = 1).
2. **Rafraîchissement** : c'est une mémoire à condensateurs, qui se vident tout seuls. Il faut envoyer un `AUTO REFRESH` régulièrement, typiquement **toutes les ~15 µs** (≈ 390 cycles à 25,2 MHz). Valeur exacte à prendre dans la doc. Si tu l'oublies, les données s'effacent **en quelques dizaines de millisecondes** : un test trop court ne le verra pas.
3. **Accès en 3 temps** : `ACTIVE` (ouvrir la ligne) → `READ`/`WRITE` (choisir la colonne) → données après la **latence CAS** (2 ou 3 cycles). Avec l'auto-précharge, la ligne se referme toute seule.

Analogie : une SDRAM, c'est un classeur à 4 tiroirs. Pour lire une feuille, tu ouvres le tiroir (`ACTIVE`), tu prends la feuille (`READ`), puis tu refermes (précharge). Et toutes les 15 µs, quelqu'un doit repasser l'encre sur une page pour qu'elle ne s'efface pas (`REFRESH`).

**Correspondance d'adresse proposée** (22 bits mot IM-1 → SDRAM) :

```
  bit : 21 ............ 11 | 10  9 | 8 ......... 1 | 0
        ligne (11 bits)     | banc  | colonne (8)   | moitié (DQM : bas = [15:0], haut = [31:16])
```

**Horloge** : la SDRAM tourne sur **la même horloge que le CPU (`clk_pix`, 25,2 MHz)**. Il n'y a donc aucun passage entre domaines d'horloge. C'est lent pour une SDRAM, mais c'est permis et ça simplifie tout. L'horloge envoyée à la puce (`O_sdram_clk`) est **inversée** par rapport à `clk_pix`, pour que les données soient stables au moment où on les échantillonne. Cette astuce classique est à vérifier sur la carte (phase M3).

**Latence estimée** pour un `LW` dans une fenêtre : environ **8 à 12 cycles** au lieu de 5, un peu plus si un rafraîchissement est en cours. C'est une estimation, à mesurer en M3.

### 3.2 Apprendre au CPU à attendre (signal `d_ready`) : ✅ fait (phase M1, 05/12/2026)

Avant M1, `im1r_cpu` **supposait** que la donnée arrive 1 cycle après l'adresse (état `S_MEM` → `S_WB`). La SDRAM ne peut pas tenir ce délai. Le CPU a maintenant une entrée **`d_ready`** : tant qu'elle vaut 0, il **reste sur place** sans rien changer (PC, IR, `d_addr`, `d_wdata`, registres, drapeaux).

```
  LW :  EXEC ──► MEM ──┬── d_ready = 0 : on reste en MEM
                       └── d_ready = 1 ──► WB ──► FETCH        (d_rdata valide pendant WB)

  SW :  EXEC ──► FETCH ─┬── d_ready = 0 : on reste en FETCH
                        └── d_ready = 1 ──► DECODE ──► ...
```

`d_ready` n'est consulté que dans **deux états**, MEM et FETCH. Le contrat avec une mémoire lente :

| Règle | Pourquoi |
|---|---|
| La **demande** est l'impulsion `d_re` (LW) ou `d_we` (SW) du 1er cycle d'attente | ce sont des impulsions d'un seul cycle, même si l'attente dure 20 cycles : un registre « destructif » (FIFO clavier) n'est donc lu qu'une fois |
| `d_ready` doit tomber **dans ce même cycle** : c'est une fonction **combinatoire** de `d_re`, `d_we` et `d_addr` | sinon le CPU verrait `d_ready = 1` et avancerait trop tôt |
| `d_addr` et `d_wdata` restent **stables** jusqu'à la fin de l'attente | le CPU ne les modifie qu'à l'EXEC suivant |
| `d_rdata` doit être valide le cycle qui **suit** le dernier cycle à 0 | c'est le cycle WB, où le CPU recopie la donnée dans `rd` |

**Pourquoi le `SW` attend en FETCH et pas dans un nouvel état ?** Parce qu'un état de plus ajouterait 1 cycle à **tous** les `SW`, même vers la BSRAM, et les chronogrammes changeraient. Avec `d_ready = 1` en permanence, le CPU se comporte exactement comme avant (vérifié, voir M1). Conséquence à connaître : après un `SW` lent, le FETCH de l'instruction suivante est refait **après** l'écriture. Si le `SW` visait justement l'adresse de l'instruction suivante, c'est la **nouvelle** valeur qui s'exécute (en BSRAM c'est l'ancienne, rapport 02 §6). Aucune importance ici, puisqu'on n'exécute pas de code depuis la SDRAM (décision D4).

**Règle d'or de cette phase** : pour la BSRAM, la VRAM et les E/S, `d_ready` vaut 1 en permanence, donc **zéro cycle de plus**.

**Écritures (`SW`)** : on commence **simple**, le CPU attend la fin de l'écriture. Une optimisation (tampon d'une écriture en attente) pourra venir plus tard.

**Branchement côté SDRAM (M5)** : `d_ready = ~( ((d_re | d_we) & sel_sdram) | sdram_busy )`, avec `sdram_busy` un registre mis à 1 par le contrôleur dès qu'il accepte la demande et remis à 0 quand la donnée est prête.

**À ne pas confondre** : `d_ready` ne concerne que la **mémoire de données**. Le diviseur de l'ISA v1.1 (§3.5) aura sa propre attente dans l'état `S_EXEC` (voir M2).

### 3.3 Le contrôleur SDRAM

Machine d'états du contrôleur (une seule requête à la fois, pas de rafale) :

```
   reset
     │
     ▼
  ┌──────────┐ 200 µs  ┌────────────┐  ┌───────────┐  ┌──────────┐
  │ INIT_WAIT│────────►│PRECHARGE   │─►│ REFRESH×n │─►│ LOAD MODE│
  └──────────┘         │ ALL        │  └───────────┘  └────┬─────┘
                       └────────────┘                      │
                                                           ▼
            compteur ≥ ~390 cycles                    ┌────────┐
          ┌──────────────────────────────────────────│  IDLE  │◄──────────┐
          ▼                                          └───┬────┘           │
     ┌─────────┐                                req LW   │  req SW        │
     │ REFRESH │──────────────────► IDLE                 ▼                │
     └─────────┘                              ┌────────────────┐          │
                                              │ ACTIVE (ligne) │          │
                                              └───────┬────────┘          │
                                     ┌────────────────┴──────────┐        │
                                     ▼                           ▼        │
                              ┌─────────────┐             ┌────────────┐  │
                              │ READ + AP   │             │ WRITE + AP │  │
                              │ attendre CL │             │ (DQM moitié)│ │
                              └──────┬──────┘             └─────┬──────┘  │
                                     └──── ready = 1 ───────────┴─────────┘
```

- **Priorité** : un rafraîchissement dû passe **avant** une requête du CPU. Le CPU attend un peu plus, c'est tout.
- **Écriture de 16 bits dans un mot de 32 bits** : on présente le mot sur les deux moitiés du bus et on masque l'autre moitié avec `DQM`. Il n'y a pas de lecture-modification-écriture.
- **Règle « from scratch »** : tu écris ton propre contrôleur. Les contrôleurs existants (exemple de nand2mario pour la Tang Nano 20K, IP Gowin « SDRAM Controller HS ») servent seulement de **référence** pour comparer en cas de doute sur les broches ou les timings.

### 3.4 Fenêtres et registres d'E/S

| Adresse | Nom | Accès | Bits | Description |
|---|---|---|---|---|
| `0xF060` | `BANK0` | L/É | [8:0] | banque montrée dans la fenêtre 0 (`0xA000`–`0xBFFF`) |
| `0xF061` | `BANK1` | L/É | [8:0] | banque montrée dans la fenêtre 1 (`0xC000`–`0xDFFF`) |
| `0xF062` | `SDRAM_STAT` | L | [0] initialisation terminée | un `LW`/`SW` dans une fenêtre **avant** la fin de l'initialisation attend (pas d'erreur silencieuse) |

Ajout au décodeur d'adresses du rapport 03 §3 :

```verilog
    wire sel_win0 = (d_addr[15:13] == 3'b101);   // 0xA000–0xBFFF
    wire sel_win1 = (d_addr[15:13] == 3'b110);   // 0xC000–0xDFFF
    wire sel_sdr  = sel_win0 | sel_win1;
    wire [21:0] sdr_addr = { sel_win1 ? bank1 : bank0, d_addr[12:0] };
```

Les adresses `0xF060`–`0xF062` sont libres aujourd'hui (vérifié dans `im1_ref.v`). Au reset, `BANK0 = 0` et `BANK1 = 1`.

### 3.5 ISA v1.1 : multiplication et division (opcode `0xA`)

Le rapport 01 §9 réservait déjà `0xA` à `MUL`/`MULH`. Proposition : **un seul opcode, format R**, et le champ `fn` choisit l'opération. Les opcodes `0xB` (octets) et `0xC` (interruptions) restent libres pour leurs usages prévus.

| fn | Mnémonique | Opération | Durée |
|---|---|---|---|
| `000` | `MUL rd, rs1, rs2` | rd ← (rs1 × rs2)[15:0] (même résultat signé ou non) | 3 cycles (comme toute instruction : le bloc DSP calcule pendant EXEC) |
| `001` | `MULHU rd, rs1, rs2` | rd ← (rs1 × rs2)[31:16], non signé | 3 cycles |
| `010` | `MULH rd, rs1, rs2` | rd ← (rs1 × rs2)[31:16], signé | 3 cycles |
| `011` | *réservé* | → HALT | |
| `100` | `DIVU rd, rs1, rs2` | quotient non signé | **20 cycles** (3 si diviseur = 0), état `S_DIV` propre au diviseur |
| `101` | `REMU rd, rs1, rs2` | reste non signé | ~16 cycles |
| `110` | `DIV rd, rs1, rs2` | quotient signé (arrondi vers 0, comme en C) | 20 cycles |
| `111` | `REM rd, rs1, rs2` | reste signé (signe du dividende, comme en C) | 20 cycles |

**Cas particuliers** (convention RISC-V, pour ne jamais planter) : division par 0 → quotient = `0xFFFF`, reste = dividende ; `−32768 / −1` → quotient = `−32768`, reste = 0.

**Encodage, exemple** : `MUL R1, R2, R3` → `1010 001 010 011 000` → `1010 0010 1001 1000` = **`0xA298`**.

Ce qu'il faut mettre à jour : rapport 01 (nouvelle section, version 1.1), fiche ISA (HTML/PDF), `im1r_cpu`, `im1asm.py`, `im1emu.py`, `tb_cpu_ref`. **Les programmes existants ne changent pas** : aucun n'utilise `0xA`, qui faisait HALT jusqu'ici.

### 3.6 Extension du moniteur en BSRAM (`0x9000`–`0x9FFF`)

Problème : la zone du moniteur `0x0000`–`0x0EFF` est **presque pleine** (README). Or il faudra ajouter du code système : test mémoire, API fichiers en flux (§4.2).

Proposition : utiliser **4 des 8 blocs BSRAM libres** (rapport Gowin : 38/46 utilisés) pour une **extension de 4 K mots**, préchargée depuis un `.hex` comme le moniteur, **protégée en écriture** et **exécutable**. Pour qu'elle soit exécutable, le port instructions (`i_addr`) doit savoir lire ailleurs que dans la RAM principale. On ajoute donc un petit multiplexeur avec sélection mémorisée d'un cycle, exactement le même principe que `rsel` côté données (rapport 03 §3).

Après ça, il resterait **4 blocs BSRAM libres** de marge.

✅ **Écrit en M6** (module `im1r_extrom` : 4 096 mots, deux ports de lecture, **aucun port d'écriture**, donc protégée « de fait » ; `EXT_HEX` = `monitor_ext.hex`). Côté instructions : `ext_sel_q` (mémorise `i_addr[15:12] == 9`) choisit entre la sortie de la RAM et celle de la ROM, `i_data = ext_sel_q ? ext_i_q : ram_i_q`. Côté données : `sel_ext` et le code `rsel = 7`. Les écritures dans `0x9000`–`0x9FFF` n'atteignent rien (ni RAM, ni VRAM). **Budget BSRAM** : base option A 40/46 + 4 = **44/46** ; le maître `im1_ref.v` (option C, déjà 46/46) passerait à 50/46 : il ne sert qu'à la simulation, comme avant.

---

## 4. Partie B — Logiciel système

### 4.1 Émulateur et outils Mac (à faire **avant** le matériel)

C'est la clé du plan : si `im1emu.py` connaît la SDRAM et `MUL`/`DIV`, tu peux **écrire et tester le compilateur dans l'émulateur** pendant que le matériel avance en parallèle.

| Outil | Ajouts |
|---|---|
| `im1emu.py` | ✅ **fait (M4)** : SDRAM de 4 M mots (créée à la première écriture), registres `BANK0` (`0xF060`, reset 0) / `BANK1` (`0xF061`, reset 1) sur 9 bits, fenêtres `0xA000` et `0xC000`, `SDRAM_STAT` (`0xF062`) = 1, extension `0x9000`–`0x9FFF` (exécutable, protégée en écriture, chargée avec `load_ext`), opcode `0xA` (M2). **Durée** : `sdram_wait` cycles de plus par `LW`/`SW` dans une fenêtre (défaut **6**, donc `LW` = 11 cycles, `SW` = 9 : c'est une **estimation** tirée de §3.1, à remplacer par la mesure de M3 ; `sdram_wait=0` pour une SDRAM aussi rapide que la BSRAM). **`sdram_fill`** : valeur de départ de la SDRAM (défaut 0 ; la vraie puce contient n'importe quoi au démarrage, essaie `0xA5A5` pour débusquer un programme qui compte sur des zéros). Les « nouvelles opérations de l'API fichiers » sont du **code du moniteur** (phase M6) : l'émulateur exécute le vrai moniteur, il n'a rien à ajouter |
| `im1asm.py` | ✅ **fait** : mnémoniques `MUL`…`REM` (M2) ; directive **`.include "FICHIER"`** (M4) : chemin relatif au fichier qui inclut, 8 niveaux au plus, erreur claire pour un fichier absent ou une inclusion circulaire. `Asm(texte, base_dir)`, et `expand_includes()` à appeler **avant** `asmpp.expand` quand un fichier inclus contient des macros ; `im1asm.py`, `im1send.py`, `mkimx.py` et `im1sd.py` donnent le dossier du fichier source. Les numéros de ligne des messages d'erreur sont ceux du texte **après** inclusion |
| Tests | ✅ `test_muldiv_emu.py` (M2) et **`test_sdram_emu.py`** + **`test_asm_include.py`** (M4), tous dans `run_tests.sh` |

### 4.2 Moniteur : nouvelles commandes et API fichiers en flux

**Commandes** :

| Commande | Rôle |
|---|---|
| `bk [n0] [n1]` | affiche ou change `BANK0` / `BANK1` |
| `mt [n] [s]` | **test mémoire** de *n* banques (hexa, 1 à 200 ; défaut **200** = toute la SDRAM) : motif dépendant de l'adresse **et de la banque** (`adresse XOR banque × 0x9E37`) écrit par la fenêtre 0, relu par la fenêtre 1, puis **pause de *s* secondes** (défaut 10 ; `mt n 0` = sans pause) et seconde relecture (teste le rafraîchissement). Affiche `MT : OK` ou `MT : ECHEC, erreurs : n` + le détail des 4 premières. **Détruit** le contenu de la SDRAM ; `BANK0` et `BANK1` sont remises comme avant |

Les commandes existantes (afficher, modifier, `s`/`l` secteurs) marchent **déjà** dans les fenêtres, puisque ce sont des adresses comme les autres.

**API fichiers** : aujourd'hui (API `0x15`), on lit ou on écrit **un fichier entier d'un coup** vers une adresse CPU. Un fichier source de 40 Ko ne tient dans aucune fenêtre, et le compilateur écrit sa sortie au fur et à mesure. Il faut donc lire et écrire **en flux** :

| R1 | Opération (nouvelle) | Arguments | Retour |
|---|---|---|---|
| 6 | ouvrir en lecture (position 0) | nom déjà choisi (op 1) | R1 = 0 / `E_NOTF` / `E_ISDIR` |
| 7 | lire la suite | R2 = destination, R3 = mode (comme op 3), R4 = nombre max de mots | R1, R2 = mots lus (0 = fin) |
| 8 | créer en écriture (vide) ; remplace un fichier du même nom | nom déjà choisi | R1 |
| 9 | ajouter à la fin | R2 = source, **R3 = mode** (0 = 2 octets par mot, octet haut d'abord ; 1 = 1 octet par mot), R4 = nombre d'**octets** | R1 |
| 10 | fermer (écrit la taille et le 1er cluster dans le dossier) | — | R1 |

**Réalisé (M6)** : un seul flux de lecture et un seul flux d'écriture à la fois, mais **les deux ensemble** (c'est la copie). Op 7, 9 ou 10 sans ouverture réussie : `E_STATE` = `0x1009` (nouveau code). Une opération autre que 6 à 10 rend `E_NAME` (`0x1003`). **Contraintes** : entre l'op 8 et l'op 10, ne pas utiliser les opérations 4 et 5 (elles se servent des mêmes variables du moniteur) ; l'op 1 peut changer le nom entre-temps (l'extension garde sa propre copie du nom à écrire). Le fichier remplacé reste lisible jusqu'à l'op 10, qui libère alors ses anciens clusters. Si la carte est pleine, l'op 9 rend `E_FULLC` ; le fichier garde ce qui a été écrit avant, et un flux jamais fermé ne touche pas à l'ancien fichier (des clusters sont perdus, `fsck.fat` les signale seulement comme non référencés).

Les opérations 0 à 5 **ne changent pas**. L'écriture en flux est la partie la plus délicate : il faut **allouer les clusters FAT32 au fur et à mesure**. Test : `fsck.fat` dans l'émulateur, comme `test_fs_emu.py`.

### 4.3 L'assembleur sur l'IM-1 (`as.imx`)

Le compilateur produit du **texte assembleur**. Il faut donc d'abord un assembleur **qui tourne sur la carte**. C'est aussi un excellent premier gros programme pour valider la SDRAM et l'API en flux.

- **Même langage que `im1asm.py`** : étiquettes, instructions, pseudo-instructions (`NOP MOV CMP TST NEG INC DEC LI J CALL RET JR PUSH POP`), `.org`, `.word`, `.string`, `.equ`, `.include`, commentaires.
- **Deux passes**, table des étiquettes **en SDRAM** (des milliers d'étiquettes possibles).
- Sortie : un `.IMX` (même format que `mkimx.py`).
- **Critère** : chaque `exemples/*.asm` (dont `vi.asm`, 47 Ko de source) assemblé **sur l'IM-1** donne un `.IMX` **identique octet pour octet** à celui fabriqué sur le Mac.

---

## 5. Partie C — Le compilateur `cc.imx`

### 5.1 Le langage accepté

| Élément | Oui / non | Remarque |
|---|---|---|
| `int`, `unsigned`, `char`, `void` | ✅ | **tous sur 16 bits** (§5.2) |
| pointeurs, `&`, `*`, arithmétique de pointeurs | ✅ | |
| tableaux (1 dimension, puis 2 dimensions si simple) | ✅ | |
| fonctions, récursivité, variables locales et globales | ✅ | |
| `if` `else` `while` `do` `for` `break` `continue` `return` | ✅ | |
| `switch` / `case` / `default` | ✅ | phase C3 |
| `struct` (`.`, `->`, imbrication, tableaux de structs, `sizeof`) | ✅ | phase C3 |
| `typedef` | ✅ | phase C3 |
| tous les opérateurs entiers, y compris `* / %`, `<< >>`, `&& \|\|`, `?:`, `+=` et compagnie | ✅ | `*` `/` `%` → `MUL`/`DIV`/`REM` (ISA v1.1) |
| constantes : décimal, hexa, caractère `'a'`, chaînes `"…"` avec `\n` `\t` `\0` `\\` | ✅ | |
| `#define NOM valeur`, `#include "FICHIER"` | ✅ | macros **sans** paramètres |
| `float`, `double`, `long` | ❌ | `long` éventuellement plus tard par bibliothèque |
| `union`, `enum`, pointeurs de fonction, `#if`/`#ifdef`, macros à paramètres | ❌ | évolutions possibles (§9) |
| plusieurs fichiers `.c` + éditeur de liens | ❌ | un seul fichier ; la bibliothèque arrive par `.include` |

### 5.2 Modèle de données : conséquence de l'adressage par mots

L'IM-1 adresse des **mots de 16 bits**, pas des octets. Donc en C sur l'IM-1 :

| | Sur ton Mac | Sur l'IM-1 |
|---|---|---|
| `sizeof(char)` | 1 (8 bits) | **1 (16 bits !)** |
| `sizeof(int)` | 4 | **1** |
| `sizeof(int *)` | 8 | **1** |
| `char s[] = "abc"` | 4 octets | **4 mots** : un caractère par mot (la même convention que le moniteur) |
| `p + 1` sur un `int *` | +4 octets | **+1 mot** |

C'est permis par la norme C (un `char` peut faire plus de 8 bits), et c'est même le plus simple ici. Ce qu'il faut retenir : du code C qui suppose « 1 `char` = 8 bits » ne marchera pas tel quel.

**Taille des programmes compilés** : le programme, ses données et sa pile tiennent dans la RAM utilisateur (**~27 K mots**). Un programme C peut quand même utiliser la SDRAM avec les fonctions de la bibliothèque (`bank0()`, `bank1()`, puis un pointeur vers `0xA000`).

### 5.3 Architecture du compilateur

**Une passe**, à la façon de Small-C : il lit le source caractère par caractère et écrit l'assembleur au fur et à mesure, sans construire d'arbre complet. C'est la méthode qui tient dans peu de mémoire.

```
  HELLO.C (carte SD)
      │  API op 6/7 (lecture en flux)
      ▼
  ┌───────────────┐   ┌──────────────┐   ┌──────────────────────┐   ┌───────────────┐
  │ Préprocesseur │──►│ Analyse      │──►│ Analyse syntaxique   │──►│ Génération    │
  │ #define       │   │ lexicale     │   │ descente récursive   │   │ de code       │
  │ #include      │   │ (jetons)     │   │ + vérif. des types   │   │ (texte .S)    │
  └───────────────┘   └──────────────┘   └──────────┬───────────┘   └──────┬────────┘
                                                    │                      │ API op 8/9/10
                                            table des symboles             ▼
                                            (en SDRAM)                 HELLO.S
```

**Où est rangé quoi pendant la compilation** (proposition) :

| Zone | Contenu |
|---|---|
| BSRAM `0x1000`– | **le code de `cc.imx`** ; budget estimé 6 à 12 K mots, sur ~27 K disponibles |
| BSRAM, haut de la RAM utilisateur | **sa propre pile** : la pile du moniteur (`0x7F00`–`0x7FFF`, 256 mots) est trop petite pour une descente récursive. `cc` déplace R6 au départ et le remet à la fin |
| SDRAM banques 0–31 | tampon de lecture du source et fichiers `#include` |
| SDRAM banques 32–63 | table des symboles (globales, locales, membres de struct, `typedef`) |
| SDRAM banques 64–79 | macros `#define` et chaînes littérales |
| SDRAM banques 80–127 | tampon de sortie `.S` avant écriture sur la carte |

Il reste plus de 380 banques libres : la place n'est plus un problème.

### 5.4 Génération de code : la méthode Small-C

Un registre **primaire** (R1) contient le résultat courant et un registre **secondaire** (R2) sert pour le 2ᵉ opérande. Les valeurs intermédiaires vont sur la pile. Ce n'est pas optimal, mais c'est **simple et toujours correct**.

Exemple : `x = a + b * 2;` (avec `a`, `b` locales et `x` globale)

```
    LW   R1, -1(R5)      ; R1 = a                 (locale n°1 : FP−1)
    PUSH R1              ; on met a de côté
    LW   R1, -2(R5)      ; R1 = b                 (locale n°2 : FP−2)
    LI   R2, 2
    MUL  R1, R1, R2      ; R1 = b*2               (ISA v1.1)
    POP  R2              ; R2 = a
    ADD  R1, R2, R1      ; R1 = a + b*2
    LI   R2, x           ; R2 = adresse de x
    SW   R1, 0(R2)       ; x = R1
```

**Piège de l'IM-1** : `imm6` va seulement de −32 à +31. Une locale à FP−40 (par exemple dans un tableau local) demande un calcul d'adresse : `LI R3, -40` / `ADD R3, R5, R3` / `LW R1, 0(R3)`. Le générateur doit gérer ce cas dès le début.

### 5.5 Convention d'appel des fonctions C

Les arguments passent **sur la pile**, et **R5 = pointeur de cadre** (FP). C'est cohérent avec ta convention actuelle, où R5 est « sauvegardé par l'appelé ».

```
  Appelant :  PUSH arg_n … PUSH arg_1   (de droite à gauche)
              CALL f
              ADDI R6, R6, n            (retire les arguments)
  Appelé :    PUSH R7 ; PUSH R5 ; MOV R5, R6 ; ADDI R6, R6, -nb_locales
  Retour :    R1 = valeur ; MOV R6, R5 ; POP R5 ; POP R7 ; RET

        adresses hautes
        ┌────────────┐
        │ arg 2      │  FP+3
        │ arg 1      │  FP+2
        │ R7 (retour)│  FP+1
  FP ──►│ ancien R5  │  FP+0
        │ locale 1   │  FP−1
        │ locale 2   │  FP−2
  SP ──►│ …          │
        adresses basses
```

Les routines en assembleur (moniteur, `vi`…) gardent leur convention R1–R3. La bibliothèque C fait le pont entre les deux.

### 5.6 Bibliothèque d'exécution (`CRT0.S`, `LIBC.S`, en assembleur)

| Fichier | Contenu |
|---|---|
| `CRT0.S` | point d'entrée à `0x1000` : installe la pile, appelle `main`, rend la main au moniteur (`RET`) |
| `LIBC.S` | `putchar`, `getchar`, `puts`, `printf` réduit (`%d %u %x %c %s`), `strlen strcpy strcmp memcpy memset`, `abs`, `atoi` |
| fichiers | `fopen`/`fgetc`/`fputc`/`fclose` simplifiés (**un seul fichier ouvert à la fois**, comme l'API) |
| SDRAM | `bank0(n)`, `bank1(n)`, `sdram_peek(adr22)`, `sdram_poke(adr22, v)` |
| écran | `gotoxy(x, y)`, `color(fond, texte)`, accès direct à la VRAM |

`cc` ajoute tout seul `.include "CRT0.S"` et `.include "LIBC.S"` au début du `.S` qu'il produit. Il n'y a pas d'éditeur de liens à écrire.

### 5.7 Messages d'erreur

Le compilateur **s'arrête à la première erreur**, avec le fichier, la ligne et un message clair, puis rend la main :

```
HELLO.C:12: ';' attendu
```

Ensuite : `vi hello.c`, on corrige, on recommence. Small-C faisait pareil.

---

## 6. Les phases

```
  M0 Décisions (§8)
   │
   ├──► M1 CPU qui attend (d_ready) ──► M2 MUL/DIV (ISA v1.1) ──┐
   │                                                            ├──► M5 Intégration sur la carte
   ├──► M3 Contrôleur SDRAM seul (simulation + carte de test) ──┘            │
   │                                                                         │
   └──► M4 Émulateur + outils Mac ──► M6 Moniteur : extension + API en flux ◄┘
                                          │
                     (dans l'émulateur dès que M4/M6 y existent ; sur la carte après M5)
                                          ▼
                                   C1 Assembleur sur l'IM-1 (as.imx)
                                          ▼
                                   C2 Compilateur : noyau Small-C
                                          ▼
                                   C3 struct, typedef, switch, #define, #include
                                          ▼
                                   C4 Finition, bibliothèque, démo IUT
```

**Deux branches en parallèle** : le matériel (M1→M5) et le logiciel (M4→M6→C1…). Si tu bloques sur la SDRAM sur la carte, tu continues le compilateur dans l'émulateur, et inversement.

Tailles relatives : **S** = quelques séances, **M** = une à deux semaines, **L** = plusieurs semaines, **XL** = le plus gros morceau.

### M0 — Valider les décisions ouvertes (S)
- Relire le §8 et trancher. Mettre ce rapport en v1.0.
- ✅ **Fini quand** : plus aucune ligne « à décider » au §8.

### M1 — Le CPU sait attendre (S)
- Ajouter `d_ready` à `im1r_cpu` (§3.2), câbler `d_ready = 1` pour BSRAM/VRAM/E-S.
- Banc de test avec une **fausse mémoire lente** : latence aléatoire de 1 à 20 cycles, et le programme doit donner le même résultat.
- ✅ **Fini quand** : `run_tests.sh` est entièrement vert, les chronogrammes de `tb_cpu_ref` sont **identiques** à ceux d'avant, et le test « mémoire lente » passe.
- **FAIT le 05/12/2026** : `d_ready` ajouté à `im1r_cpu` (attente en `S_MEM` après un LW, en `S_FETCH` après un SW) et câblé à 1 dans `im1r_core`. Le banc `tb_cpu_ref.v` a une nouvelle section C : zone lente 0xA000–0xDFFF, attente fixe ou aléatoire (1 à 20 cycles), données **bruitées** pendant l'attente, contrôle que le CPU ne change rien pendant l'attente, comptage exact des cycles (`cycles = cycles rapides + attentes`) et test différentiel aléatoire rejoué avec la mémoire lente. Des fautes injectées exprès dans le CPU (attente ignorée en MEM, ignorée en FETCH, `d_ready` retardé d'un cycle, PC qui avance pendant l'attente) sont **toutes détectées**.

### M2 — ISA v1.1 : MUL / DIV (M)
- Spécifier dans le rapport 01, puis matériel (DSP pour `MUL*`, diviseur itératif avec **sa propre attente** : un signal interne `div_busy` fait rester le CPU en `S_EXEC`. `d_ready` ne s'en charge pas, il ne concerne que la mémoire de données).
- `im1asm.py`, `im1emu.py`, fiche ISA.
- ✅ **FAIT le 05/12/2026** (spécification : rapport 01 §5.4, microarchitecture : rapport 02). `im1_ref.v` : multiplieur 17×17 signé en 1 passage (EXEC), diviseur *restoring* dans un nouvel état `S_DIV` (16 itérations + 1 cycle d'écriture, donc **20 cycles** au total, **3** si le diviseur est nul). `im1asm.py` : les 7 mnémoniques. `im1emu.py` : `MUL`/`DIV` avec les mêmes durées. Nouveau test `outils/test_muldiv_emu.py` + sections T19–T22 de `tb_cpu_ref.v` : 4 792 vecteurs (toutes les paires des 16 valeurs difficiles × 7 opérations, plus 3 000 au hasard) donnent **le même résultat** dans le modèle du banc, le CPU Verilog et l'émulateur Python ; le test aléatoire différentiel exécute aussi des `MUL`/`DIV` (durées exactes, drapeaux inchangés). 17 fautes injectées sur 18 sont détectées ; la 18e est équivalente (écrire dans `rf[0]` n'existe pas). Non fait ici : la fiche ISA HTML/PDF et le bonus `cube.asm`.
- ✅ *(critère de départ)* **Fini quand** : les résultats sur des milliers de couples aléatoires et sur les cas limites (0, −1, −32768, division par 0) sont identiques entre Verilog, émulateur et Python. Bonus : `cube.asm` utilise `MUL` au lieu du sous-programme `mul`.

### M3 — Contrôleur SDRAM, tout seul (L) — ✅ simulation (05/12/2026) et carte (06/12/2026)
**Où** : dossier `sdram/` (voir son `README.md`). `im1_ref.v` n'est pas modifié ; fusion en M5.
**Fait en simulation** : contrôleur `im1r_sdram` (25,2 MHz, `O_sdram_clk` = `clk_pix` inversée, interface 16 bits simple), modèle de puce qui contrôle tous les délais (`sdram_model.v`), 21 mutants détectés, auto-test + sommet `sdt_top` simulés. Ordre d'init retenu : attente ≥ 200 µs → PRECHARGE ALL → 8 × REFRESH → MODE REGISTER SET (CL2, BL1). **Latence mesurée** : 7–9 cycles (lecture), 6–8 (écriture) entre `req` et `busy` = 0 (estimation §3.1 : 8–12). À recontrôler en M5 contre le CPU (`d_ready`).
**Sur la carte** (voir `sdram/README.md` §5) : calibration `rd_extra` valide de 0 à 2, choisi 1 ; latence **8–10** cycles (lecture) et **6–8** (écriture) ; passages sans erreur, rétention 60 s sans erreur, nuit entière sans erreur (LED d'erreur éteinte). À reprendre en M5 : `rd_extra = 1`.
- Écrire le contrôleur (§3.3) et un **modèle de SDRAM** pour la simulation, qui vérifie aussi que les délais entre commandes sont respectés.
- **Bitstream de test séparé** (pas encore l'IM-1) : il remplit les 8 Mo avec un motif, attend, relit, puis montre le résultat sur les LEDs et sur l'UART.
- Régler la phase de `O_sdram_clk` si les lectures sont fausses ; comparer avec l'exemple de nand2mario en cas de doute.
- ✅ **Fini quand** : 10 passages complets sans erreur, **plus** un test « écrire tout → attendre 1 minute → relire » (le rafraîchissement marche), **plus** une nuit en boucle sans erreur.

### M4 — Émulateur et outils Mac (M)
- Tout le §4.1. C'est cette phase qui **débloque le compilateur** avant que le matériel soit fini.
- ✅ **FAIT le 05/12/2026.** `test_sdram_emu.py` vérifie : les registres (reset, 9 bits), les limites exactes des fenêtres (`0x9FFF` et `0xE000` ne sont pas de la SDRAM), 512 banques indépendantes (motifs relus par l'**autre** fenêtre), `BANK0 = BANK1` qui montre les mêmes données, des programmes IM-1 assemblés, les durées (`LW` = 5 + attente, `SW` = 3 + attente, **aucune attente de plus** en BSRAM, VRAM et E/S), l'extension `0x9000` (le code s'y exécute, l'écriture est refusée) et la **copie de 1 Mo** (64 banques, programme en assembleur, boucle déroulée 8 fois) : 524 288 mots tous justes, source intacte, banque voisine intacte, **11 274 139 cycles** (447 ms à 25,2 MHz, **2,3 Mo/s** avec l'attente par défaut), nombre de cycles identique à celui calculé à la main. 17 fautes injectées dans l'émulateur sont **toutes détectées**. Le moniteur et les exemples s'assemblent **à l'identique** (octet pour octet) avec le nouvel assembleur. Rien n'est changé dans le Verilog.

### M5 — Intégration sur la carte (M) — ✅ simulation et carte (06/12/2026)
**Périmètre décidé (06/12/2026)** : SDRAM seule. L'extension `0x9000` et le multiplexeur du port instructions (§3.6) passent en **M6**.
**Fait (dans `im1_ref.v`, section 10b + cœur + sommet)** :
- contrôleur `im1r_sdram` fusionné dans `im1_ref.v` ; `d_ready = ~(sdr_req | sdr_busy)` avec `sdr_req = (d_re | d_we) & fenêtre` ;
- fenêtres `0xA000–0xBFFF` (banque `BANK0`, reset 0) et `0xC000–0xDFFF` (banque `BANK1`, reset 1) ; registres `0xF060 BANK0`, `0xF061 BANK1` (9 bits), `0xF062 SDRAM_STAT` ([0] initialisation terminée) ; réglage `SDRAM_RD_EXTRA = 1` (milieu de la plage 0–2 mesurée sur la carte) ;
- sommet : ports réservés Gowin `O_sdram_*` / `IO_sdram_dq[31:0]`, horloge de la puce = `~clk_pix` (D7). **Aucune ligne à ajouter au `.cst`.**
- **Au passage** : la zone `0xE000–0xEBFF` n'était pas « réservée » comme l'écrivait le §2 : c'était la fenêtre de l'image 4 bits (rapport 12, version 1) dans la version maître. Depuis le 7 décembre (rapport 12, version 2, image en SDRAM) cette fenêtre n'existe plus : `0xE000–0xEFFF` est libre. Les fenêtres SDRAM restent `0xA000–0xDFFF`.
**Mesuré en simulation de l'IM-1 complet** (puce simulée, lecture réglée à 0) : `LW` = 6 à 8 cycles d'attente (moyenne 6,00), `SW` = 5 à 6 (moyenne 5,00) ; **+1 sur les lectures** avec le réglage 1 de la carte. L'émulateur prend donc par défaut 7 (lecture) et 5 (écriture) : `LW` = 12 cycles, `SW` = 8.
**Test sur la carte : `exemples/sdram_test.asm`** (à la place de la commande `mt`, qui n'existe pas) : envoyé avec `im1send`, il vérifie les registres (`SDRAM_STAT`, `BANK0/1` sur 9 bits) et les bords des fenêtres, puis fait deux passages sur les 512 banques (8 Mo) : écriture par une fenêtre et relecture par l'autre, avec un motif qui dépend de la banque (puis son inverse), donc une banque repliée, une adresse collée ou un bit bloqué sont vus. Il affiche les 10 premières erreurs puis `RESULTAT : OK` ou `ECHEC`. Généré par `outils/gen_sdram_test.py` ; vérifié dans l'émulateur (`outils/test_sdram_prog_emu.py` : OK sur SDRAM juste, ÉCHEC sur 4 pannes injectées) et sur l'IM-1 complet en Verilog (`tb_sdram_sys.v` : `tb_sdram_ok`, `tb_sdram_fault`, lancés par `run_tests.sh`).
**Deux fichiers `im1_ref.v` (important)** : la version maître (`im1_ref.v`) contient l'**option C** (image 4 bits, 46/46 BSRAM) que Gowin refuse (rapport 12 §9). Le projet Gowin utilise la base **option A** (`im1_ref_avant_C.v`, 40/46 BSRAM). Le même patch SDRAM est donc appliqué aux deux : `im1_ref.v` (maître, simulation) et `archive/im1_ref_avant_C_M5.v` (= `FPGA/im1/src/im1_ref.v`, celui à synthétiser) ; le correctif de l'écriture fantôme (ci-dessous) est lui aussi dans les deux. Sur la base option A, les bancs vidéo `tb_gfx_ref`, `tb_gfx_attr_ref`, `tb_video_ref` ne compilent pas (leurs bancs attendent les ports de l'image 4 bits) : sans rapport avec la SDRAM. **Mise à jour du 7 décembre 2026** : l'option C a été refaite avec l'image en SDRAM (rapport 12, version 2 : 1 bloc BSRAM au lieu de 6, ≈ 41/46) ; le maître `im1_ref.v` en est la version à synthétiser, `archive/im1_ref_avant_C_M5.v` reste le repli.
- À vérifier à la synthèse : BSRAM toujours **40/46** (le contrôleur n'en utilise aucune), timing 25,2 MHz respecté, avertissement éventuel de Gowin sur `O_sdram_clk` (horloge inversée).
- ✅ **Fini quand** : `sdram_test.asm` affiche `RESULTAT : OK` sur la carte, et `vi`, `cube` et tous les exemples marchent **exactement** comme avant.
- ✅ **FAIT sur la carte le 06/12/2026** : `sdram_test.asm` affiche `RESULTAT : OK` (0x4133 ms). Gowin : BSRAM **40/46** (la SDRAM n'en prend aucune), Fmax 47 MHz pour 25,2 MHz demandés. Après le correctif ci-dessous, `run clavier.imx`, `run vi.imx` et `run cube_mv.imx` **depuis la carte SD** marchent, et `sdram_test.asm` reste `OK`.

#### Défaut découvert pendant M5 : l'« écriture fantôme » de la RAM (06/12/2026)

**Symptôme.** `run vi.imx` ou `run cube_mv.imx` depuis la carte SD revenaient aussitôt au prompt `>`, alors que les mêmes programmes envoyés avec `im1send` marchaient. Cause directe : dans le moniteur, la variable `CLU` (`0x7EB7`, cluster courant) recevait un bit parasite (`0x0002` devenait `0x0022`, puis `0x0082` avec un autre bitstream) juste avant le calcul du secteur (`clu2lba`). Le 2e secteur de tout fichier était alors lu 0x400 secteurs trop loin, dans une zone vide.

**Ce n'est pas la SDRAM.** Le défaut existe déjà dans le plus ancien bitstream conservé (avant M1) : M1 à M5 ne l'ont pas créé. Le code du moniteur, l'émulateur Python et la simulation Verilog sont justes ; seule la carte se trompe.

**Ce qui est établi** (programmes `exemples/fs_diag.asm` à `fs_diag17.asm`, tous lancés avec `im1send`) :
- une **lecture** en A suivie **sans autre accès** d'une **écriture** en B voisine de A (adresses qui ne diffèrent que par un ou deux bits de poids faible, par exemple `0x7EB7` puis `0x7EB5`) allume dans la case **A** un bit qui était à 0 : celui de la donnée « périmée » restée dans `d_wdata` (la donnée du dernier `SW`, même vers la VRAM) ;
- une seule colonne de bit de la RAM est concernée à la fois (bit 5, 7 ou 9 selon la séance et le bitstream) ;
- il suffit d'intercaler un seul autre accès mémoire (lecture ou écriture, n'importe où) entre A et B pour que l'effet disparaisse ; des lectures seules ne corrompent rien ; le nombre de cycles entre les accès ne compte pas ;
- si `d_wdata` valait 0 (dernier `SW` de `0000`), il ne se passe rien.

**Hypothèse retenue (non prouvée).** `ram_we`, un signal combinatoire, monte au même front d'horloge que `d_addr` et `d_wdata`. Sur quelques colonnes de BSRAM, l'écriture est prise avec l'**ancienne** adresse et l'**ancienne** donnée : c'est une écriture en plus, invisible sauf dans la séquence ci-dessus. Le rapport de timing de Gowin ne signale **aucun** hold négatif sur la RAM principale, et la colonne fautive a changé d'une séance à l'autre avec le même bitstream : la marge est faible, mais la cause physique exacte n'est pas démontrée.

**Correctif** (dans `im1_ref.v` et dans `archive/im1_ref_avant_C_M5.v`, 8 lignes) : l'écriture RAM est validée **un cycle plus tard** (`ram_we_q <= ram_we`, `.b_we(ram_we_q)`). Quand l'écriture monte, l'adresse et la donnée sont stables depuis un cycle et ne rebougent pas avant deux cycles de plus (le CPU met 3 cycles par instruction). Les écritures vers la VRAM, les attributs, les E/S et la SDRAM ne changent pas. Simulation : tous les bancs passent à l'identique (CPU, système, carte SD, SDRAM juste et en panne, `run clavier.imx` depuis une image FAT32).

**Mesure sur la carte.** `fs_diag15.asm` avant : `n=0004` à `n=0008` anomalies par passe (plusieurs fenêtres touchées) ; **après : `n=0000` aux 5 passes**, et le lancement des programmes depuis la carte marche.

**À faire après chaque nouvelle synthèse** (le défaut est de nature « marge de temps » : un autre placement peut le faire revenir) : charger le bitstream, puis `python3 outils/im1send.py exemples/fs_diag15.asm -p /dev/cu.usbserial-…` ; attendu : `n=0000` à chaque passe. Piège rencontré : vérifier la **date** de `impl/pnr/im1.fs`, trois séries de mesures ont tourné sur l'ancien fichier.

#### LED WS2812 éteinte et LEDs d'état de santé (06/12/2026)
**Constat** : depuis M5 la LED RGB WS2812 de la carte restait allumée. Aucun module du projet ne la pilote et sa broche n'était pas dans le `.cst` : la ligne de données flottait. La cause exacte de l'allumage n'est pas démontrée (une ligne flottante qui capte des parasites est l'hypothèse la plus simple). **Correctif** : port `ws2812` (broche **79**, `.cst`) et module `im1r_ws_off`, qui envoie en boucle un pixel noir (24 bits à 0 ; un bit = 31 cycles de `clk_pix` = 1,23 µs, niveau haut 0,40 µs ; repos de 2,6 ms entre deux trames, pour 0,28 ms exigés). La broche 79 vient de projets publics pour la Tang Nano 20K, **pas du schéma Sipeed** : à confirmer sur la carte (la LED doit s'éteindre).

**LEDs** : nouveau `LED_MODE 4` (« état de santé »), maintenant **le défaut du sommet** : les 6 LEDs allumées = tout fonctionne (PLL vidéo, PLL USB, CPU en marche, SDRAM initialisée, bannière écrite, clavier énuméré). Un programme qui écrit `LEDS` (0xF030) en reprend le contrôle jusqu'au prochain reset (`leds_set`) : `W F030 003F` et les exemples marchent comme avant. `LED_MODE 0` (registre seul) reste disponible ; `tb_top_ref` l'utilise désormais explicitement.

**Tests** (maître et base Gowin) : `tb_top_health` (6 LEDs allumées, 48 fronts sur `ws2812` = 2 trames de 24 bits, niveau haut 397 ns, période 1 230 ns, repos 2,60 ms), `tb_leds_sante` (111111, `W F030 0015` → 010101, `W F030 0000` → 000000, reset → 111111) ; `tb_top_ref`, `tb_top_kbd`, `tb_top_noise`, `tb_monitor_uart_ref`, `tb_sd_ref`, `tb_usb_ref`, `tb_uart_ref`, `tb_tmds_ref`, `tb_video_ref` inchangés. **À valider sur la carte** après synthèse (LED RGB éteinte, 6 LEDs allumées, puis `fs_diag15` → `n=0000`).

### M6 — Moniteur étendu et API fichiers en flux (L)
- Code nouveau dans l'extension `0x9000` : commandes `bk`, `mt`, opérations 6 à 10 de l'API (§4.2).
- ✅ **Fini quand** : un test dans l'émulateur copie un fichier de 100 Ko carte → SDRAM → nouveau fichier, `fsck.fat` ne trouve rien et les deux fichiers sont identiques. Ensuite, le même test sur la carte.

**État au 07/12/2026 : fait dans l'émulateur. Sur la carte : `bk`, `mt 8 0` et `mt` complet donnent `OK` (ROM d'extension exécutable, SDRAM juste, rafraîchissement compris). Reste sur la carte : la copie de 100 Ko (`exemples/copiesd.asm`). Les bancs Verilog de l'extension n'ont pas tourné.**

- ✅ **Sur la carte, le 07/12/2026** : `bk` → `BANK0=0000 BANK1=0001` ; `mt 8 0` puis `mt` (200 banques, pause de 10 s) → `MT : OK`. Cela valide le multiplexeur d'instructions (le code de `BK`/`MT` s'exécute depuis la ROM `0x9000`), la lecture de données dans la ROM et le relais de l'API vers l'extension pour les commandes.
- ✅ **Sur la carte, le 07/12/2026 (21 h)** : `run copiesd.imx` avec un `GROS.BIN` de 102 400 octets (`0x00019000`) → `RESULTAT : OK, COPIE.BIN = GROS.BIN = SDRAM`. Durées mesurées : lecture + copie dans la SDRAM **0x0681 = 1 665 ms** (environ 61 Ko/s), écriture **0x0CD9 = 3 289 ms** (environ 31 Ko/s : allocation des clusters et écriture des secteurs), relecture et comparaison des deux fichiers **0x0D0A = 3 338 ms** (200 Ko, environ 61 Ko/s). La vitesse est donc celle de la carte SD en SPI, pas celle de la SDRAM.
- ✅ **Vérifié sur le Mac (07/12/2026, 21 h 16)** : `cmp GROS.BIN COPIE.BIN` → identiques ; `sudo fsck_msdos -n /dev/rdisk6s1` → phases 1 à 3 sans erreur (répertoires, FAT, clusters orphelins), seul avertissement : « Free space in FSInfo block is unset » (le moniteur invalide volontairement le compteur de clusters libres de FSInfo à chaque écriture, voir `fsi_inv` ; ce n'est pas une corruption, le système le recalcule). **M6 est terminée sur la carte.** Reste seulement : lancer les bancs Verilog (`./run_tests.sh`) sur le Mac.

- ✅ **Émulateur** (`outils/test_stream_emu.py`, 7 groupes, 0 échec). Copie de **102 400** et de **100 001 octets** (taille impaire) : carte → RAM par l'op 7, RAM → SDRAM par la fenêtre 0 (le contenu de la SDRAM est vérifié mot à mot), SDRAM → RAM → nouveau fichier par les ops 8, 9, 10. `fsck.fat -n` ne trouve rien et `COPIE.BIN` est identique à `GROS.BIN`. Durée simulée : **2,4 s** à 25,2 MHz (SDRAM avec 6 cycles d'attente, carte émulée sans lenteur : sur la vraie carte, c'est elle qui décidera). Aussi : lecture en morceaux de 1 à 4 000 mots, modes 0 et 1, fichier vide, absent ou nom invalide ; écritures de 0 à 11 000 octets en morceaux de toutes tailles (vides, d'un octet, à cheval sur les secteurs et les clusters) avec 1 et 8 secteurs par cluster ; remplacement d'un fichier par un plus grand puis un plus petit ; copie 7/9 en alternance avec changement de nom en route ; relire un fichier pendant qu'on le remplace ; carte pleine. `bk` et `mt` : arguments, refus (`bk 200`, `mt 0`, `mt zz`), banques restaurées, motif relu, pause de 1 s, **bit collé** et **banque repliée** détectés.
- ✅ **Outils** : `outils/mk_monitor_ext.py` (à lancer **après** `mk_monitor_uart.py`) assemble `outils/monitor_ext.asm` en `monitor_ext.hex` (4 096 mots bruts, 1 289 utilisés) ; l'extension appelle les routines du moniteur par des relais (`LI` + `JALR`, car `CALL` n'atteint que ±2 048 mots). `outils/fat_img.py` : FAT32 en Python pur, pour tester sans `mtools`. L'émulateur charge `monitor_ext.hex` tout seul avec `monitor_uart.hex`.
- ✅ **Moniteur** : `BK` et `MT` sont dans la table des commandes, l'API `0x15` renvoie vers `0x9000` pour les ops inconnues. L'aide (`?`) **ne les cite pas** : la zone du moniteur n'a plus que **6 mots libres** avant les tables clavier (`0x0E9A`).
- ⚠️ **Verilog : bancs non lancés** : `im1r_extrom`, `ext_sel_q`, `sel_ext`, `rsel = 7`, paramètre `EXT_HEX` ajoutés à `im1_ref.v` et à `archive/im1_ref_avant_C_M5.v` (copié dans le projet Gowin, avec `monitor_uart.hex` et `monitor_ext.hex` ; anciens fichiers dans `backup/2026-12-07_avant_M6_verilog/`). Iverilog n'était pas disponible dans l'environnement où cela a été écrit : **aucun banc n'a tourné**. À faire sur le Mac : `./run_tests.sh` (aucun test existant ne doit changer), puis synthèse Gowin (attendu : **44/46** BSRAM, timing 25,2 MHz), `fs_diag15` → `n=0000`, puis sur la carte : `bk`, `mt 8 0` (rapide), `mt` (complet, ~1 min), et une copie de 100 Ko avec un programme qui utilise les ops 6 à 10. Dans Gowin, le chemin de `EXT_HEX` est absolu (`…/FPGA/im1/src/monitor_ext.hex`) : à adapter si besoin.
- Pas encore fait : un banc Verilog qui exécute du code en `0x9000` (le critère « le CPU exécute dans la ROM d'extension » n'est vérifié que dans l'émulateur).

### C1 — Assembleur sur l'IM-1 (L)
- §4.3. Écrit en assembleur IM-1 sur le Mac, testé dans l'émulateur, puis copié sur la carte.
- ✅ **Fini quand** : tous les `exemples/*.asm` donnent des `.IMX` identiques à ceux du Mac, d'abord dans l'émulateur, puis sur la carte.

### C2 — Compilateur : le noyau Small-C (XL)
Dans cet ordre, en testant à chaque étape :
1. analyse lexicale (jetons) ; programme minimal `int main() { return 42; }` ;
2. expressions entières avec priorités ; variables globales ;
3. fonctions, paramètres, locales, appels, récursivité ;
4. `if`/`while`/`for`/`do`/`break`/`continue` ;
5. pointeurs, tableaux, chaînes ; `char` ;
6. `CRT0.S` + `LIBC.S` (`putchar`, `puts`, `printf`).
- **Banc de test** : un dossier `tests/c/` d'environ 30 petits programmes C, chacun avec la **sortie attendue**. Un script compile **dans l'émulateur** (cc.imx → as.imx → run) et compare les sorties.
- ✅ **Fini quand** : tous les tests passent dans l'émulateur, et sur la carte `hello.c`, une factorielle récursive, un crible des nombres premiers et un tri marchent.

### C3 — struct, typedef, switch, préprocesseur (L)
- `struct` (taille, décalages des membres, `.`, `->`, `sizeof`), `typedef`, `switch`, `#define` sans paramètres, `#include "…"`.
- ✅ **Fini quand** : de nouveaux tests passent, dont un programme « liste chaînée de structs » et un programme qui lit un fichier texte et compte les mots.

### C4 — Finition et démo (M)
- Messages d'erreur soignés, section « Programmer en C sur l'IM-1 » dans le README, `printf` complété.
- **Démo IUT** : réécrire le cube en C et le compiler **devant le public, sur la carte**.
- ✅ **Fini quand** : quelqu'un qui ne connaît pas l'IM-1 arrive à écrire, compiler et lancer un programme en suivant le README.

---

## 7. Ce qui change dans le dépôt

| Fichier | Changement |
|---|---|
| `im1_ref.v` | `d_ready`, `MUL`/`DIV`, contrôleur SDRAM, fenêtres, registres (fait, M5) ; extension `0x9000` (M6 : écrit, **à simuler et synthétiser**) |
| `im1_ref.cst` | **probablement rien** : les broches de la SDRAM intégrée ne sont pas des broches du boîtier (à confirmer en M3) |
| `rapports/01_ISA_IM-1.md` + fiches ISA | ISA v1.1 |
| `rapports/03_memoire_bus_ES.md` | nouvelle carte mémoire et nouveaux registres |
| `outils/im1asm.py`, `outils/im1emu.py` | §4.1 |
| `outils/monitor_ext.asm`, `outils/mk_monitor_ext.py`, `outils/fat_img.py`, `outils/test_stream_emu.py` (nouveaux, M6) | code de l'extension `0x9000`, sa génération (`monitor_ext.hex`), FAT32 en Python pour les tests, tests de M6 |
| `exemples/as.asm`, `exemples/cc.asm`, `lib/CRT0.S`, `lib/LIBC.S` (nouveaux) | assembleur, compilateur, bibliothèque |
| `tests/c/` (nouveau) | programmes C de test + sorties attendues |

---

## 8. Décisions encore ouvertes

| # | Question | Ma proposition | Pourquoi |
|---|---|---|---|
| D1 | En quoi écrire le compilateur ? | **En assembleur IM-1** (sur le Mac, avec `asmpp.py` pour les macros et `im1emu.py` pour les tests) | C'est la seule façon de tenir « le compilateur tourne seulement sur l'IM-1 ». Variante possible plus tard : réécrire le compilateur **en C** et le compiler avec lui-même (auto-hébergement) |
| D2 | Sortie du compilateur | **Texte `.S`** puis `as.imx` | Tu peux lire et déboguer le code produit ; l'assembleur est réutilisable pour tes propres programmes |
| D3 | Fenêtres | **2 × 8 K mots** (`0xA000`, `0xC000`) | Copier entre banques sans passer par la BSRAM |
| D4 | Exécuter du code **depuis** la SDRAM ? | **Pas maintenant** (code en BSRAM seulement) | Ça demanderait que le port instructions attende aussi. Évolution possible (§9) |
| D5 | `MUL`/`DIV` changent-ils les drapeaux ? | **Non** | Plus simple ; on fait un `CMP` après si besoin |
| D6 | Où mettre le nouveau code système ? | **Extension BSRAM `0x9000`–`0x9FFF`** | Le moniteur est presque plein ; ça coûte 4 blocs sur les 8 libres |
| D7 | Horloge de la SDRAM | **Même horloge que le CPU (25,2 MHz)** | Aucun passage entre domaines d'horloge ; plus rapide = plus tard |
| D8 | Convention d'appel C | **Arguments sur la pile, R5 = FP** (§5.5) | Récursivité et nombre d'arguments quelconque sans casse-tête |
| D9 | Préprocesseur | **Intégré à `cc.imx`** | Un seul programme ; on le sépare en `cpp.imx` seulement si `cc` dépasse ~20 K mots |

---

## 9. Évolutions possibles (après C4)

- **Exécuter du code en SDRAM** (D4) : des programmes plus gros que 27 K mots.
- **`vi` en SDRAM** : éditer des fichiers plus gros que les ~22 000 caractères actuels.
- **Optimiseur à lucarne** (*peephole*) : supprimer les `PUSH R1` / `POP R2` inutiles du §5.4 (gain typique : 20 à 30 % de code en moins).
- `enum`, `union`, pointeurs de fonction, `#ifdef`, macros à paramètres, `long` sur 32 bits par bibliothèque.
- **Auto-hébergement** : le compilateur réécrit en C et compilé par lui-même (D1). C'est un très bon sujet de présentation.

---

## 10. Risques

| Risque | Effet | Ce qu'on fait |
|---|---|---|
| Lectures SDRAM fausses sur la carte (phase d'horloge, timings) | M3 bloque | bitstream de test séparé, motifs simples d'abord, comparaison avec un contrôleur de référence, oscilloscope de l'IUT si besoin |
| Rafraîchissement oublié ou trop lent | erreurs **aléatoires** des heures plus tard | test « attendre puis relire » et test d'une nuit (M3) |
| Écriture FAT32 en flux (allocation de clusters) | fichiers abîmés sur la carte | tout tester dans l'émulateur avec `fsck.fat` avant la carte (M6) |
| Compilateur trop gros pour 27 K mots | ne se charge pas | macros, sous-programmes partagés ; en dernier recours, couper en 2 passes (`cpp.imx` + `cc.imx`) |
| Pile trop petite pour la descente récursive | plantage sur les expressions longues | pile propre à `cc` (§5.3) + test avec des expressions très imbriquées |
| Décalages `imm6` limités à −32…+31 | code faux pour les gros cadres de pile | générateur qui gère les grands décalages dès C2, avec un test exprès |
| Projet très long | démotivation | chaque phase donne quelque chose qui marche, et les deux branches avancent en parallèle |

---

## 11. Lectures

| Sujet | Référence |
|---|---|
| Compilateur une passe, génération de code simple | J. Crenshaw, *Let's Build a Compiler* (gratuit en ligne) : le plus accessible |
| Small-C en détail (le modèle de ce plan) | J. Hendrix, *A Small C Compiler: Language, Usage, Theory, and Design* |
| Analyse par descente récursive | N. Wirth, *Compiler Construction* (gratuit en PDF) |
| Un compilateur C moderne et lisible | `chibicc` (R. Ueyama, GitHub) : structure claire, étape par étape |
| SDRAM (principe, commandes, timings) | datasheet d'une SDRAM SDR classique (par ex. Micron MT48LC) + doc Gowin GW2AR-18 |
| Carte mémoire, E/S mappées | Harris & Harris 6.5.1 et chap. 9 (comme le rapport 03) |

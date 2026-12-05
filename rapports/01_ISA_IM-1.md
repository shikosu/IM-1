# IM-1 — Rapport 01 : jeu d'instructions (ISA) 16 bits

> **Statut : ✅ VALIDÉE — v1.0 (30/11/2026) ; v1.1 (05/12/2026) : ajout de `MUL`/`DIV` (§5.4).** Les choix du §11 sont figés. **Ne modifie plus les formats ni les opcodes existants** : ça obligerait à tout reprendre (décodeur, programmes assemblés à la main…). Pour ajouter des instructions, utilise les opcodes réservés (§9).

---

## 1. Rappel : ISA ou microarchitecture ?

| | ISA (ce rapport) | Microarchitecture (rapport 02) |
|---|---|---|
| Répond à | « **Quoi** ? » Quelles instructions, quels registres | « **Comment** ? » Quels circuits les exécutent |
| Vu par | le programmeur (toi qui assembles à la main) | le concepteur matériel (toi aussi) |
| Analogie | le **contrat** : ce que fait chaque bouton de la télécommande | le **câblage** à l'intérieur de la télé |

Une même ISA peut avoir plusieurs microarchitectures : d'abord multicycle (simple), plus tard pipelinée (rapide). Les programmes restent identiques. C'est pour ça qu'on soigne l'ISA en premier.

Lectures : CSAPP chap. 4.1 (le Y86 est exactement une ISA « maison » simplifiée, à lire en entier), Harris & Harris 6.4 (formats), Patterson & Hennessy 2.5.

---

## 2. Principes de conception retenus

1. **Toutes les instructions font 16 bits.** Une instruction = un mot mémoire. Le *fetch* est donc toujours identique.
2. **Formats réguliers** : le numéro de registre destination est **toujours aux bits [11:9]** et l'opcode **toujours aux bits [15:12]**. Le décodeur devient presque trivial.
3. **Load/store** : seules `LW` et `SW` touchent la mémoire. Les calculs se font entre registres (philosophie RISC).
4. **Mémoire adressée par mots de 16 bits**, et non par octets. L'adresse 0x0001 désigne le 2ᵉ mot, pas le 2ᵉ octet. Plus de problèmes d'alignement ni d'*endianness*. Un caractère occupe un mot entier, ce qui gaspille 8 bits mais simplifie tout.
5. **Entrées/sorties « mappées en mémoire »** : pas d'instructions `IN`/`OUT`. Écrire dans la VRAM ou lire le clavier, c'est un simple `SW`/`LW` à une adresse spéciale (rapport 03).
6. **Drapeaux (flags) Z, N, C, V** comme dans le cours Haggège (8086), plutôt que les comparaisons dans les branchements à la RISC-V. C'est plus compact en 16 bits et tu connais déjà le principe.
7. **Opcodes libres réservés** pour les évolutions (multiplication, interruptions, 32 bits).

---

## 3. État visible par le programmeur

```
   Registres généraux (16 bits)          Registres spéciaux
  ┌──────┬────────────────────────┐     ┌──────┬──────────────────────────┐
  │  R0  │ toujours 0 (câblé)     │     │  PC  │ compteur programme 16 b  │
  │  R1  │ argument 1 / retour    │     │      │ (adresse de MOT)         │
  │  R2  │ argument 2             │     ├──────┼──────────────────────────┤
  │  R3  │ argument 3             │     │FLAGS │ Z N C V                  │
  │  R4  │ sauvegardé par l'appelé│     └──────┴──────────────────────────┘
  │  R5  │ sauvegardé par l'appelé│
  │  R6  │ SP : pointeur de pile  │   (convention logicielle)
  │  R7  │ LR : adresse de retour │   (écrit automatiquement par JAL)
  └──────┴────────────────────────┘
```

- **R0 = 0** : une écriture dans R0 est ignorée, une lecture donne 0. On « perd » un registre, mais ça offre gratuitement `MOV`, `CMP`, `NEG`, `NOP`… (voir §7).
- **Pourquoi 8 registres seulement ?** Pour coder un registre il faut 3 bits. Avec 3 registres par instruction, on utilise déjà 9 bits sur 16. Avec 16 registres il faudrait 12 bits, et il n'en resterait que 4 pour l'opcode : impossible.
- **Mémoire** : 2¹⁶ = 65 536 mots adressables (128 Ko). Seule une partie existe physiquement (rapport 03).
- **Au reset** : PC = 0x0000. Les registres et les flags sont **indéfinis** : le moniteur doit les initialiser.

### Les drapeaux

| Flag | Nom | Mis à 1 quand… |
|---|---|---|
| Z | Zéro | le résultat vaut 0 |
| N | Négatif | le bit 15 du résultat vaut 1 |
| C | Retenue | **ADD** : retenue sortante du bit 15. **SUB** : **emprunt**, c.-à-d. A < B en non signé (convention 8086) |
| V | Débordement | dépassement en signé (ex. 0x7FFF + 1) |

Instructions qui modifient les flags : **ALU (opcode 0) et ADDI**. Pour les opérations logiques et les décalages, C = 0 et V = 0. Les autres instructions (LW, SW, LLI, LUI, branchements) **ne touchent pas** aux flags.

---

## 4. Les 5 formats d'instructions

```
 bit :   15 14 13 12 | 11 10  9 |  8  7  6 |  5  4  3 |  2  1  0
        ─────────────┼──────────┼──────────┼──────────┼──────────
 R      │  opcode    │   rd     │   rs1    │   rs2    │   fn    │
        ─────────────┼──────────┼──────────┼──────────┴─────────
 I      │  opcode    │   rd     │   rs1    │     imm6 (signé)   │
        ─────────────┼──────────┼──┬───────┴────────────────────
 L      │  opcode    │   rd     │0 │        imm8 (non signé)    │
        ─────────────┼──────────┼──┴────────────────────────────
 B      │  opcode    │  cond    │        imm9 (signé)           │
        ─────────────┼──────────┴───────────────────────────────
 J      │  opcode    │              imm12 (signé)               │
        ─────────────┴──────────────────────────────────────────
```

Remarque importante pour le matériel : pour **SW** et **LUI**, le champ [11:9] est **lu** (c'est une source) au lieu d'être écrit. Le rapport 02 explique comment le banc de registres gère ça.

---

## 5. Table des opcodes

| Opcode | Mnémonique | Format | Opération | Flags |
|---|---|---|---|---|
| `0x0` | ALU (voir §5.1) | R | rd ← rs1 *op* rs2 | ✅ |
| `0x1` | `ADDI rd, rs1, imm6` | I | rd ← rs1 + sext(imm6) | ✅ |
| `0x2` | `LW rd, imm6(rs1)` | I | rd ← MEM[rs1 + sext(imm6)] | — |
| `0x3` | `SW rd, imm6(rs1)` | I | MEM[rs1 + sext(imm6)] ← rd | — |
| `0x4` | `LLI rd, imm8` | L | rd ← 0x00 : imm8 (octet bas, octet haut mis à 0) | — |
| `0x5` | `LUI rd, imm8` | L | rd ← imm8 : rd[7:0] (octet haut remplacé, octet bas **conservé**) | — |
| `0x6` | `Bcc imm9` | B | si cond : PC ← PC + 1 + sext(imm9) | — |
| `0x7` | `JAL imm12` | J | R7 ← PC + 1 ; PC ← PC + 1 + sext(imm12) | — |
| `0x8` | `JALR rd, rs1, imm6` | I | rd ← PC + 1 ; PC ← rs1 + sext(imm6) | — |
| `0x9` | `SYS` (voir §5.3) | — | contrôle du processeur | — |
| `0xA` | `MUL`/`DIV` (voir §5.4, ISA v1.1) | R | rd ← produit, quotient ou reste de rs1 et rs2 | — |
| `0xB`–`0xF` | *réservés* | | voir §9 | |

*sext(x)* : extension de signe. On recopie le bit de poids fort de x vers la gauche jusqu'à 16 bits. Exemple : imm6 = `111111` → sext = 0xFFFF = −1.

### 5.1 Fonctions ALU (opcode 0x0, champ fn)

| fn | Mnémonique | Opération |
|---|---|---|
| `000` | `ADD rd, rs1, rs2` | rd ← rs1 + rs2 |
| `001` | `SUB rd, rs1, rs2` | rd ← rs1 − rs2 |
| `010` | `AND rd, rs1, rs2` | ET bit à bit |
| `011` | `OR  rd, rs1, rs2` | OU bit à bit |
| `100` | `XOR rd, rs1, rs2` | OU exclusif |
| `101` | `SLL rd, rs1, rs2` | décalage logique à gauche de rs2[3:0] positions |
| `110` | `SRL rd, rs1, rs2` | décalage logique à droite (on entre des 0) |
| `111` | `SRA rd, rs1, rs2` | décalage arithmétique à droite (on recopie le bit 15) |

### 5.2 Conditions de branchement (format B, champ cond)

À utiliser juste après une instruction qui met les flags (souvent `CMP`, voir §7).

| cond | Mnémonique | Signification après `CMP a, b` | Test sur les flags |
|---|---|---|---|
| `000` | `B` (toujours) | — | toujours vrai |
| `001` | `BEQ` | a = b | Z = 1 |
| `010` | `BNE` | a ≠ b | Z = 0 |
| `011` | `BLT` | a < b (signé) | N ≠ V |
| `100` | `BGE` | a ≥ b (signé) | N = V |
| `101` | `BLTU` | a < b (non signé) | C = 1 |
| `110` | `BGEU` | a ≥ b (non signé) | C = 0 |
| `111` | `BGT` | a > b (signé) | Z = 0 et N = V |

Pas de `BLE` : on l'obtient en inversant les opérandes (`a ≤ b` ⇔ `b ≥ a` → `CMP b, a` puis `BGE`).

**Calcul de l'offset (à la main)** :
```
offset = adresse_cible − (adresse_du_branchement + 1)
```
On compte en **mots**. L'offset tient sur 9 bits signés, de −256 à +255. Au-delà, on utilise `JAL` ou `JALR`.

### 5.3 Instructions système (opcode 0x9)

Sous-fonction dans les bits [11:9], le reste à 0.

| Code | Mnémonique | Effet |
|---|---|---|
| `0x9000` | `HALT` | le CPU s'arrête (état HALT, une LED s'allume). Seul le reset le relance |
| `0x9200`–`0x9E00` | *réservés* | futurs `EI`/`DI`/`RETI` (interruptions) |

Remarque : le mot `0x0000` = `ADD R0, R0, R0` ne fait rien. C'est un **NOP** naturel.

### 5.4 Multiplication et division (opcode `0xA`) — ISA v1.1 (phase M2, 05/12/2026)

L'opcode `0xA`, réservé en v1.0, devient **`MUL`/`DIV`**. Un seul opcode, **format R** : le champ `fn` choisit l'opération. Les programmes v1.0 ne changent pas : aucun n'utilisait `0xA` (qui arrêtait le CPU).

```
 15      12 11    9 8     6 5     3 2    0
┌─────────┬───────┬───────┬───────┬───────┐
│  1010   │  rd   │  rs1  │  rs2  │  fn   │     OP rd, rs1, rs2
└─────────┴───────┴───────┴───────┴───────┘
```

| fn | Mnémonique | rd reçoit | Durée totale |
|---|---|---|---|
| `000` | `MUL`   | (rs1 × rs2)[15:0] : le même résultat, signé ou non | 3 cycles |
| `001` | `MULHU` | (rs1 × rs2)[31:16], opérandes **non signés** | 3 cycles |
| `010` | `MULH`  | (rs1 × rs2)[31:16], opérandes **signés** | 3 cycles |
| `011` | *réservé* | → HALT | 3 cycles |
| `100` | `DIVU`  | quotient non signé | **20 cycles** |
| `101` | `REMU`  | reste non signé | 20 cycles |
| `110` | `DIV`   | quotient signé, **arrondi vers 0** (comme en C) | 20 cycles |
| `111` | `REM`   | reste signé, **signe du dividende** (comme en C) | 20 cycles |

Dans `fn` d'une division : le bit 1 dit « signé », le bit 0 dit « je veux le reste ».

**Règles à retenir**
- **Les drapeaux Z N C V ne changent pas** (décision D5). Fais un `CMP` ou un `TST` après si tu en as besoin.
- **Division par 0** (jamais d'erreur, jamais de blocage, convention RISC-V) : quotient = `0xFFFF`, reste = dividende. Et la durée n'est que de 3 cycles.
- **−32768 ÷ −1** : quotient = −32768 (`0x8000`), reste = 0 (le vrai résultat, +32768, ne tient pas sur 16 bits).
- `DIV` et `REM` vérifient toujours : `a = (a DIV b) × b + (a REM b)`. Exemple : −9 ÷ 2 → quotient −4, reste −1.
- **Produit sur 32 bits** : `MUL rd1, a, b` donne le mot bas, `MULHU rd2, a, b` (ou `MULH`) le mot haut.
- Comme toujours : si `rd` = R0, le résultat est jeté ; `rd` peut être égal à `rs1` ou `rs2`.

**Encodages vérifiés** : `MUL R1, R2, R3` = **`0xA298`** · `DIV R4, R1, R2` = `0xA856` · `REMU R5, R5, R6` = `0xAB75`.

**Pourquoi 20 cycles ?** Le diviseur fait **un bit de quotient par cycle** : 16 cycles de calcul, plus 1 cycle pour écrire `rd`, en plus des 3 cycles habituels (voir rapport 02 §3, état `DIV`). Le multiplieur est un bloc DSP 18×18 du FPGA : il calcule pendant `EXEC`, donc aucune attente.

---

## 6. Charger une constante de 16 bits

Avec 16 bits d'instruction, on ne peut pas mettre une constante de 16 bits *dans* l'instruction. Il faut deux instructions :

```
LLI R1, 0x34     ; R1 = 0x0034
LUI R1, 0x12     ; R1 = 0x1234  (l'octet bas 0x34 est conservé)
```

⚠️ L'**ordre compte** : `LLI` met l'octet haut à zéro, donc il doit passer en premier. Pour une constante < 256, `LLI` seul suffit. Pour −32 à +31, `ADDI rd, R0, imm` aussi.

Astuce utile pour le texte : un caractère avec sa couleur, c'est 0xAACC (AA = attribut, CC = code ASCII). Donc :
```
LLI R1, 0x48     ; 'H'
LUI R1, 0x0F     ; R1 = 0x0F48 = 'H' blanc sur noir
```

---

## 7. Pseudo-instructions (raccourcis pour toi, pas de matériel en plus)

Grâce à R0 = 0 :

| Pseudo | Vraie instruction | Remarque |
|---|---|---|
| `NOP` | `ADD R0, R0, R0` | = 0x0000 |
| `MOV rd, rs` | `ADD rd, rs, R0` | |
| `CMP ra, rb` | `SUB R0, ra, rb` | met les flags, résultat jeté |
| `TST ra` | `OR R0, ra, R0` | met Z et N selon ra |
| `NEG rd, rs` | `SUB rd, R0, rs` | |
| `INC rd` / `DEC rd` | `ADDI rd, rd, 1` / `ADDI rd, rd, −1` | |
| `LI rd, 0xHHLL` | `LLI rd, 0xLL` puis `LUI rd, 0xHH` | 2 instructions |
| `J cible` | `B offset` ou `JAL` (si R7 n'a pas d'importance) | |
| `CALL cible` | `JAL offset` | |
| `RET` | `JALR R0, R7, 0` | = 0x81C0 |
| `JR rs` | `JALR R0, rs, 0` | |
| `PUSH rx` | `ADDI R6, R6, −1` puis `SW rx, 0(R6)` | la pile descend |
| `POP rx` | `LW rx, 0(R6)` puis `ADDI R6, R6, 1` | |

---

## 8. Convention d'appel des sous-programmes [PROPOSITION]

Une convention, c'est un accord entre l'appelant et l'appelé. Sans elle, les sous-programmes s'écrasent mutuellement leurs registres.

| Registres | Rôle | Qui les sauvegarde ? |
|---|---|---|
| R1, R2, R3 | arguments à l'entrée, R1 = valeur de retour | l'**appelant** (s'il en a encore besoin après l'appel) |
| R4, R5 | variables longues | l'**appelé** (s'il les utilise, il les PUSH/POP) |
| R6 (SP) | pile, initialisée à 0x8000 par le moniteur (le 1er PUSH écrit en 0x7FFF) | — |
| R7 (LR) | adresse de retour | un sous-programme qui en appelle un autre doit **PUSH R7** avant |

Lecture : Patterson & Hennessy 2.8 (*Supporting Procedures*), même idée en RISC-V.

---

## 9. Évolutions prévues (pour ne pas se bloquer plus tard)

| Opcode réservé | Idée |
|---|---|
| `0xA` | ✅ **fait (ISA v1.1, §5.4)** : `MUL`, `MULH`, `MULHU`, `DIV`, `DIVU`, `REM`, `REMU` |
| `0xB` | accès octet (`LB`/`SB`), si tu passes un jour à l'adressage octet |
| `0xC` | interruptions : `EI`, `DI`, `RETI`, registre EPC |
| `0xD`–`0xF` | libres |

**Passage à 32 bits (IM-2)**. Deux chemins possibles, à décider plus tard :
1. **Registres 32 bits, instructions toujours 16 bits** (comme ARM Thumb). On garde l'encodage, on élargit les données. Dans le HDL, si tu écris dès maintenant `parameter XLEN = 16` partout dans le chemin de données, ce passage devient beaucoup plus simple.
2. **Nouvelle ISA à instructions 32 bits**, plus de registres (comme RISC-V). Il faut un nouveau décodeur, mais la microarchitecture multicycle se réutilise.

---

## 10. Encodage à la main : exemples vérifiés

Méthode : écrire les champs en binaire, les coller, puis regrouper par 4 bits pour obtenir l'hexa.

**Exemple détaillé : `ADD R1, R2, R3`**
```
opcode=0000  rd=001  rs1=010  rs2=011  fn=000
→ 0000 001 010 011 000
→ 0000 0010 1001 1000
→   0    2    9    8     = 0x0298
```

**Exemple avec immédiat négatif : `ADDI R1, R1, −1`**
```
−1 sur 6 bits en complément à 2 = 111111
opcode=0001  rd=001  rs1=001  imm6=111111
→ 0001 0010 0111 1111 = 0x127F
```

### Aide-mémoire

| Instruction | Hexa |
|---|---|
| `ADD R1, R2, R3` | `0298` |
| `CMP R1, R2` (= `SUB R0, R1, R2`) | `0051` |
| `ADDI R1, R1, −1` | `127F` |
| `LLI R1, 0x41` | `4241` |
| `LUI R1, 0x80` | `5280` |
| `LW R3, 0(R2)` | `2680` |
| `SW R1, 0(R2)` | `3280` |
| `B −1` (boucle infinie sur place) | `61FF` |
| `RET` | `81C0` |
| `JALR R7, R5, 0` (appel lointain via R5) | `8F40` |
| `HALT` | `9000` |

### Programme 1 : afficher « H » en haut à gauche de l'écran

La VRAM commence à 0x8000 (rapport 03).

| Adresse | Hexa | Assembleur | Commentaire |
|---|---|---|---|
| 0000 | `4400` | `LLI R2, 0x00` | |
| 0001 | `5480` | `LUI R2, 0x80` | R2 = 0x8000 (début VRAM) |
| 0002 | `4248` | `LLI R1, 0x48` | 'H' |
| 0003 | `520F` | `LUI R1, 0x0F` | R1 = 0x0F48 : blanc sur noir |
| 0004 | `3280` | `SW R1, 0(R2)` | écrit dans la case (0,0) |
| 0005 | `61FF` | `B −1` | boucle infinie |

### Programme 2 : boucle décomptée (test des flags)

| Adresse | Hexa | Assembleur | Commentaire |
|---|---|---|---|
| 0010 | `420A` | `LLI R1, 10` | compteur = 10 |
| 0011 | `127F` | `ADDI R1, R1, −1` | R1−− (met Z quand R1 = 0) |
| 0012 | `65FE` | `BNE −2` | 0x11 − (0x12+1) = −2 → imm9 = 1 1111 1110 |
| 0013 | `9000` | `HALT` | à la fin, R1 doit valoir 0 |

Ces deux programmes seront tes **premiers tests en simulation** (rapport 02 §8).

---

## 11. Décisions (validées le 30/11/2026)

- [x] **R0 = 0** câblé : validé
- [x] **C = emprunt** pour SUB (style 8086) : validé
- [x] 8ᵉ condition = **`BGT`** : validé
- [x] **`ADDI` met à jour les flags** : validé
- [x] Adressage **par mot de 16 bits** : validé
- [x] Fiche papier prête : **`fiche_ISA_IM-1.pdf`** (recto-verso A4, dans ce dossier). Recto = formats, opcodes, fonctions ALU, conditions ; verso = méthode d'encodage par addition hexa, tables de valeurs des registres et des immédiats négatifs, exemples vérifiés, carte mémoire. Source modifiable : `fiche_ISA_IM-1.html` (s'imprime depuis un navigateur).

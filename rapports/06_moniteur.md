# IM-1 — Rapport 06 : le logiciel moniteur

> Le moniteur est le **premier programme** de IM-1. Il est chargé dans la RAM (0x0000–0x0FFF) à la configuration du FPGA et démarre au reset. Il gère l'écran, le clavier, et propose un petit shell pour lire et écrire la mémoire, saisir un programme et le lancer.
> Tu as choisi d'**assembler à la main** : ce rapport donne donc une méthode de travail en plus du contenu.
> Statut : **[PROPOSITION] v0.1**.

---

## 1. Ce que voit l'utilisateur

```
 IM-1 Moniteur v0.1
 > H
 R aaaa        lire un mot          W aaaa vvvv   écrire un mot
 D aaaa        afficher 64 mots     E aaaa        saisir des mots
 G aaaa        exécuter             C             effacer l'écran
 K             codes clavier bruts
 > W 1000 4248
 > R 1000
 1000: 4248
 > E 1000
 1000: 423F            ← LLI R1, 0x3F
 1001: 4430            ← LLI R2, 0x30
 1002: 54F0            ← LUI R2, 0xF0   (R2 = 0xF030 = LEDS)
 1003: 3280            ← SW  R1, 0(R2)
 1004: 81C0            ← RET
 1005:                 ← ligne vide = fin de saisie
 > G 1000              (les 6 LEDs s'allument)
 > _
```

| Commande | Effet | Utilité |
|---|---|---|
| `H` | aide | |
| `C` | efface l'écran, curseur en haut à gauche | |
| `R aaaa` | affiche le mot à l'adresse aaaa | lire un registre E/S, vérifier un résultat |
| `W aaaa vvvv` | écrit vvvv à l'adresse aaaa | piloter les LEDs (`W F030 003F`), patcher un octet |
| `D aaaa` | affiche 8 lignes × 8 mots à partir de aaaa | relire un programme saisi |
| `E aaaa` | saisie : chaque ligne tapée = un mot écrit, à aaaa, aaaa+1… | **charger un programme assemblé à la main** |
| `G aaaa` | appelle le programme en aaaa (`JALR R7`). Il revient au moniteur par `RET` | exécuter |
| `K` | affiche le code HID brut de chaque touche (Échap pour sortir) | construire ta table AZERTY (rapport 05 §8) |

---

## 2. Organisation de la zone moniteur

```
 0x0000  ┌──────────────────────────────┐
         │ Point d'entrée (reset)       │  B init
 0x0010  ├──────────────────────────────┤
         │ TABLE DE SAUT (API)          │  adresses FIXES, ne changent jamais :
         │ 0x0010  B putc               │   un programme utilisateur fait
         │ 0x0011  B getc               │   « JAL vers 0x0010 » pour afficher
         │ 0x0012  B puts               │   un caractère, même si le moniteur
         │ 0x0013  B print_hex16        │   est modifié
         │ 0x0014  B readline           │
         │ 0x0015…0x001F  (réservé)     │
 0x0020  ├──────────────────────────────┤
         │ Routines + interpréteur      │
         │ de commandes                 │
 0x0E00  ├──────────────────────────────┤
         │ Table HID → ASCII sans Maj   │  128 mots
 0x0E80  │ Table HID → ASCII avec Maj   │  128 mots
 0x0F00  ├──────────────────────────────┤
         │ Variables : 0x0F00 CURSEUR   │
         │   0x0F01 longueur ligne      │
         │   0x0F10–0x0F5F tampon ligne │  80 caractères
 0x0FFF  └──────────────────────────────┘
```

**La table de saut** est une idée des BIOS des vieux PC : les programmes appellent toujours la même adresse, même si la routine réelle a été déplacée. Contrainte : une entrée est un `B` (±256 mots), donc les routines de l'API doivent se trouver dans les 256 mots qui suivent la table. On n'utilise pas `JAL` dans la table, car il écraserait R7, l'adresse de retour de l'appelant.

⚠️ **Depuis un programme utilisateur (en 0x1000 et au-delà), la table est trop loin pour un `JAL`**, qui porte à ±2 048 mots seulement. Il faut passer par un registre :
```
LLI  R5, 0x10        ; R5 = 0x0010 (entrée putc)
JALR R7, R5, 0       ; appel : R7 = retour, saut en 0x0010
```
R5 étant « sauvegardé par l'appelé », le programme doit le PUSH/POP s'il l'utilisait déjà. Et comme R7 est écrasé, il doit avoir sauvegardé **son propre** R7 (celui qui ramène au moniteur) avant l'appel.

---

## 3. Les routines et leur « contrat »

Elles suivent la convention d'appel du rapport 01 §8 (arguments dans R1–R3, résultat dans R1, R4–R5 préservés, RET à la fin).

| Routine | Entrée | Sortie | Ce qu'elle fait |
|---|---|---|---|
| `putc` | R1 = caractère | — | CR → début de la ligne suivante ; BS → recule d'une case et efface ; sinon écrit le caractère (attribut 0x0F) et avance ; défile si le curseur dépasse 2 399 ; met à jour `CURSOR_POS` (0xF010) |
| `puts` | R1 = adresse d'une chaîne (1 caractère par mot, terminée par 0) | — | appelle `putc` en boucle |
| `print_hex16` | R1 = valeur | — | affiche 4 chiffres hexadécimaux |
| `getc` | — | R1 = caractère ASCII | attend un événement clavier (`KBD_STATUS` bit 0), lit `KBD_DATA`, choisit la table selon Maj, ignore les touches sans caractère (valeur 0 dans la table) |
| `readline` | — | R1 = longueur | lit une ligne dans le tampon 0x0F10, avec écho et gestion du retour arrière, jusqu'à Entrée |
| `parse_hex` | R1 = pointeur dans le tampon | R1 = valeur, R2 = pointeur après le nombre, R3 = 0 si OK | saute les espaces, lit 1 à 4 chiffres hexa |
| `scroll` | — | — | recopie les lignes 1 à 29 vers 0 à 28, efface la ligne 29 |

### Pseudo-code de `putc` (à traduire en assembleur IM-1)

```
putc(c):
    pos = MEM[0x0F00]                       // curseur
    si c == 0x0D (Entrée) :
        pos = (pos / 80 + 1) * 80           // début de la ligne suivante
    sinon si c == 0x08 (retour arrière) :
        si pos > 0 : pos = pos - 1 ; VRAM[pos] = 0x0F20   (espace)
    sinon :
        VRAM[pos] = 0x0F00 | c ; pos = pos + 1
    si pos >= 2400 :
        scroll() ; pos = pos - 80
    MEM[0x0F00] = pos ; MEM[0xF010] = pos   // variable + curseur matériel
```

⚠️ **Il n'y a pas d'instruction de division.** `pos / 80` se fait par **soustractions successives** (au plus 29 tours), ou en tenant **deux variables**, ligne et colonne, au lieu d'un seul index. Choisis la deuxième solution, plus simple en assembleur : `index = ligne × 80 + colonne` se calcule avec deux décalages et une addition (`ligne<<6 + ligne<<4`).

### L'interpréteur de commandes

```
init:
    SP = 0x8000 ; CURSEUR = 0 ; effacer l'écran ; puts("IM-1 Moniteur v0.1")
boucle:
    puts("\r> ") ; n = readline()
    selon tampon[0] :
        'H' → afficher l'aide
        'C' → effacer l'écran
        'R' → a = parse_hex ; afficher a ": " MEM[a]
        'W' → a = parse_hex ; v = parse_hex ; MEM[a] = v
        'D' → a = parse_hex ; 8 lignes de 8 mots
        'E' → a = parse_hex ; répéter : afficher a ": " ; lire une ligne ;
                                si vide → fin ; MEM[a] = parse_hex ; a++
        'G' → a = parse_hex ; appeler a (JALR R7, Rx, 0)
        'K' → répéter : afficher le code brut de KBD_DATA jusqu'à Échap
        sinon → puts("?")
    aller à boucle
```

Pour `G` : le programme utilisateur doit **revenir par `RET`** avec R7 et SP intacts. S'il appelle lui-même des routines, il doit faire `PUSH R7` au début et `POP R7` avant son `RET`.

---

## 4. Exemple complet vérifié : `putc` version 0

Version minimale, sans CR, sans BS, sans défilement : elle écrit le caractère au curseur et avance. C'est la première étape, et c'est elle que le test `test_appel` du rapport 02 utilise. **Simulée** : deux appels ('H' puis 'i') donnent mem[0x8000] = 0x0F48, mem[0x8001] = 0x0F69 et CURSEUR = 2.

| Adresse | Hexa | Assembleur | Commentaire |
|---|---|---|---|
| 0100 | `4400` | `LLI R2, 0x00` | |
| 0101 | `540F` | `LUI R2, 0x0F` | R2 = 0x0F00 (&CURSEUR) |
| 0102 | `2680` | `LW R3, 0(R2)` | R3 = curseur |
| 0103 | `520F` | `LUI R1, 0x0F` | R1 = 0x0F__ : attribut blanc sur noir, le caractère reste dans l'octet bas |
| 0104 | `4400` | `LLI R2, 0x00` | |
| 0105 | `5480` | `LUI R2, 0x80` | R2 = 0x8000 (VRAM) |
| 0106 | `0498` | `ADD R2, R2, R3` | R2 = adresse de la case |
| 0107 | `3280` | `SW R1, 0(R2)` | écrit le caractère |
| 0108 | `16C1` | `ADDI R3, R3, 1` | curseur + 1 |
| 0109 | `4400` | `LLI R2, 0x00` | |
| 010A | `540F` | `LUI R2, 0x0F` | R2 = 0x0F00 |
| 010B | `3680` | `SW R3, 0(R2)` | sauvegarde le curseur |
| 010C | `81C0` | `RET` | |

Programme d'appel (test) :

| Adresse | Hexa | Assembleur | Calcul de l'offset |
|---|---|---|---|
| 0000 | `4248` | `LLI R1, 'H'` | |
| 0001 | `70FE` | `JAL putc` | 0x0100 − (0x0001 + 1) = 0xFE |
| 0002 | `4269` | `LLI R1, 'i'` | |
| 0003 | `70FC` | `JAL putc` | 0x0100 − (0x0003 + 1) = 0xFC |
| 0004 | `9000` | `HALT` | |

Remarque : `putc` utilise R2 et R3 sans les sauvegarder. C'est permis par la convention (registres « appelant »), mais l'appelant ne doit donc rien y laisser d'important.

---

## 5. Méthode d'assemblage à la main

### La feuille de travail (une ligne par instruction)

| Adresse | Étiquette | Assembleur | op | rd/cond | rs1 | rs2/imm | fn | Hexa |
|---|---|---|---|---|---|---|---|---|
| 0011 | `boucle` | `ADDI R1, R1, -1` | 0001 | 001 | 001 | 111111 | | 127F |
| 0012 | | `BNE boucle` | 0110 | 010 | — | 1 1111 1110 | | 65FE |

### Deux passes
1. **Passe 1** : écrire tout le programme en assembleur, attribuer une adresse à chaque ligne, noter les adresses des étiquettes dans une table (ex. `putc = 0x0100`).
2. **Passe 2** : encoder chaque instruction. Pour les branchements : `offset = cible − (adresse + 1)`, puis complément à 2 sur 9 bits (Bcc) ou 12 bits (JAL).

### Astuces pour ne pas tout recalculer à chaque modification
- **Laisse des trous** : termine chaque routine par quelques `NOP` (0x0000) de réserve, et fais démarrer chaque routine à une adresse ronde (0x0100, 0x0140…). Ajouter une instruction ne décale alors pas toute la suite.
- **Passe par la table de saut** : seules les entrées de la table connaissent les vraies adresses.
- **Vérifie chaque routine en simulation** (rapport 02 §8) avant de la mettre dans `monitor.hex`.
- Complément à 2 rapide : −1 = tout à 1 ; −2 = …1110 ; pour −n, écris n − 1 en binaire et inverse tous les bits.

### Format du fichier `monitor.hex`

```
// monitor.hex : contenu initial de la RAM (lu par $readmemh)
@0000
6000    // 0000 : B init (offset à calculer)
@0010
60EF    // 0010 : B putc  -> 0x0100 - 0x0011 = 0xEF
// ...
@0100
4400    // putc : LLI R2, 0x00
540F    //        LUI R2, 0x0F
```

- `@aaaa` : adresse de la suite (hexa, en mots).
- Les commentaires `//` sont autorisés, **profites-en** : mets l'assembleur en commentaire de chaque ligne. C'est ton seul « listing ».

---

## 6. Ordre de développement du moniteur

| Étape | Contenu | Test |
|---|---|---|
| M0 | `putc` v0 + un programme qui écrit « IM-1 » | texte à l'écran |
| M1 | `putc` complet (CR, BS, défilement) + `puts` + `print_hex16` | afficher 0x0000 à 0x00FF en hexa, avec défilement |
| M2 | `getc` en mode **K** (codes bruts) | appuyer sur toutes les touches, remplir la table AZERTY |
| M3 | tables HID → ASCII + écho | taper du texte à l'écran = **terminal « écho »** ✅ |
| M4 | `readline` + `parse_hex` + commandes R / W | `W F030 003F` allume les 6 LEDs |
| M5 | commandes D / E / G / C / H | saisir le programme « H » du rapport 01 en 0x1000 et l'exécuter |

---

## 7. Remarque honnête sur la taille du travail

Estimation : le moniteur complet fera environ **350 à 450 instructions**. Assemblé à la main, c'est plusieurs séances de travail, et chaque erreur d'offset coûte du temps de débogage. C'est tout à fait faisable (les premiers micro-ordinateurs ont été programmés comme ça), et c'est très formateur : tu connaîtras ton ISA par cœur.

Si ça devient trop pénible, sache qu'un **assembleur minimal** pour IM-1 tient en environ 150 lignes de Python. Ce n'est pas une obligation, juste une porte de sortie. Tu peux aussi l'écrire **plus tard**, en connaissant parfaitement l'encodage grâce au travail à la main. Le chapitre 6.5 de Harris & Harris (*Compiling, Assembling, and Loading*) explique comment fonctionne un assembleur.

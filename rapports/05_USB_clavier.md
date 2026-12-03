# IM-1 — Rapport 05 : hôte USB pour clavier (from scratch)

> **Le bloc le plus difficile du projet.** L'USB a été conçu pour qu'un *logiciel* (un pilote sur un vrai CPU) gère la plus grande partie du protocole. On va le faire en matériel, couche par couche, en se limitant au strict nécessaire : **un clavier, en mode « boot protocol », en USB low-speed (1,5 Mbit/s)**.
> ✅ Les octets de requêtes et les CRC donnés au §5 et au §7 ont été recalculés par script. Ils retrouvent les valeurs connues des traces USB réelles (`2D 00 10`, `DD 94`) et les résidus de la norme.
> 📖 Référence principale : la norme **USB 2.0** (chap. 7 électrique, chap. 8 protocole, chap. 9 requêtes standard) et la spécification **HID 1.11** (annexe B, boot protocol), téléchargeables sur usb.org. Ils ne sont pas dans ton dossier de docs.

---

## 1. Avant tout : ton clavier est-il low-speed ?

✅ **Vérifié le 30/11/2026 : ton HP 803181-051 est en low-speed (1,5 Mb/s).** La v1 décrite dans ce rapport lui convient. (Il reste utile de relever `lsusb -v` pour connaître son interface et son endpoint, voir ci-dessous.)

| Vitesse | Débit | Difficulté en FPGA | Qui l'utilise |
|---|---|---|---|
| **Low-speed** | 1,5 Mbit/s | ★★★ (ce rapport) | beaucoup de claviers et souris filaires simples |
| **Full-speed** | 12 Mbit/s | ★★★★ (horloge 48–60 MHz, paquets SOF, timings 8× plus serrés) | claviers « gaming », **récepteurs sans fil** (souvent) |

### Ton clavier : HP 803181-051

C'est un clavier de la gamme **HP USB Slim Business** (le suffixe -051 désigne la version française). Les fiches produit de la version US (803181-001) indiquent les modèles **KU-1469 / SK-2120**, en filaire USB. Aucune fiche ne donne sa **vitesse USB** : je ne peux donc pas te dire s'il est low-speed. C'est un clavier de bureau basique, ce qui est plutôt bon signe, mais **il faut le vérifier**. Deux façons :

**Sur ton Mac** : menu Pomme → Informations système (Rapport système) → **USB** → sélectionne le clavier HP → ligne **« Vitesse »**.
- « Jusqu'à 1,5 Mb/s » → low-speed ✅
- « Jusqu'à 12 Mb/s » → full-speed ❌ pour la v1

**Sur ton PC Fedora** : branche le clavier, puis dans un terminal :
```
lsusb -t
```
Repère la ligne `Class=Human Interface Device`. En fin de ligne, **`1.5M`** = low-speed ✅, **`12M`** = full-speed ❌.

Pendant que tu y es, lance aussi `lsusb -v` (avec `sudo`) et garde le résultat pour le clavier HP. Tu y trouveras les valeurs à attendre pendant l'énumération (§7) : `bMaxPacketSize0`, le numéro d'interface du clavier, l'adresse de son endpoint IN (`bEndpointAddress`, souvent `0x81` = endpoint 1 IN) et `bInterval`. Ça remplace l'hypothèse « interface 0 / endpoint 1 » par des valeurs réelles. **Envoie-moi ce résultat** et j'adapte la séquence du §7.

S'il s'avère full-speed, le plus simple pour la v1 est de trouver un autre clavier USB filaire basique et de vérifier sa vitesse de la même façon.

---

## 2. Câblage

```
     Connecteur USB-A femelle               Tang Nano 20K
     (vu de face)
     ┌─────────────────┐
     │ 1   2   3   4   │      1  VBUS ───────────────── broche 5V de la carte
     │ ▄   ▄   ▄   ▄   │      2  D-   ───────┬───────── FPGA broche 42 (*)
     └─────────────────┘                    │
                                          15 kΩ
                                            │
                                           GND
                            3  D+   ───────┬───────── FPGA broche 41 (*)
                                           │
                                         15 kΩ
                                           │
                                          GND
                            4  GND  ───────────────── GND de la carte
```

(*) Broches **41 (D+) et 42 (D−)** : ce sont celles du projet de démonstration `usb_hid_host` de nand2mario pour la Tang Nano 20K. Ce projet est open source ; je le cite pour le câblage, pas pour réutiliser son code. **Avant de souder, vérifie ces broches sur le schéma officiel de brochage Sipeed** (l'image *pinlabel* du wiki Tang Nano 20K) : qu'elles soient libres et sur une banque en 3,3 V.

| Élément | Pourquoi |
|---|---|
| **2 résistances de 15 kΩ vers la masse** sur D+ et D− | c'est le rôle de l'**hôte** dans la norme : au repos, sans appareil, les deux lignes sont à 0. Le **clavier**, lui, contient une résistance de tirage de **1,5 kΩ** vers 3,3 V : sur **D−** s'il est low-speed, sur **D+** s'il est full-speed. C'est comme ça que l'hôte détecte la vitesse |
| **VBUS = 5 V** de la carte | alimente le clavier (qq dizaines de mA pour un clavier filaire simple). La carte est elle-même alimentée par son USB-C |
| Niveaux 3,3 V sur D+/D− | compatibles : la norme veut un niveau haut entre 2,8 et 3,6 V en low/full-speed |

⚠️ **Le 5 V ne doit JAMAIS toucher une broche du FPGA** (tension max 3,3 V). Soude VBUS en dernier, et vérifie au multimètre qu'il n'y a pas de court-circuit entre VBUS et D+/D− avant de brancher.

Contraintes `.cst` (exemple) :
```
IO_LOC  "usb_dp" 41;
IO_PORT "usb_dp" IO_TYPE=LVCMOS33 PULL_MODE=NONE;   // pas de pull interne : les 15 kΩ externes suffisent
IO_LOC  "usb_dm" 42;
IO_PORT "usb_dm" IO_TYPE=LVCMOS33 PULL_MODE=NONE;
```

---

## 3. Les états de la ligne

En USB, on ne lit pas « D+ = 1 » mais des **états** formés par la paire :

| État | D+ | D− | Signification en **low-speed** |
|---|---|---|---|
| **J** | 0 | 1 | état de repos (*idle*) |
| **K** | 1 | 0 | état opposé |
| **SE0** | 0 | 0 | fin de paquet (EOP), reset, ou rien de branché |
| SE1 | 1 | 1 | interdit (erreur) |

⚠️ En **full-speed**, J et K sont **inversés** (J = D+ haut). Écris ton code avec des signaux `line_j` / `line_k` calculés à partir d'un paramètre de vitesse : ça t'évitera de tout réécrire le jour où tu passeras en full-speed.

Côté FPGA, chaque ligne est une broche **bidirectionnelle** (trois états) :
```verilog
    assign usb_dp = tx_oe ? tx_dp : 1'bz;   // l'hôte parle, ou relâche la ligne (haute impédance)
    assign usb_dm = tx_oe ? tx_dm : 1'bz;
```

---

## 4. Architecture en couches

```
 ┌──────────────────────────────────────────────────────────────┐
 │ Couche 4 : ÉNUMÉRATION + SCRUTATION                          │
 │   machine d'états : reset, SET_ADDRESS, SET_CONFIGURATION,   │
 │   SET_PROTOCOL(boot), puis IN toutes les ~10 ms              │
 │   → génère les événements « touche appuyée » vers la FIFO    │
 ├──────────────────────────────────────────────────────────────┤
 │ Couche 3 : TRANSACTIONS                                      │
 │   SETUP / IN / OUT : jeton → données → poignée de main       │
 │   bascule DATA0/DATA1, NAK, STALL, délai de réponse          │
 ├──────────────────────────────────────────────────────────────┤
 │ Couche 2 : PAQUETS                                           │
 │   PID, adresse/endpoint, CRC5 (jetons), CRC16 (données)      │
 ├──────────────────────────────────────────────────────────────┤
 │ Couche 1 : PHY (bits)                                        │
 │   NRZI, bit stuffing, SYNC, EOP, récupération d'horloge,     │
 │   keep-alive toutes les 1 ms                                 │
 └──────────────────────────────────────────────────────────────┘
                      D+ / D−  (broches 41 / 42)
```

**Développe et simule chaque couche séparément**, de bas en haut. C'est ta seule chance de déboguer l'USB sans analyseur de protocole.

### Qui pilote l'énumération : matériel ou ton CPU ?

| Option | Principe | Pour | Contre |
|---|---|---|---|
| **A. Séquenceur matériel** (proposé pour la v1) | la couche 4 est une machine d'états figée | le clavier marche **indépendamment** du CPU ; on peut le tester sur LEDs avant que le CPU existe | moins souple (un clavier exotique peut échouer) |
| B. Logiciel IM-1 | le CPU envoie les requêtes via des registres « moteur de transactions » | très formateur, c'est comme ça que font les vrais OS | il faut que **le CPU et l'USB marchent tous les deux** pour déboguer l'un ou l'autre |

Commence par A. Tu pourras passer à B plus tard : les couches 1 à 3 restent les mêmes.

---

## 5. Couche 1 : la couche physique

### Horloge et échantillonnage
À 1,5 Mbit/s, un bit dure **667 ns**. Avec une horloge de **12 MHz**, ça fait **8 cycles par bit**.

```
 Réception : on se cale sur les transitions
   D+ ──┐       ┌───────────────┐       ┌───
        └───────┘               └───────┘
 cycles: 0 1 2 3 4 5 6 7 0 1 2 3 4 5 6 7 0 1 ...
                 ▲               ▲
                 └ échantillon au milieu du bit (compteur = 4)
   À chaque transition détectée, le compteur de phase est remis à 0 :
   c'est une « PLL numérique » très simple, qui suit le rythme du clavier.
```

N'oublie pas de **synchroniser D+ et D− sur 2 bascules** à l'entrée (rapport 03 §5) : ils viennent de l'extérieur, de manière asynchrone.

### NRZI : l'information est dans les transitions

| Bit à envoyer | Effet sur la ligne |
|---|---|
| **0** | la ligne **change** d'état (J↔K) |
| **1** | la ligne **reste** dans son état |

### Bit stuffing
Après **six 1 consécutifs**, l'émetteur insère un **0** (donc une transition) pour que le récepteur ne perde pas le rythme. Le récepteur retire ce 0. Si le récepteur voit sept 1 de suite, c'est une erreur.

### Structure d'un paquet sur la ligne

```
 repos J │ SYNC        │ PID  │ données … │ CRC │ EOP          │ repos J
         │ KJKJKJKK    │      │           │     │ SE0 SE0 J    │
         │ = 00000001  │      │           │     │ (2 bits SE0  │
         │   (en NRZI) │      │           │     │  + 1 bit J)  │
```

Tout est envoyé **bit de poids faible en premier**, sauf les CRC (voir §6).

### Keep-alive (indispensable)
En low-speed, l'hôte doit envoyer un **EOP seul** au moins **toutes les 1 ms**. Sans activité pendant 3 ms, le clavier se met en **veille** et ne répond plus. Ton PHY doit donc générer cet EOP automatiquement, entre deux transactions.

### Reset du bus
L'hôte force **SE0 pendant au moins 10 ms** (prends 50 ms, c'est sans risque), puis relâche la ligne et attend environ 10 ms avant la première requête.

---

## 6. Couche 2 : les paquets

### PID (identifiant de paquet)
Octet = 4 bits de type + leur complément (sert à détecter les erreurs).

| Type | PID | Octet envoyé |
|---|---|---|
| OUT (jeton) | 0001 | `E1` |
| IN (jeton) | 1001 | `69` |
| SETUP (jeton) | 1101 | `2D` |
| DATA0 | 0011 | `C3` |
| DATA1 | 1011 | `4B` |
| ACK | 0010 | `D2` |
| NAK | 1010 | `5A` |
| STALL | 1110 | `1E` |

### Les 3 formes de paquets

```
 Jeton (IN, OUT, SETUP) : │ PID │ ADDR (7 bits) │ ENDP (4 bits) │ CRC5 │   = 3 octets
 Données (DATA0/1)       : │ PID │ 0 à 8 octets (low-speed)      │ CRC16 │
 Poignée de main         : │ PID │                                  (ACK, NAK, STALL)
```

### Les CRC

| CRC | Polynôme | Valeur initiale | Couvre | Envoyé |
|---|---|---|---|---|
| CRC5 | x⁵ + x² + 1 (`00101`) | `11111` | ADDR + ENDP (11 bits) | **complémenté**, bit de poids **fort** en premier |
| CRC16 | x¹⁶ + x¹⁵ + x² + 1 (`8005`) | `FFFF` | les octets de données | **complémenté**, bit de poids **fort** en premier |

Calcul **série**, un bit à la fois, au rythme où les bits passent :

```verilog
    // CRC5 : un pas par bit de données (bits envoyés LSB en premier)
    wire fb5 = bit_in ^ crc5[4];
    always @(posedge clk)
        if (crc_init)      crc5 <= 5'b11111;
        else if (crc_step) crc5 <= {crc5[3:0], 1'b0} ^ (fb5 ? 5'b00101 : 5'b00000);
    // À la fin : on envoie ~crc5, en commençant par ~crc5[4].
    // CRC16 : même structure sur 16 bits avec le polynôme 16'h8005.
```

**Vérification en réception** : on fait passer dans le registre les données **et** le CRC reçu. Si tout est correct, il reste un **résidu fixe** : `01100` pour le CRC5, `1000000000001101` (0x800D) pour le CRC16. Pas besoin de comparer octet par octet.

### Vecteurs de test (vérifiés)

| Paquet | Octets attendus |
|---|---|
| SETUP, adresse 0, endpoint 0 | `2D 00 10` |
| SETUP, adresse 1, endpoint 0 | `2D 01 E8` |
| IN, adresse 1, endpoint 1 | `69 81 58` |
| DATA0 : GET_DESCRIPTOR(Device, 64) | `C3 80 06 00 01 00 00 40 00 DD 94` |

Mets-les dans ton banc de test : si ton générateur de paquets produit ces octets, tes couches 1 et 2 sont justes.

---

## 7. Couches 3 et 4 : transactions et énumération

### Une transaction

```
 SETUP (requête de contrôle)            IN (lecture)
 Hôte    ──► SETUP (jeton)              Hôte    ──► IN (jeton)
 Hôte    ──► DATA0 (8 octets)           Clavier ──► DATAx (données)  ou NAK (rien de neuf)
 Clavier ──► ACK                        Hôte    ──► ACK
```

- **Délai de réponse** : l'appareil a environ **16 à 18 temps de bit** (≈ 12 µs en low-speed) pour répondre. Au-delà, l'hôte considère que c'est raté et réessaie.
- **DATA0 / DATA1** : on alterne à chaque transfert réussi, pour détecter les doublons. Le SETUP utilise toujours DATA0. Les données de l'étape qui suit commencent par DATA1. L'étape de **statut** (paquet de données vide, dans le sens inverse) utilise toujours DATA1.
- **NAK** = « pas prêt ou rien de nouveau » : on réessaie plus tard. **STALL** = « je ne sais pas faire » : on abandonne cette requête.

### Transfert de contrôle (3 étapes)
```
 1. SETUP  : SETUP + DATA0(8 octets de requête) + ACK
 2. DONNÉES (si la requête en demande) : IN + DATA1 + ACK, IN + DATA0 + ACK, …
 3. STATUT : paquet vide dans le sens opposé (IN si la requête n'avait pas de données)
```

### La séquence d'énumération (séquenceur matériel, option A)

| # | Étape | Requête (8 octets, + CRC16 vérifié) | Remarque |
|---|---|---|---|
| 0 | Attendre la connexion | — | D− monte (tirage 1,5 kΩ du clavier) → attendre 100 ms (rebonds, stabilisation) |
| 1 | **Reset bus** | — | SE0 pendant 50 ms, puis 10 ms d'attente |
| 2 | GET_DESCRIPTOR (Device), 8 octets, adresse 0 | `80 06 00 01 00 00 08 00` + `EB 94` | facultatif pour un clavier boot, mais **excellent test** : si tu reçois 8 octets cohérents (le 1er vaut 0x12 = 18, la taille du descripteur), tes couches 1 à 3 marchent |
| 3 | **SET_ADDRESS (1)** | `00 05 01 00 00 00 00 00` + `EB 25` | puis attendre 2 ms ; ensuite on parle à l'adresse 1 |
| 4 | GET_DESCRIPTOR (Configuration) | `80 06 00 02 00 00 LL 00` (LL = longueur) | pour trouver l'interface clavier et son endpoint IN. **v1 simplifiée** : on suppose interface 0 / endpoint 1, et on lit quand même le descripteur pour vérifier (affichage sur les LEDs ou à l'écran) |
| 5 | **SET_CONFIGURATION (1)** | `00 09 01 00 00 00 00 00` + `27 25` | le clavier devient actif |
| 6 | **SET_PROTOCOL (boot)** | `21 0B 00 00 00 00 00 00` + `C6 E0` | demande le format de rapport simple et fixe de 8 octets |
| 7 | SET_IDLE (0) | `21 0A 00 00 00 00 00 00` + `D6 20` | facultatif : le clavier n'envoie que les changements |
| 8 | **Scrutation** | IN adresse 1, endpoint 1, toutes les ~10 ms | NAK = rien de neuf ; DATA = rapport de 8 octets |

Pendant toute la séquence : **keep-alive toutes les 1 ms** (§5). Si une étape échoue plusieurs fois → retour à l'étape 1. Affiche le **numéro d'étape sur les 6 LEDs** : c'est ton principal outil de diagnostic.

⚠️ L'hypothèse « interface 0 / endpoint 1 » marche pour beaucoup de claviers simples, **pas pour tous**. Les claviers composites (multimédia, sans fil) peuvent avoir plusieurs interfaces. Une version robuste lit le descripteur de configuration et y cherche l'interface de classe 3 (HID), sous-classe 1 (boot), protocole 1 (clavier).

---

## 8. Du rapport HID aux caractères

### Le rapport « boot keyboard » (8 octets)

| Octet | Contenu |
|---|---|
| 0 | modificateurs : bit0 Ctrl G, bit1 Maj G, bit2 Alt G, bit3 GUI G (⌘/⊞), bit4 Ctrl D, bit5 Maj D, bit6 **AltGr**, bit7 GUI D |
| 1 | réservé (0) |
| 2–7 | jusqu'à 6 codes de touches enfoncées (0 = case vide ; 0x01 = trop de touches) |

### Détection des appuis (côté matériel, couche 4)
On compare le nouveau rapport au précédent : chaque code **présent maintenant et absent avant** = un appui → un événement `{modificateurs, code}` vers la FIFO (rapport 03). Les relâchements peuvent être ignorés en v1.

**Répétition automatique** (touche maintenue) : rien dans le protocole ne la gère, c'est à l'hôte de la faire. Ça peut se faire dans le moniteur avec `TIMER_MS` (ex. répéter après 500 ms, puis toutes les 33 ms), ou en matériel. À décider plus tard.

### Code HID → caractère : c'est le logiciel qui le fait

Le clavier envoie la **position physique** de la touche (*usage code*), toujours numérotée selon la disposition **QWERTY américaine**. Un clavier AZERTY envoie donc **le même code** pour la touche « A » que le QWERTY pour sa touche « Q ». La traduction se fait dans le **moniteur**, avec une table en mémoire (une pour sans Maj, une pour avec Maj).

| Code HID | Nom (QWERTY US) | **AZERTY** sans Maj | AZERTY avec Maj |
|---|---|---|---|
| 0x04 | a | **q** | Q |
| 0x14 | q | **a** | A |
| 0x1A | w | **z** | Z |
| 0x1D | z | **w** | W |
| 0x33 | ; | **m** | M |
| 0x10 | m | **,** | ? |
| 0x1E…0x27 | 1…0 | **& é " ' ( - è _ ç à** | 1…0 |
| 0x28 | Entrée | CR (0x0D) | |
| 0x29 | Échap | 0x1B | |
| 0x2A | Retour arrière | BS (0x08) | |
| 0x2B | Tab | 0x09 | |
| 0x2C | Espace | 0x20 | |
| 0x4F / 0x50 / 0x51 / 0x52 | → ← ↓ ↑ | codes spéciaux du moniteur | |

Les caractères accentués (é, è, ç, à…) ne sont pas en ASCII. Il faut leur attribuer des codes 0x80–0xFF **et** les dessiner dans la police (rapport 04 §5).

**Méthode fiable pour construire ta table** (sans rien supposer) : la première version du moniteur a un **mode diagnostic** qui affiche le code HID brut de chaque touche en hexadécimal. Tu appuies sur toutes les touches de **ton** clavier et tu remplis la table à partir de ce que tu vois.

---

## 9. Stratégie de débogage (avec ton matériel)

Chez toi tu as un oscilloscope **1 voie**, et de meilleurs appareils à l'IUT. On organise donc le débogage pour que **presque tout se règle en simulation**, et que l'oscilloscope ne serve qu'à confirmer l'électrique.

| Outil | Où | Pour quoi |
|---|---|---|
| **Banc de test avec un « faux clavier »** en Verilog | chez toi | **l'outil principal** : un module de simulation qui joue le rôle du clavier (tire D− à 1, répond ACK/NAK/DATA aux bons moments). Tu testes toute ta pile sans matériel |
| **6 LEDs** | chez toi | numéro d'étape d'énumération, erreurs de CRC, timeouts |
| **Oscilloscope 1 voie** (FNIRSI DSO-510) | chez toi | sonde sur **D−** seule : tu vois la connexion (D− qui monte), le reset (50 ms à 0), les keep-alive (petites impulsions toutes les 1 ms). Pas besoin de 2 voies pour ça. À 1,5 Mbit/s un bit dure 667 ns, ce qui reste visible |
| **GAO** (analyseur logique intégré à Gowin EDA) | chez toi | capture les signaux **internes** du FPGA (état de la machine d'états, octets reçus) sur la vraie carte, sans aucun appareil. Vérifie qu'il est disponible dans ta version Education : c'est le meilleur substitut à un analyseur logique |
| **Oscilloscope 2 ou 4 voies** | à l'IUT | D+ et D− ensemble : vérifier les états J/K/SE0, la forme des fronts. Beaucoup d'oscilloscopes de TP ont un **décodage série** ; certains décodent même l'USB 1.1 |

## 10. Plan de travail USB

1. Couche 1 en simulation : émetteur NRZI + stuffing + SYNC/EOP ; récepteur avec la PLL numérique. Test : boucle émetteur → récepteur.
2. Couche 2 : générateur et analyseur de paquets + CRC. Test : les vecteurs du §6.
3. Couche 3 + « faux clavier » de simulation : transactions SETUP et IN complètes.
4. Couche 4 : séquenceur d'énumération en simulation.
5. **Sur carte** : câblage, détection de connexion (une LED s'allume quand D− monte), reset et keep-alive à l'oscilloscope.
6. Sur carte : énumération, étape par étape, avec les LEDs.
7. Rapports → événements → FIFO → CPU (rapport 03).

---

## 11. Évolutions

- **Full-speed** (12 Mbit/s) : horloge 48 ou 60 MHz (4 à 5 échantillons par bit), J/K inversés, **paquet SOF** (numéro de trame sur 11 bits + CRC5) toutes les 1 ms à la place du keep-alive.
- **LED Verr. Maj** : requête SET_REPORT vers le clavier (registre `KBD_LEDS`).
- **Souris** : même boot protocol, rapport de 3 octets.
- **Pilotage par le CPU** (option B du §4).

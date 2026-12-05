# IM-1 — Rapport 07 : feuille de route

> Les étapes dans l'ordre, chacune avec un **critère de validation clair** : tu ne passes à la suivante que quand la précédente est validée.
> Principe : **toujours avoir quelque chose qui marche**. Chaque phase ajoute un seul bloc nouveau à un système qui fonctionne déjà.

---

## 1. Vue d'ensemble et dépendances

```
  P0 Environnement
   │
   ├──► P1 HDMI maison (TMDS) ──► P2 Mode texte statique ──┐
   │                                                       │
   ├──► P3 CPU en simulation ──────────────────────────────┼──► P4 CPU + vidéo sur carte
   │                                                       │         │
   │                                                       │         ├──► P5 UART debug    
   │                                                       │         │
   └──► P6 USB en simulation ──► P7 USB sur carte ─────────┴─────────┴──► P8 Terminal écho
                                                                               │
                                                                               ▼
                                                                    P9 Moniteur complet ✅
                                                                               │
                                                                               ▼
                                                                    P10 Évolutions
```

Les trois branches (vidéo, CPU, USB) sont **indépendantes** jusqu'à P4/P8. Si tu bloques sur l'USB, tu avances sur le CPU, et inversement.

---

## 2. Structure de dossier proposée pour IM-1

```
IM-1/
├── README.md
├── rapports/            ← ces documents
├── rtl/                 ← le Verilog synthétisable
│   ├── top.v
│   ├── cpu/             alu.v, cpu.v
│   ├── mem/             ram_dp.v, bus.v (décodeur), io_regs.v
│   ├── video/           vga_timing.v, text_gen.v, tmds_encoder.v, tmds_lane.v, hdmi_tx.v
│   └── usb/             usb_phy.v, usb_packet.v, usb_xact.v, usb_kbd_seq.v, kbd_fifo.v
├── sim/                 ← bancs de test (jamais synthétisés)
│   ├── tb_alu.v, tb_cpu.v, tb_tmds.v, tb_text.v, tb_usb.v
│   └── fake_keyboard.v  (modèle de clavier pour la simulation)
├── sw/                  ← programmes assemblés à la main
│   ├── monitor.hex
│   ├── font.hex
│   └── tests/           test_hello.hex, test_boucle.hex, test_appel.hex, test_flags.hex
├── constraints/
│   └── im1.cst
└── 1st_part/            ← ton projet Gowin existant (il référence les fichiers de rtl/)
```

---

## 3. Les phases

### P0 — Environnement (½ séance)
- [x] Installer **Icarus Verilog** et un visualiseur de chronogrammes (GTKWave ou Surfer) sur le Mac.
- [x] Créer l'arborescence ci-dessus.
- [ ] ⚠️ Dans `1st_part/1st_part.gprj`, la puce n'est pas définie (`pn=""`). Régler le projet sur **GW2AR-LV18QN88C8/I7, version C**, comme dans `FPAG-HDMI_Test`.
- [x] **Relire et figer l'ISA** (rapport 01 §11) et la carte mémoire (rapport 03 §8).

**Validé quand** : un « hello world » Verilog (compteur + banc de test) simule et s'affiche en chronogramme. *(30/11/2026 : simulation du compteur OK ✅)*

### P1 — Émetteur HDMI maison (1–2 séances) → rapport 04 §3–4
- [ ] `tmds_encoder.v` + banc de test.
- [ ] `tmds_lane.v` (OSER10 + TLVDS_OBUF) et `hdmi_tx.v` avec les mêmes ports que `DVI_TX_Top`.
- [ ] Dans une copie de `FPAG-HDMI_Test`, remplacer `DVI_TX_Top` par `hdmi_tx`.

**Validé quand** : la **mire de couleurs s'affiche à l'identique** avec ton émetteur. L'IP Gowin chiffrée n'est plus utilisée.

### P2 — Mode texte statique (2 séances) → rapport 04 §5–6
- [ ] Dessiner la police dans `sw/font.hex` (gabarit déjà créé, règles au rapport 04 §5). Au minimum pour cette phase : 0–9, A–Z et quelques signes ; le reste peut venir au fil de l'eau.
- [ ] `text_gen.v` avec une VRAM pré-remplie par `$readmemh` (texte de test + une ligne avec les 16 couleurs).
- [ ] Curseur clignotant.

**Validé quand** : le texte est net, sans décalage d'un pixel, les 16 couleurs sont justes, le curseur clignote.

### P3 — CPU en simulation (3–5 séances) → rapports 01 et 02
- [ ] `alu.v` + `tb_alu.v` (tous les fn, cas limites).
- [ ] `cpu.v` progressivement : LLI/LUI/SW/HALT → ALU/ADDI/Bcc → LW/JAL/JALR.
- [ ] Les 4 programmes de test (rapport 02 §8) + tes propres tests (chaque condition prise **et** non prise).

**Validé quand** : tous les tests affichent OK, **de façon automatique**.

### P4 — CPU + vidéo sur la carte (2 séances) → rapport 03
- [ ] `ram_dp.v`, décodeur d'adresses, registres E/S (au moins `LEDS`), VRAM double port reliée au CPU.
- [ ] LED « HALT », reset propre.
- [ ] Moniteur **M0** (rapport 06 §6) : écrit « IM-1 » à l'écran.
- [ ] Lire le rapport de synthèse : BSRAM bien inférées, **timing à 25,2 MHz respecté**.

**Validé quand** : à la mise sous tension, ton CPU affiche « IM-1 » à l'écran. 🎉 *Premier vrai jalon : un ordinateur qui exécute ton code sur ton architecture.*

### P5 — UART de débogage (1 séance) → confirmé
- [ ] Récepteur/émetteur UART (ex. 115 200 bauds) vers le BL616, registres `UART_*`.
- [ ] Moniteur M1 à M4 testés en tapant dans un terminal série du Mac (le BL616 doit être en mode `choose uart`, son mode par défaut d'après le wiki Sipeed).
- [ ] Le moniteur lit l'UART **et** le clavier USB : une même routine `getc` qui regarde les deux. Ainsi, l'UART reste disponible comme entrée de secours.
- [ ] ⚠️ Broches UART à vérifier sur le schéma Sipeed (un projet tiers indique **69 = TX du FPGA, 70 = RX du FPGA**, non confirmé sur le wiki officiel).

**Validé quand** : ce que tu tapes dans le terminal série du Mac s'affiche sur l'écran HDMI.

### P6 — USB en simulation (4–6 séances) → rapport 05 §5–7
- [ ] Couche 1 (PHY) : boucle émetteur → récepteur.
- [ ] Couche 2 : vecteurs de test du rapport 05 §6.
- [ ] `fake_keyboard.v` + couche 3 (transactions).
- [ ] Couche 4 (séquenceur) jusqu'à la scrutation.

**Validé quand** : en simulation, le faux clavier est énuméré et un appui sur « A » sort de la FIFO.

### P7 — USB sur la carte (2–4 séances, la phase la plus incertaine)
- [x] ~~Vérifier que ton HP 803181-051 est low-speed~~ ✅ fait le 30/11/2026 (1,5 Mb/s) (`lsusb -t` sous Fedora ou Rapport système sur Mac, rapport 05 §1). À faire **dès maintenant**, ça conditionne toute la branche USB. Sinon, trouver un autre clavier filaire basique.
- [ ] Souder le connecteur (2 × 15 kΩ). Vérifier au multimètre l'absence de court-circuit VBUS ↔ D±.
- [ ] Détection de connexion sur une LED → reset et keep-alive visibles à l'oscilloscope 1 voie (sonde sur D−) → énumération, étape par étape, sur les LEDs (et GAO si disponible).
- [ ] Si ça bloque : séance à l'IUT avec un oscilloscope 2 voies sur D+ et D−.

**Validé quand** : les LEDs indiquent « scrutation en cours » et changent quand tu appuies sur une touche.

### P8 — Terminal écho (1–2 séances) → rapport 06 M2–M3
- [ ] FIFO clavier + passage d'horloge (rapport 03 §5) reliés aux registres `KBD_*`.
- [ ] Mode **K** : construire la table AZERTY à partir de **ton** clavier.
- [ ] `getc` + tables → écho.

**Validé quand** : tu tapes au clavier USB et le texte apparaît à l'écran, avec Entrée, Retour arrière et défilement. 🎉 *Deuxième jalon.*

### P9 — Moniteur complet (3–5 séances) → rapport 06 M4–M5
- [ ] `readline`, `parse_hex`, commandes R, W, D, E, G, C, H.

**Validé quand** : tu saisis avec `E 1000` le programme des LEDs du rapport 06 §1, tu le lances avec `G 1000`, et tu reviens au prompt. ✅ **Objectif du projet atteint.**

### P10 — Évolutions (au choix)
| Idée | Rapport concerné |
|---|---|
| Interruptions (clavier, timer) : `EI`/`DI`/`RETI` | 01 §9, 02 |
| ✅ `MUL`/`DIV` (fait, ISA v1.1, 05/12/2026) | 01 §5.4 |
| CPU pipeliné (même ISA, plus rapide) | 02 §1 |
| Contrôle microprogrammé (exercice, cours Haggège) | 02 §7 |
| Défilement matériel | 04 §7 |
| USB full-speed, LED Verr. Maj, souris | 05 §11 |
| Contrôleur SDRAM (8 Mo) | 03 §7 |
| Assembleur Python, puis petit langage (BASIC ?) | 06 §7 |
| **IM-2 en 32 bits** | 01 §9 |
| Sauvegarde/chargement de programmes sur carte microSD | — |

---

## 4. Estimation globale

En additionnant les fourchettes ci-dessus : **environ 18 à 30 séances de travail** jusqu'à P9, en comptant une « séance » comme un après-midi. L'USB (P6 + P7) représente à lui seul environ un tiers du total, et c'est la partie la plus incertaine. C'est pour ça qu'il est en branche parallèle.

---

## 5. Présenter IM-1 à l'IUT

C'est un projet perso, sans date imposée, mais tu veux le présenter. Il y a deux bons moments pour le faire, chacun avec une démo qui marche :

| Jalon | Démo possible | Ce que ça montre |
|---|---|---|
| **Après P4** | à l'allumage, l'écran HDMI affiche « IM-1 » en couleurs, écrit par **ton** CPU | ton ISA, ton CPU multicycle, ton émetteur HDMI : du sur-mesure de bout en bout |
| **Après P8 / P9** | on tape au clavier USB, le texte s'affiche ; on saisit un petit programme en hexa et on le lance | un ordinateur complet conçu par toi |

Pour la présentation, tes rapports sont déjà une bonne base : schéma global (rapport 00 §3), formats d'instructions (01 §4), machine d'états (02 §3), chaîne vidéo (04 §2), couches USB (05 §4). Garde aussi des **captures de chronogrammes** de tes simulations et des photos à chaque jalon. Ça se prépare au fil de l'eau, pas la veille.

---

## 6. Les réflexes qui font gagner du temps

1. **Simuler avant de synthétiser.** Toujours.
2. **Un seul changement à la fois** sur la carte.
3. **Les LEDs sont ton `printf`** : prévois un registre de débogage dans chaque bloc.
4. **Committer dans git à chaque phase validée** (IM-1 est déjà un dépôt relié à GitHub). Si tout casse, tu reviens en arrière.
5. **Noter tes décisions** : quand tu modifies l'ISA ou la carte mémoire, mets à jour le rapport correspondant. Ce sont tes spécifications.

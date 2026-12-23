# Vigie

**Carnet de jam pour macOS** : Vigie écoute ton interface audio en permanence et range chaque prise, piste par piste, sans que tu lâches tes synthés.

Pensée pour jouer en DAWless : pas de projet à créer, pas de piste à préparer. Tu joues, Vigie garde. Tu trieras plus tard.

![Vigie en pleine prise](docs/prise.png)

App native SwiftUI pour macOS 13 (Ventura) et plus récent, sur Apple Silicon comme sur Intel. Elle fonctionne avec n'importe quelle interface Core Audio, de 2 à 128 entrées.

## Télécharger

**[Dernière version](https://github.com/obareau/vigie/releases/latest)** : décompresser le zip, glisser **Vigie.app** dans Applications, puis au premier lancement faire clic droit → **Ouvrir**. macOS demande ensuite l'accès au micro : c'est ce qui permet à Vigie d'entendre ton interface.

## La platine

Vigie se lit de loin, les mains sur les machines :

- **les bobines** tournent pendant une prise et pendant la réécoute, la bande passe de gauche à droite ;
- **les vumètres à aiguille** suivent le son en direct : une aiguille par piste armée s'il y en a une ou deux, la plus forte au-delà, avec son nom ; en réécoute, la gauche et la droite de ce qui sort. Le trait orange est le seuil du mode auto ;
- **l'onde** s'imprime sur la bande, repères compris ;
- **la touche GARDER** montre combien de secondes la mémoire tient, sur sa jauge.

## Trois façons de ne rien perdre

**Enregistrer** (⌘R) : un bouton, et toutes les entrées armées partent en même temps. Le pré-roll (0 à 5 s) ajoute les secondes qui précèdent l'appui : l'attaque de la première note est dans le fichier.

**Mode auto** : comme l'autorec des enregistreurs de poche. Vigie démarre dès qu'un signal passe le seuil, s'arrête après quelques secondes de silence, et repart à la note suivante. Le pré-roll s'applique aussi.

**Garder** (⌘G) : Vigie garde en mémoire les dernières minutes jouées (1 à 10, 3 par défaut), même sans enregistrer. Tu viens de jouer un truc bien sans avoir appuyé sur rien ? GARDER l'écrit sur le disque, en partant de la première note au-dessus du seuil.

## Des noms qu'on retrouve

Chaque prise porte le nom de la session, la date et l'heure, puis la piste :

```
~/Music/Vigie/Jam-du-soir/2026-12-13/
  Jam-du-soir_2026-12-13_18h55m40_T01-02_Synthé-lead.wav
  Jam-du-soir_2026-12-13_18h55m40_T03-04_Pads.wav
  Jam-du-soir_2026-12-13_18h55m40_T05_Boîte-à-rythmes.wav
```

WAV 24 bits à la fréquence de l'interface, un fichier mono par entrée, ou stéréo quand deux entrées sont liées (bouton **ST**). Les pistes se nomment dans la liste des entrées, et le nom suit dans le fichier.

## Le carnet

![Le carnet : prises, repères, notes](docs/carnet.png)

Chaque prise est une cassette : son étiquette est dessinée à partir de son nom, et passe à l'orange pour un favori. Toutes s'empilent par jour, avec leur onde. Une prise s'ouvre au-dessus de la liste, et cliquer sa cassette la joue :

- **réécoute** (⌘P) synchronisée de toutes les pistes, avec muet et solo par piste, sur la sortie de ton choix (menu **ÉCOUTE**) ;
- **onde par piste**, cliquer ou glisser pour se déplacer ;
- **favori**, **note** libre (patch, tonalité, tempo, idée à reprendre…), **corbeille** (vers la corbeille du Mac, jamais d'effacement définitif) ;
- filtres **★** et **SESSION**, recherche dans les notes, **▶ DERNIÈRE** (⌘L) pour réécouter la prise qu'on vient de jouer.

## Disques et sessions

![Les disques, et les sessions à déplacer ou à jeter](docs/disques.png)

Le bouton **DISQUE DE TRAVAIL** de l'en-tête (⌘D, ou **SESSIONS** dans le carnet) ouvre le panneau des disques : ce Mac, les disques branchés, les partages réseau. Chaque disque se remplit du bord vers le centre comme un vrai : en gris ce qu'il contient, en orange tes prises. Dessous, la place libre et le temps d'enregistrement qu'elle représente avec les pistes armées.

**Choisir où l'on travaille** : un clic sur un disque, et les prises suivantes y vont, dans un dossier `Vigie`. **AUTRE DOSSIER…** pour un emplacement précis. Le carnet garde les prises de tous les disques déjà utilisés.

**Un disque débranché** ne coûte pas une jam :

- les prises suivantes vont sur ce Mac, un bandeau le dit, et Vigie revient sur le disque quand il est rebranché ;
- s'il part en pleine prise, ce qui était écrit est réparé à son retour ;
- ses prises restent au carnet, marquées **DÉBRANCHÉ**.

**Déplacer une session** : la glisser sur un disque, ou **DÉPLACER ▾**. La flèche ▸ déplie ses jours, pour n'en déplacer qu'un. Pistes, exports, fiches, notes et compte rendu suivent. Chaque fichier est relu sur le disque d'arrivée et comparé (SHA-256) **avant** que l'original soit retiré. Une prise qui démarre met la copie en pause ; **ARRÊTER** laisse chaque prise entière, d'un côté ou de l'autre. Un fichier du même nom mais différent n'est jamais écrasé.

**Jeter une session** : **CORBEILLE**, après confirmation (nombre de prises, durée, taille, favoris). Tout va dans la corbeille du Finder, jamais d'effacement définitif : la place se libère quand tu la vides. Les fichiers qui ne viennent pas de Vigie restent où ils sont, et la **COPIE** garde ce qu'elle a déjà. Sur un partage réseau sans corbeille, Vigie ne jette rien et le dit.

## Saturation

Une prise saturée ne se rattrape pas : Vigie le dit pendant qu'on joue, en grand, pour qu'on le voie les mains sur les machines.

- **Pendant la prise** : dès qu'une piste écrête (−0,02 dBFS), un bandeau rouge clignote sur l'onde, *SATURE · T03-04 Pads · BAISSE LE GAIN*, et le chrono passe au rouge. Seules les pistes concernées sont nommées.
- **À la fin** : un message résume la prise (pistes et moments saturés).
- **Dans le carnet** : marque **SAT.** sur la ligne ; dans le détail, la crête de chaque piste en dBFS (orange au-dessus de −3), **SAT** en rouge sur celles qui ont saturé, et les moments saturés, regroupés en plages (**⚠ 0:41–0:52**), qui ramènent la réécoute une seconde avant.

La mesure porte sur ce qui est écrit dans les fichiers. Les crêtes et les moments saturés vont aussi dans la fiche `.vigie.json` de la prise. Le petit **CLIP** de chaque entrée reste là pour régler les gains hors prise.

## Repères

**REPÈRE** (⌘E) pose un repère à l'instant présent de la prise : le refrain qui marche, le moment où le filtre s'ouvre. En relecture, il se pose à la position du curseur.

Les repères sont écrits **dans les WAV eux-mêmes** (chunk `cue` + étiquettes `Repère 1`, `Repère 2`…) : Logic, Reaper, Audacity et la plupart des éditeurs les retrouvent à l'import.

## Compte rendu de jam

Pour chaque session et chaque jour, Vigie tient à jour une page **Markdown** à côté des prises :
`<Session>/<jour>/<Session>_<jour>_compte-rendu.md`. Rien à faire : elle se réécrit après chaque prise
et chaque changement (note, favori, repère, corbeille).

On y trouve le résumé de la jam (prises, durée totale, heure de début et de fin, pistes, séance AZA liée,
saturations), les favoris **à reprendre** avec leur note, puis chaque prise : heure, durée, note, repères
(◆1 0:41 · ◆2 2:10), crête de chaque piste, plages saturées et lien vers chaque WAV.

La dernière partie, **Notes de jam**, est à toi : ce que tu y écris est conservé d'une mise à jour à
l'autre. Le bouton **COMPTE RENDU** dans le carnet (un par session du jour) ouvre la page, et la crée
pour une journée d'avant.

AZA (1.17 et plus) affiche un bouton **Compte rendu** dans la fiche de séance et recopie la page dans le
vault Obsidian quand la séance y est écrite.

## À l'abri des plantages

Pendant une prise, Vigie tient un petit journal de ce qu'il est en train d'écrire. Si l'app est tuée, si le Mac redémarre ou s'éteint en pleine prise, les WAV restent sur le disque mais leur en-tête annonce 0 seconde. Au lancement suivant, Vigie les répare (tailles de l'en-tête recalculées sur ce qui a réellement été écrit), remet les repères et ajoute la prise au carnet avec le badge **RÉCUP.**

## Export

![Exporter un passage entre deux repères, en mixage stéréo](docs/export.png)

**EXPORTER** (⇧⌘E) sur une prise ouverte :

- **Mixage stéréo** : niveau (−30 à +12 dB) et panoramique par piste, pistes à cocher (reprend les muets et solos de la réécoute). En **WAV 24 bits** ou en **AAC M4A** (256 kbit/s, pour le téléphone ou un envoi). Un mixage qui saturerait est baissé juste ce qu'il faut (crête à −1 dBFS), et la fenêtre dit de combien ; **NORMALISER** met la crête à −1 dBFS dans tous les cas.
- **Pistes séparées** : chaque piste découpée telle quelle, en WAV 24 bits, pour la reprendre dans un DAW.
- **Passage** : toute la prise, ou d'un repère à un autre (du début ou jusqu'à la fin). Les repères compris dans le passage suivent dans les WAV, recalés sur son début.

Les fichiers vont dans un dossier `Exports/` à côté de la prise, nommés d'après elle : `…_18h55m40_R1-R3_mix.m4a`, `…_18h55m40_R1-R3_T03_Basse.wav`. Rien n'est jamais écrasé, et la prise d'origine n'est jamais modifiée.

## Avec AZA

[AZA](https://github.com/obareau/aza-sessions) est le journal de séances. Les deux apps se répondent par le **nom de prise** :

1. Le menu **AZA** à côté du nom de session liste les séances AZA des 7 derniers jours. En choisir une prend son nom de prise (`MFRSBX_1`, ou son titre s'il n'y en a pas) comme nom de session : **AZA #12** s'affiche, et chaque prise retient le numéro de la séance dans sa fiche.
2. Dans AZA (1.15 et plus), la fiche de la séance affiche ses **Prises Vigie** : heure, durée, pistes, repères, favori, note, avec écoute et Finder ; en 1.17, son **compte rendu de jam**, recopié aussi dans le vault Obsidian.

3. **Glisser** un mixage vers une entrée du **Journal d'AZA** : la poignée **⠿ GLISSER** après un export, ou directement une ligne du carnet (elle donne le dernier mixage de la prise, sinon sa première piste). Le nom d'une piste, dans le détail, se glisse aussi (son WAV). AZA copie le fichier dans ses médias ; ça marche aussi vers le Finder ou un DAW.

![Les prises Vigie dans la fiche de séance d'AZA](docs/aza.png)

Chaque app lit l'autre et n'écrit que chez elle : Vigie lit le fichier d'AZA (même dans iCloud Drive) sans jamais y écrire. Taper un autre nom de session défait le lien. Le menu n'apparaît que si AZA est sur ce Mac.

## Archivage FLAC

Vigie enregistre toujours en WAV (c'est ce qui permet de réparer une prise après un plantage). Les vieilles prises peuvent ensuite passer en **FLAC**, sans perte :

- **ARCHIVER n** dans l'en-tête du carnet : les prises de plus de 30 jours, **hors favoris** ;
- **FLAC** dans le détail d'une prise : celle-là, tout de suite.

Ce qu'on gagne, mesuré sur des prises 24 bits réelles : une piste jouée tombe à environ **63 %** de son WAV, une entrée armée mais muette (le souffle de l'interface) à **30 %**. Sur une jam où toutes les entrées sont armées, on récupère couramment 40 à 50 % du disque.

Chaque FLAC est relu et comparé au WAV **échantillon par échantillon** avant que le WAV parte à la **corbeille du Finder** (jamais d'effacement). Au moindre écart, la prise garde ses WAV. L'archivage s'arrête si une prise commence.

Ableton Live, AZA, le Finder et Vigie (réécoute, ondes, export, glisser) lisent le FLAC. Live le décode dans son cache au premier chargement. Les repères restent dans le carnet et la fiche de la prise (le FLAC n'a pas de bloc « cue ») ; pour retrouver des WAV, EXPORTER en pistes séparées.

## Sauvegarde

**Une fiche à côté de chaque prise.** Avec ses WAV, chaque prise a sa fiche `…_18h55m40.vigie.json` : session, date, pistes, durée, repères, note, favori. Elle est tenue à jour quand tu changes une note ou une étoile. Le dossier des prises se décrit donc tout seul, sans dépendre du carnet de l'app.

**Le carnet se reconstruit depuis le disque.** Au lancement, quand tu changes de dossier et quand un disque revient, Vigie relit les fiches :

- une prise absente du carnet y revient (carnet effacé, nouveau Mac, prises copiées d'ailleurs) ;
- une prise dont le dossier a été déplacé est retrouvée à son nouvel emplacement.

**Une copie sur un second disque.** Choisis un dossier de **COPIE** (SSD externe, clé, NAS) : chaque prise y est copiée dès qu'elle se termine, WAV et fiche, avec les mêmes dossiers `<Session>/<jour>/`.

- Pendant une prise, la copie se met en pause pour laisser le disque à l'enregistrement.
- Disque débranché : l'en-tête affiche **disque absent**, et tout ce qui manque est copié quand il revient. Vigie ne crée jamais le dossier de copie lui-même, pour ne pas écrire par erreur sur le disque interne.
- Un fichier en cours de copie porte l'extension `.partiel` : une copie interrompue ne passe jamais pour complète.
- Rien n'est jamais effacé de la copie : une prise mise à la corbeille dans Vigie y reste.

Si le disque principal lâche, il suffit de choisir le dossier de copie comme dossier des prises : le carnet se reconstruit à partir des fiches.

## Raccourcis

Dans la fenêtre :

| Touche | Action |
|---|---|
| ⌘R | Enregistrer / arrêter |
| ⌘G | Garder les dernières minutes |
| ⌘E | Poser un repère |
| ⇧⌘E | Exporter la prise ouverte |
| ⌘P | Lire / pause la prise ouverte |
| ⌘L | Réécouter la dernière prise |
| ⌘D | Disques et sessions |

Partout, même quand Vigie est en arrière-plan (sans autorisation d'accessibilité) :

| Touche | Action |
|---|---|
| ⌃⌥⌘R | Enregistrer / arrêter |
| ⌃⌥⌘G | Garder |
| ⌃⌥⌘E | Repère |
| ⌃⌥⌘A | Mode auto oui / non |

Vigie vit aussi dans la barre des menus : ◉ en veille, ◉ AUTO en mode auto, ● REC et le temps pendant une prise. Fermer la fenêtre ne coupe pas l'écoute.

## Où sont les choses

| Quoi | Où |
|---|---|
| Les prises | `~/Music/Vigie/<Session>/<jour>/` sur ce Mac, `Vigie/<Session>/<jour>/` sur un autre disque (dossier au choix) |
| Le carnet | `~/Library/Application Support/Vigie/carnet.json` (+ `carnet.bak.json`) |
| Les réglages | `~/Library/Application Support/Vigie/settings.json` |
| Les fiches de prise | à côté des WAV, `<stem>.vigie.json` |
| Les comptes rendus de jam | à côté des WAV, `<Session>_<jour>_compte-rendu.md` |
| La copie | le dossier **COPIE**, même arborescence |
| Le journal de prise | `~/Library/Application Support/Vigie/prise-en-cours.json` |

## Compiler

Il suffit des Command Line Tools, sans Xcode :

```bash
git clone https://github.com/obareau/vigie.git
cd vigie
bash build_app.sh            # → build/Vigie.app (universel arm64 + x86_64)
bash build_app.sh --install  # → ~/Applications/Vigie.app
```

Essais sans interface graphique :

```bash
bash scripts/check_design.sh                        # calculs de la platine et des étiquettes
swift build
.build/debug/Vigie --selftest "XR18" 3              # 3 s sur toutes les entrées, repères relus
.build/debug/Vigie --selftest-auto "XR18" /tmp/v 1,2 # autorec sur des notes injectées
.build/debug/Vigie --selftest-retro "iD4"           # mémoire tampon et GARDER
.build/debug/Vigie --selftest-play fichier.wav "XR18"
.build/debug/Vigie --selftest-export ~/Music/Vigie     # exporte la première prise trouvée
.build/debug/Vigie --selftest-report /tmp/vigie-cr      # compte rendu sur des prises factices
.build/debug/Vigie --selftest-archive a.wav b.wav     # archive ces WAV en FLAC (vérifiés, WAV à la corbeille)
.build/debug/Vigie --selftest-disks /Volumes/A /Volumes/B  # déplacement et corbeille, sur de fausses prises
.build/debug/Vigie --selftest-aza                       # séances AZA que propose le menu
VIGIE_TONE=9 build/Vigie.app/Contents/MacOS/Vigie   # l'app reçoit 9 s de notes toutes les 13 s
VIGIE_TONE=9 VIGIE_TONE_GAIN=1.6 build/Vigie.app/Contents/MacOS/Vigie   # notes trop fortes : alerte de saturation
VIGIE_SUPPORT=/tmp/vigie-demo VIGIE_TONE=9 build/Vigie.app/Contents/MacOS/Vigie   # réglages et carnet à part, notes en temps réel
```

## Sous le capot

L'audio est lu par Core Audio (AUHAL) à la fréquence native de l'interface. Le rappel temps réel est écrit en C : il copie les échantillons dans un tampon circulaire sans verrou et relève les crêtes. Tout le reste (écriture des fichiers, mémoire tampon, seuil, ondes) tourne sur une file à part, toutes les 10 ms.

| Fichier | Rôle |
|---|---|
| `VInputC/vinput.c` | Rappel temps réel, tampon circulaire de 10 s, crêtes |
| `AudioInput.swift`, `Devices.swift` | Ouverture de l'interface, liste des entrées et de leurs noms |
| `Recorder.swift` | Moteur : prises manuelles et auto, pré-roll, repères, écriture WAV (ExtAudioFile) |
| `PreRoll.swift` | Mémoire des dernières minutes, pour le pré-roll et GARDER |
| `Wav.swift` | Lecture des chunks RIFF, réparation, écriture et lecture des repères |
| `Naming.swift` | Noms de fichiers et dossiers |
| `Carnet.swift` | Carnet, sauvegarde JSON, journal de prise et récupération |
| `Export.swift`, `ExportView.swift` | Mixage stéréo, découpe des pistes, fenêtre d'export |
| `Drag.swift` | Glisser prises, pistes et mixages hors de Vigie |
| `AZALink.swift` | Lecture des séances AZA (menu AZA) |
| `Archive.swift` | Archivage FLAC vérifié |
| `Backup.swift` | Fiches de prise, relecture du dossier, copie sur un second disque |
| `Disks.swift`, `StoreDisks.swift`, `DisksView.swift` | Disques présents, disque de travail, panneau dessiné |
| `Mover.swift` | Déplacement vérifié des sessions, mise à la corbeille |
| `Player.swift` | Réécoute multipiste (AVAudioEngine), ondes calculées avec vDSP |
| `Store.swift` | État de l'app, réglages, liens entre moteur et interface |
| `HotKeys.swift`, `MenuBar.swift` | Raccourcis globaux (Carbon) et barre des menus |
| `Deck.swift`, `DeckMath.swift` | La platine : bobines, bande, vumètres, touches |
| `Cassette.swift`, `Motif.swift` | Les cassettes et leur étiquette tramée |
| `RecPanel.swift`, `CarnetView.swift`, `ContentView.swift`, `Theme.swift` | Interface et charte (noir, orange `#F97316`, Menlo) |

## Licence

[MIT](LICENSE) — libre d'usage, de modification et de redistribution.

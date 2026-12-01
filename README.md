<div align="center">

# MacPaint Studio

**Un éditeur d'images simple et natif pour macOS, avec l'ergonomie de Paint sous Windows 11.**

Swift · AppKit · Core Graphics — hors ligne, sans compte, sans télémétrie, sans publicité.

[![CI](https://github.com/aurelson101/macpaintstudio/actions/workflows/ci.yml/badge.svg)](https://github.com/aurelson101/macpaintstudio/actions/workflows/ci.yml)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)
![Universal](https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universel-blue)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange?logo=swift)
[![Dernière version](https://img.shields.io/github/v/release/aurelson101/macpaintstudio?label=version)](https://github.com/aurelson101/macpaintstudio/releases/latest)
![Licence MIT](https://img.shields.io/badge/licence-MIT-green)

[English summary below](#english)

![MacPaint Studio — interface principale](docs/screenshots/main-fr.png)

</div>

## Sommaire

- [Fonctionnalités](#fonctionnalités)
- [Captures d'écran](#captures-décran)
- [Installation](#installation)
- [Versions](#versions)
- [Intelligence artificielle](#intelligence-artificielle)
- [Formats](#formats)
- [Raccourcis](#raccourcis)
- [Sécurité et confidentialité](#sécurité-et-confidentialité)
- [Architecture](#architecture)
- [Développement](#développement)
- [Limites connues](#limites-connues)
- [Licence](#licence)

## Fonctionnalités

**Dessin**

- Crayon au pixel près, 9 pinceaux (calligraphie, aérographe, huile, pastel, marqueur, crayon naturel, aquarelle…), gomme, pot de peinture (tolérance, remplissage global, bords lissés), pipette (y compris n'importe où sur l'écran, ⌥⌘I), loupe.
- 25 formes (lignes, courbes, polygones, flèches, étoiles, bulles, cœur…) modifiables jusqu'à validation, avec contour et remplissage (uni, pointillés, pastel, marqueur, aquarelle).
- Texte avec police, taille, gras, italique, souligné, barré, alignement et fond opaque. **Le dernier texte validé peut être rouvert pour être déplacé ou modifié** (clic avec l'outil Texte, ou double-clic avec la sélection).

**Image et calques**

- Sélection rectangulaire, libre, inversée, transparente ; déplacer, redimensionner, faire pivoter la sélection ; glisser vers une autre app (⌘-glisser).
- Rogner, redimensionner, incliner, rotations exactes à 90° et rotation libre, retourner, inverser les couleurs, taille du canevas par poignées ou par dialogue.
- Calques : visibilité, verrouillage, opacité, renommage, réorganisation par glisser-déposer, fusion, aplatissement.
- Annuler / rétablir avec budget mémoire réglable (deltas compressés, sans copie pour les opérations de calques et de géométrie).

**Interface**

- Ruban façon Paint qui **s'adapte à la largeur de la fenêtre** : les groupes se replient en boutons et s'ouvrent dans un panneau.
- Mode macOS (barre d'outils et palette verticale), règles, grille de pixels, zoom de 12,5 % à 3 200 %, thème clair / sombre.
- Français et anglais, raccourcis personnalisables, mode Ctrl compatible Windows.

**IA, au choix et toujours sur demande**

- Apple Intelligence (sur l'appareil), Ollama, LM Studio, llama.cpp, Mistral, OpenAI, Anthropic Claude, Google Gemini, OpenRouter, Groq, et tout serveur compatible OpenAI.
- Dessin vectoriel (SVG), description d'image avec texte alternatif, génération d'image, remplissage génératif, effacement intelligent ; détection du sujet et suppression d'arrière-plan avec Vision, en local.

## Captures d'écran

| | |
|---|---|
| ![Interface en anglais](docs/screenshots/main-en.png) | ![Ruban replié sur une fenêtre étroite](docs/screenshots/responsive.png) |
| Interface en anglais | Fenêtre étroite : les groupes du ruban se replient et s'ouvrent dans un panneau |
| ![Demande à l'IA](docs/screenshots/ai-prompt.png) | ![Réglages des fournisseurs d'IA](docs/screenshots/ai-settings.png) |
| Demande à l'IA : fournisseur, consigne, suggestions de style | Réglages › IA : fournisseurs locaux et en ligne, clé dans le Trousseau, détection automatique |
| ![Mode macOS](docs/screenshots/macos-mode.png) | ![Dessin d'Apple Intelligence](docs/screenshots/ai-apple-svg.png) |
| Mode macOS avec règles | Résultat réel du modèle Apple sur l'appareil (« un phare au bord de la mer la nuit »), ajouté comme calque. Le modèle local reste simple. |

## Installation

### Télécharger

1. Ouvrez la [dernière version](https://github.com/aurelson101/macpaintstudio/releases/latest) et téléchargez `MacPaintStudio-X.Y.Z-macOS-universal.dmg` (Apple Silicon et Intel, macOS 13 ou ultérieur).
2. Ouvrez le DMG et glissez **MacPaint Studio** dans le dossier Applications.
3. Lancez l’application depuis Applications. Si macOS bloque le premier lancement de cette version signée ad hoc, consultez les [instructions d’Apple](https://support.apple.com/fr-fr/102445).

L'empreinte SHA-256 du fichier figure sur la page de chaque version.

### Compiler soi-même

Prérequis : macOS 13 ou ultérieur, sur Apple Silicon ou Intel, et Xcode **ou** seulement les Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/aurelson101/macpaintstudio.git
cd macpaintstudio
scripts/build_app.sh               # dist/MacPaint Studio.app, universel (arm64 + x86_64)
open "dist/MacPaint Studio.app"
```

- `ARCHS=arm64 scripts/build_app.sh` compile une seule architecture (plus rapide).
- Pour une distribution publique : signer avec un certificat Developer ID puis notariser (`xcrun notarytool`).

## Versions

Chaque version est publiée dans les [Releases](https://github.com/aurelson101/macpaintstudio/releases) avec l'application compilée et ses notes. La numérotation suit [SemVer](https://semver.org/lang/fr/) :

| Changement | Exemple |
|---|---|
| Corrections uniquement | 1.0.0 → 1.0.1 |
| Nouvelles fonctionnalités, compatibles | 1.0.0 → 1.1.0 |
| Changement incompatible (par exemple le format des projets `.mpaint`) | 1.0.0 → 2.0.0 |

Le numéro de version est défini à un seul endroit, `Sources/PaintCore/AppIdentity.swift`. Pour publier une version (mainteneur) :

```sh
scripts/release.sh 1.1.0 notes.md
```

Le script met à jour le numéro, lance les tests, compile l'app universelle, crée le DMG et son empreinte SHA-256, ajoute le tag `v1.1.0`, pousse sur GitHub et publie la version. Il refuse de continuer si des modifications ne sont pas validées, si le tag existe déjà ou si un test échoue.

## Intelligence artificielle

Menu **IA** ou bouton **IA** du ruban. Rien n'est envoyé sans une action de votre part.

| Fournisseur | Où | Dessin SVG / texte | Décrire une image | Générer une image | Remplissage génératif |
|---|---|---|---|---|---|
| Apple Intelligence | sur le Mac | ✓ (macOS 26+) | ✓ approximatif (Vision + modèle local) | Image Playground si l'appareil le permet | — |
| Ollama | local | ✓ | ✓ avec un modèle vision (gemma3, llava, qwen2.5-vl…) | — | — |
| LM Studio, llama.cpp | local | ✓ | selon le modèle | — | — |
| Mistral, Gemini, OpenRouter, Groq | en ligne (API compatible OpenAI) | ✓ | selon le modèle | — | — |
| OpenAI | en ligne | ✓ | ✓ | ✓ (gpt-image-1) | ✓ |
| Anthropic Claude | en ligne | ✓ | ✓ | — | — |

**Réglages › IA** : voyant d'état par fournisseur (vert = prêt, orange = clé ou modèle manquant), adresse et modèle (liste chargée depuis le serveur), clé d'API enregistrée dans le Trousseau, bouton **Détecter** pour trouver Ollama, LM Studio ou llama.cpp lancés sur le Mac, bouton **+** pour ajouter un serveur personnalisé (vLLM, LocalAI, Jan, Ollama sur une autre machine…), fournisseur par défaut pour chaque action.

Un consentement est demandé avant le premier envoi d'une image à un service en ligne. Les fournisseurs locaux ne font jamais sortir l'image du Mac ou du réseau local. Chaque résultat est ajouté comme un calque ou une modification annulable (⌘Z), et une opération en cours s'annule avec ⌘.

## Formats

- **Lecture** : tout ce que macOS sait décoder (PNG, JPEG, BMP, GIF, TIFF, HEIC/HEIF, WebP, ICO…), PDF (première page) et SVG (nettoyé avant affichage).
- **Écriture** : PNG, JPEG, BMP, GIF, TIFF, HEIC, ICO, PDF… La liste est établie au lancement selon ce que le système sait réellement encoder : un format absent n'est jamais proposé.
- **Projet** `.mpaint` : conserve les calques et leurs propriétés ([description du format](docs/PROJECT_FORMAT.md)).
- **Animations** : importer un GIF, APNG ou TIFF multipage en calques (une image par calque) et exporter les calques en GIF animé.

## Raccourcis

Standards macOS (⌘N, ⌘O, ⌘S, ⇧⌘S, ⌘Z, ⇧⌘Z, ⌘C/X/V, ⌘A, ⌘P, ⌘+, ⌘−, ⌘0), Échap, Suppr, Espace pour déplacer la vue, X pour échanger les couleurs. Les touches simples des outils se personnalisent dans Réglages › Raccourcis. Un mode optionnel accepte Ctrl+Z, Ctrl+Y, Ctrl+C… comme sous Windows.

## Sécurité et confidentialité

- Aucune télémétrie, aucune publicité, aucun compte ; rien n'est transmis sans action explicite.
- Fichiers non fiables (images, PDF, SVG, projets, GIF animés, presse-papiers) : tailles bornées (32 768 px de côté, 256 mégapixels, 2 Gio cumulés pour une animation), valeurs numériques vérifiées, SVG débarrassé des scripts, gestionnaires d'événements, entités et références externes, y compris sous des préfixes d'espace de noms.
- Réseau IA : HTTPS obligatoire vers Internet (HTTP accepté seulement vers ce Mac ou le réseau local), redirections vers un autre serveur refusées, réponses limitées à 64 Mo, sessions éphémères sans cookies ni cache.
- Clés d'API uniquement dans le Trousseau macOS, jamais dans les préférences ni dans les documents.

Pour signaler une faille, ouvrez une issue sans détails exploitables et demandez un canal privé.

## Architecture

```text
Sources/PaintCore/          moteur sans interface (testé)
  Raster/                   calque bitmap RGBA8 prémultiplié
  Document/                 pile de calques, composition, DPI, espace colorimétrique
  History/                  annuler / rétablir avec budget mémoire
  Fill/ Brushes/ Shapes/    remplissage, pinceaux, 25 formes
  Selection/ Transform/     sélections, rotations, redimensionnement, inclinaison
  IO/                       import / export, projet .mpaint, SVG, animations
Sources/MacPaintStudio/     application AppKit
  Document/                 NSDocument (enregistrement atomique, récupération, impression)
  Canvas/                   zone de dessin et outils
  UI/ Window/               ruban, options, calques, barre d'état, dialogues
  AI/                       fournisseurs d'IA, Trousseau, dialogues
  Smart/                    Vision (sujet, arrière-plan), toujours local
  App/                      menus, réglages, raccourcis
```

Le nom de l'application se modifie à un seul endroit : `Sources/PaintCore/AppIdentity.swift`.

## Développement

```sh
swift test                          # tests unitaires du moteur (swift-testing)
QA=1 ARCHS=arm64 scripts/build_app.sh
MPS_SNAPSHOT=/tmp/x.png MPS_SCRIPT="tool brush;drag 10,10 200,50" \
  "dist/MacPaint Studio.app/Contents/MacOS/MacPaintStudio"
```

Les builds `QA=1` contiennent un outil qui rejoue des interactions réelles, enregistre une capture de la fenêtre et quitte (c'est ainsi que les captures de ce README ont été produites). Cet outil n'est jamais compilé dans une version normale.

Les contributions sont bienvenues : ouvrez une issue pour discuter d'un changement important, et vérifiez que `swift test` passe avant une pull request.

## Limites connues

- Le remplissage génératif et l'effacement intelligent passent uniquement par OpenAI (aucun modèle local d'inpainting pour l'instant).
- Les outils dessinent en sRGB, même dans un document Display P3.
- Seul le dernier texte validé peut être rouvert ; le texte n'est pas conservé comme objet modifiable dans le projet.
- Sur les très gros documents, rogner ou redimensionner reste lent (l'historique compresse alors l'image pour préserver la mémoire).

## Licence

[MIT](LICENSE). Code et icône originaux ; aucune ressource de Microsoft ou d'Apple n'est incluse. Projet indépendant, non affilié à Microsoft ni à Apple.

---

<a id="english"></a>

## English

**MacPaint Studio** is a native macOS image editor (Swift, AppKit, Core Graphics) with the familiar layout of Paint on Windows 11. It works offline, needs no account and has no telemetry or ads.

- Pencil, 9 brushes, eraser, fill bucket, colour picker (including anywhere on screen), 25 editable shapes, text whose last instance can be reopened to move or edit it.
- Selections (rectangle, free-form, inverted, transparent) with move / resize / rotate, crop, resize, skew, rotations, layers with opacity, locking and merging, memory-bounded undo.
- A ribbon that adapts to the window width, an optional macOS-style mode, French and English UI.
- Optional AI, always on demand: Apple Intelligence (on device), Ollama, LM Studio, llama.cpp, Mistral, OpenAI, Anthropic Claude, Gemini, OpenRouter, Groq or any OpenAI-compatible server. API keys stay in the macOS Keychain, consent is asked before an image is sent online, and HTTPS is required for Internet servers.

**Download**: open the universal DMG from the [latest release](https://github.com/aurelson101/macpaintstudio/releases/latest) and drag the app into Applications (macOS 13+). If macOS blocks the first launch of this ad-hoc signed build, see [Apple’s instructions](https://support.apple.com/en-us/102445).

**Build**: macOS 13+, Xcode or Command Line Tools, then `scripts/build_app.sh` and `open "dist/MacPaint Studio.app"`. Tests: `swift test`.

**Releases** follow SemVer and are published with `scripts/release.sh X.Y.Z notes.md` (tests, universal build, DMG + SHA-256, tag, GitHub release).

Licensed under the [MIT License](LICENSE). Independent project, not affiliated with Microsoft or Apple.

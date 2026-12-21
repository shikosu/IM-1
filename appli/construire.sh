#!/bin/sh
# Construit « IM-1 Convert.app » dans appli/build/. Usage : sh appli/construire.sh [--ouvrir]
# L'appli utilise les outils Python de CE dossier IM-1 (chemin écrit dans son Info.plist) : relance ce script si tu le déplaces.
set -e
cd "$(dirname "$0")"
PROJET=$(cd .. && pwd)
"$PROJET/.venv/bin/python" -c 'import numpy, PIL' || { echo "ECHEC : numpy ou Pillow manque dans le .venv (voir README)"; exit 1; }
command -v ffmpeg > /dev/null || echo "attention : ffmpeg introuvable, les vidéos ne marcheront pas (brew install ffmpeg)"

swift build -c release --product IM1Convert
[ -f ressources/Icone.icns ] || swift ressources/icone.swift ressources/Icone.icns

APP="build/IM-1 Convert.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/IM1Convert" "$APP/Contents/MacOS/"
cp ressources/Icone.icns "$APP/Contents/Resources/"
P="$APP/Contents/Info.plist"
plutil -create xml1 "$P"
ajoute() { plutil -insert "$1" -string "$2" "$P"; }
ajoute CFBundleIdentifier fr.im1.convert
ajoute CFBundleName "IM-1 Convert"
ajoute CFBundleExecutable IM1Convert
ajoute CFBundlePackageType APPL
ajoute CFBundleShortVersionString 1.0
ajoute CFBundleVersion 1
ajoute CFBundleIconFile Icone
ajoute CFBundleDevelopmentRegion fr
ajoute LSMinimumSystemVersion 14.0
ajoute NSDocumentsFolderUsageDescription "IM-1 Convert utilise les outils du dossier IM-1 et y enregistre les fichiers convertis."
ajoute NSRemovableVolumesUsageDescription "IM-1 Convert copie les fichiers convertis sur la carte SD de l'IM-1."
ajoute IM1Dossier "$PROJET"
# « Ouvrir avec » et dépôt sur l'icône du Dock, sans jamais devenir l'appli par défaut de ces fichiers
plutil -insert CFBundleDocumentTypes -json '[{"CFBundleTypeName": "Fichier à convertir", "CFBundleTypeRole": "Viewer", "LSHandlerRank": "Alternate",
  "LSItemContentTypes": ["public.movie", "public.image", "public.assembly-source"]}]' "$P"
codesign --force --sign - "$APP" 2> /dev/null
echo "OK : appli/$APP"
[ "$1" = "--ouvrir" ] && open "$APP" || true

#!/bin/sh
# Synthese Gowin en ligne de commande (sans ouvrir l'IDE), rapport 16 §13.1.
# Usage : sh gfx/gw_build.sh <script.tcl> [dossier de travail]
# Sans DYLD_*, gw_sh s'arrete sur « Library not loaded: @rpath/libGWTE.dylib ».
G=/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA/IDE
L=$G/lib
[ -x "$G/bin/gw_sh" ] || { echo "gw_sh introuvable ($G/bin/gw_sh)"; exit 2; }
TCL=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
DIR=${2:-$(dirname "$TCL")}
cd "$DIR" || exit 2
DYLD_FRAMEWORK_PATH=$L DYLD_LIBRARY_PATH=$L "$G/bin/gw_sh" "$TCL"

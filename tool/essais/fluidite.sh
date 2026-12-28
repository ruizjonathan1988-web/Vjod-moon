#!/usr/bin/env bash
# Mesure la fluidité de VJOD déjà construit pour Linux : fluidite.sh dossier-de-l-appli dossier-de-sortie
# Mode d'emploi et construction : LISEZMOI.md. Deux lancements : le premier
# connecte le compte inventé, le second est mesuré, comme chez quelqu'un qui
# rouvre VJOD.
set -eu
appli=$(realpath "$1"); mkdir -p "$2"; sortie=$(realpath "$2")
ici=$(cd "$(dirname "$0")" && pwd)
export ESSAI_SORTIE=$sortie ESSAI_LONG=1
# Un profil à part : le VJOD de cette machine n'est ni lu ni modifié.
# Avec ESSAI_PROFIL=dossier, il est gardé, et la connexion n'est pas refaite.
maison=${ESSAI_PROFIL:-$(mktemp -d)}
mkdir -p "$maison/config" "$maison/Documents"
echo 'XDG_DOCUMENTS_DIR="$HOME/Documents"' > "$maison/config/user-dirs.dirs"
# Chercher une police absente coûte très cher sous Linux (80 ms à l'ouverture
# de l'Accueil), et presque rien sur Android : une seule police système, pour
# ne pas mesurer Linux.
mkdir -p "$maison/polices"
cp "$ici/../../assets/fonts/NotoSans-Regular.ttf" "$maison/polices/"
cat > "$maison/polices.conf" <<XML
<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "fonts.dtd">
<fontconfig><dir>$maison/polices</dir><cachedir>$maison/polices/cache</cachedir></fontconfig>
XML
trap 'kill $(jobs -p) 2>/dev/null || true; [ -n "${ESSAI_PROFIL:-}" ] || rm -rf "$maison"' EXIT
node "$ici/serveur.js" > "$sortie/serveur.log" 2>&1 &
sleep 1
lance() {
  rm -f "$sortie/mesures.json"
  # L'écran a la taille d'une télé : 1920 sur 1080. Le trousseau garde le
  # compte d'un lancement à l'autre. Rien ne sort de la machine.
  env -u HTTPS_PROXY -u https_proxy -u HTTP_PROXY -u http_proxy \
    HOME="$maison" XDG_DATA_HOME="$maison/data" XDG_CONFIG_HOME="$maison/config" XDG_CACHE_HOME="$maison/cache" \
    FONTCONFIG_FILE="$maison/polices.conf" LIBGL_ALWAYS_SOFTWARE=1 LANG=fr_FR.UTF-8 LANGUAGE=fr \
    dbus-run-session -- bash -c 'echo essai | gnome-keyring-daemon --unlock --components=secrets > /dev/null; exec xvfb-run -a -s "-screen 0 1920x1080x24" "$0"' "$appli/moonfin" > "$sortie/appli-$1.log" 2>&1 &
  local pid=$!
  for _ in $(seq 150); do
    [ -f "$sortie/mesures.json" ] && break
    kill -0 $pid 2>/dev/null || { echo "L'appli s'est arrêtée toute seule."; tail -20 "$sortie/appli-$1.log"; exit 1; }
    sleep 1
  done
  [ -f "$sortie/mesures.json" ] || { echo "Aucune mesure après 150 s."; tail -20 "$sortie/appli-$1.log"; exit 1; }
  sleep 1
  pkill -f "^$appli/moonfin" || true
  wait $pid 2>/dev/null || true
}
[ -f "$maison/connecte" ] || { lance connexion; touch "$maison/connecte"; }
lance mesure
node - "$sortie/mesures.json" <<'JS'
const m = JSON.parse(require('fs').readFileSync(process.argv[2]));
if (m.erreur) { console.error(m.erreur); process.exitCode = 1; }
console.table(m.etapes.map(({ pires, ...e }) => e));
JS

#!/usr/bin/env bash
# VJOD : tire d'un APK qui marche partout un APK pour un seul processeur, sans
# reconstruire l'appli (même code, mêmes images, même signature).
#
#   tool/apk_par_appareil.sh complet.apk petit.apk arm64-v8a
#   tool/apk_par_appareil.sh --verifie fichier.apk arm64-v8a armeabi-v7a
#
# Un APK où il manque un moteur s'installe puis plante : tout écart arrête la
# publication. Clé : android/app/release.keystore et android/keystore.properties.
set -euo pipefail

outils=${ANDROID_BUILD_TOOLS:-$(ls -d "${ANDROID_HOME:?ANDROID_HOME manque}"/build-tools/* | sort -V | tail -1)}

# Les processeurs présents dans l'APK, et les trois fichiers sans lesquels
# l'appli ne démarre pas ou ne lit rien.
verifie() {
  local apk=$1; shift
  local contenu voulus presents abi f
  contenu=$(unzip -Z1 "$apk")
  voulus=$(printf '%s\n' "$@" | sort)
  presents=$(sed -n 's#^lib/\([^/]*\)/.*#\1#p' <<< "$contenu" | sort -u)
  if [ "$presents" != "$voulus" ]; then
    echo "::error::$apk contient « $(xargs <<< "$presents") » au lieu de « $(xargs <<< "$voulus") »"
    return 1
  fi
  for abi in "$@"; do
    for f in libapp.so libflutter.so libmpv.so; do
      if ! grep -qxF "lib/$abi/$f" <<< "$contenu"; then
        echo "::error::$apk : lib/$abi/$f manque"
        return 1
      fi
    done
  done
  "$outils/zipalign" -c -p 4 "$apk" || { echo "::error::$apk : fichiers mal alignés"; return 1; }
  "$outils/apksigner" verify "$apk" || { echo "::error::$apk : signature refusée"; return 1; }
  echo "$apk : $(xargs <<< "$presents"), $(($(stat -c %s "$apk") / 1000000)) Mo"
}

if [ "$1" = --verifie ]; then
  shift
  verifie "$@"
  exit
fi

complet=$1 petit=$2 abi=$3
reglage() { sed -n "s/^$1=//p" android/keystore.properties | tr -d '\r'; }
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT

cp "$complet" "$temp/a.apk"
autres=$(unzip -Z1 "$complet" | grep '^lib/' | grep -v "^lib/$abi/" || true)
if [ -n "$autres" ]; then zip -q -d "$temp/a.apk" -@ <<< "$autres"; fi
"$outils/zipalign" -p 4 "$temp/a.apk" "$temp/b.apk"
MDP_MAGASIN=$(reglage storePassword) MDP_CLE=$(reglage keyPassword) \
  "$outils/apksigner" sign --ks android/app/release.keystore \
  --ks-type "$(reglage storeType)" --ks-key-alias "$(reglage keyAlias)" \
  --ks-pass env:MDP_MAGASIN --key-pass env:MDP_CLE --out "$petit" "$temp/b.apk"
rm -f "$petit.idsig"

verifie "$petit" "$abi"
# Android refuse une mise à jour signée par une autre clé.
cle() { "$outils/apksigner" verify --print-certs "$1" | grep 'SHA-256' | sed 's/.*: //' | sort -u; }
if [ "$(cle "$complet")" != "$(cle "$petit")" ]; then
  echo "::error::$petit n'est pas signé comme $complet"
  exit 1
fi

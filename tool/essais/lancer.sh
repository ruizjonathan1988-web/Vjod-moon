#!/usr/bin/env bash
# Lance les essais sur l'appareil simulé déjà démarré : lancer.sh
set -u
export ESSAI_SORTIE=$PWD/essai-sortie
mkdir -p "$ESSAI_SORTIE"
# Un appareil bloqué ne doit pas bloquer l'essai.
adb() { timeout 120 "$(type -P adb)" "$@"; }
node tool/essais/serveur.js > "$ESSAI_SORTIE/serveur.log" 2>&1 &
serveur=$!
adb reverse tcp:8200 tcp:8200
adb shell settings put global window_animation_scale 0
adb shell settings put system accelerometer_rotation 0
# La construction laisse ses serveurs Java en mémoire : sans eux, la machine
# de GitHub a la place de faire tourner l'appareil.
pkill -f 'GradleDaemon|KotlinCompileDaemon' || true
apk=$(ls build/app/outputs/flutter-apk/*-debug.apk | head -1)
aapt=$(ls "$ANDROID_HOME"/build-tools/*/aapt | tail -1)
appli=$("$aapt" dump badging "$apk" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")
adb install -g "$apk" || exit 1
# Les textes attendus sont en français.
adb shell cmd locale set-app-locales "$appli" --locales fr-FR
adb logcat -c
"$(type -P adb)" logcat > "$ESSAI_SORTIE/appareil.log" 2>&1 &
suivi=$!
# Sans Impeller : le téléphone simulé n'a pas de vraie carte graphique et s'y
# fige avant la première image.
entree=$(adb shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$appli" | tail -1 | tr -d '\r')
adb shell am start -n "$entree" --ez enable-impeller false
# L'appli rend son verdict au faux serveur, qui l'écrit dans rapport.txt.
vues=0; fige=0; morte=0
for _ in $(seq 300); do
  [ -f "$ESSAI_SORTIE/rapport.txt" ] && break
  # Appli morte, ou plus une photo depuis quatre minutes : inutile d'attendre.
  adb shell pidof "$appli" > /dev/null && morte=0 || morte=$((morte + 1))
  n=$(find "$ESSAI_SORTIE" -name '*.png' | wc -l)
  [ "$n" -gt "$vues" ] && { vues=$n; fige=0; echo "$(date +%T) $n photos"; } || fige=$((fige + 1))
  [ "$morte" -ge 3 ] && { echo "L'appli s'est arrêtée toute seule."; break; }
  [ "$fige" -ge $((vues > 0 ? 48 : 24)) ] && { echo "L'essai n'avance plus."; adb exec-out screencap -p > "$ESSAI_SORTIE/arret.png"; break; }
  sleep 5
done
fin=1
grep -q '^Aucun défaut' "$ESSAI_SORTIE/rapport.txt" 2>/dev/null && fin=0
kill $serveur $suivi
tail -5 "$ESSAI_SORTIE/serveur.log"
cat "$ESSAI_SORTIE/rapport.txt" 2>/dev/null || grep -a "flutter\|MoonfinRenderer\|AndroidRuntime\|FATAL\|lowmemorykiller\|has died\|ANR in" "$ESSAI_SORTIE/appareil.log" | tail -80
exit $fin

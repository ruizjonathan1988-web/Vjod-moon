#!/usr/bin/env bash
# Lance les essais sur l'appareil simulé déjà démarré : lancer.sh
set -u
export ESSAI_SORTIE=$PWD/essai-sortie
mkdir -p "$ESSAI_SORTIE"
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
adb shell monkey -p "$appli" -c android.intent.category.LAUNCHER \
  -c android.intent.category.LEANBACK_LAUNCHER 1 > /dev/null
# L'appli rend son verdict au faux serveur, qui l'écrit dans rapport.txt.
for _ in $(seq 300); do
  [ -f "$ESSAI_SORTIE/rapport.txt" ] && break
  sleep 5
done
fin=1
grep -q '^Aucun défaut' "$ESSAI_SORTIE/rapport.txt" 2>/dev/null && fin=0
adb logcat -d -t 6000 > "$ESSAI_SORTIE/appareil.log" 2>&1
kill $serveur
cat "$ESSAI_SORTIE/rapport.txt" 2>/dev/null || grep -a "flutter\|AndroidRuntime" "$ESSAI_SORTIE/appareil.log" | tail -80
exit $fin

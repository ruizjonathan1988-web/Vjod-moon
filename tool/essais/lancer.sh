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
timeout 2100 flutter drive -d emulator-5554 --driver=test_driver/essais.dart \
  --use-application-binary="$(ls build/app/outputs/flutter-apk/*-debug.apk | head -1)" \
  > "$ESSAI_SORTIE/essai.log" 2>&1
fin=$?
adb logcat -d -t 3000 > "$ESSAI_SORTIE/appareil.log" 2>&1
kill $serveur
cat "$ESSAI_SORTIE/rapport.txt" 2>/dev/null || tail -80 "$ESSAI_SORTIE/essai.log"
exit $fin

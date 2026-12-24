#!/usr/bin/env bash
# Lance les essais sur l'appareil simulé déjà démarré : lancer.sh tele|fold
set -u
quoi=$1
export ESSAI_SORTIE=$PWD/essai-sortie
mkdir -p "$ESSAI_SORTIE"
node tool/essais/serveur.js > "$ESSAI_SORTIE/serveur.log" 2>&1 &
serveur=$!
adb reverse tcp:8200 tcp:8200
adb shell settings put global window_animation_scale 0
adb shell settings put system accelerometer_rotation 0
options=(--dart-define=VJOD_SERVEUR=http://localhost:8200)
if [ "$quoi" = tele ]; then
  options+=(--flavor androidTv --dart-define=MOONFIN_FORCE_TV=true)
else
  options+=(--flavor mobile-beta)
fi
flutter test integration_test/essais/essais_test.dart -d emulator-5554 "${options[@]}" > "$ESSAI_SORTIE/essai.log" 2>&1
fin=$?
adb logcat -d -t 3000 > "$ESSAI_SORTIE/appareil.log" 2>&1
kill $serveur
cat "$ESSAI_SORTIE/rapport.txt" 2>/dev/null || tail -60 "$ESSAI_SORTIE/essai.log"
exit $fin

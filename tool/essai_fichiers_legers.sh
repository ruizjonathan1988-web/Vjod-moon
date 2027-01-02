#!/usr/bin/env bash
# Essai seulement : la version publiée, puis le fichier complet, puis le petit,
# installés l'un sur l'autre. VJOD doit s'ouvrir et garder ses données.
adb root >/dev/null; sleep 5; adb wait-for-device
echo "RESULTAT processeurs : $(adb shell getprop ro.product.cpu.abilist)"
ouvre() {
  local quoi=$1 pkg=$2
  adb shell am force-stop com.google.android.permissioncontroller; adb shell input keyevent HOME; adb logcat -c
  echo "RESULTAT ouverture $quoi : $(adb shell am start -S -W -f 0x10008000 -n "$pkg/org.moonfin.androidtv.MainActivity" | tr -d "\r" | xargs)"
  sleep 60
  local pid=$(adb shell pidof "$pkg" | tr -d '\r')
  echo "RESULTAT $quoi : pid=${pid:-MORT} abi=$(adb shell dumpsys package "$pkg" | sed -n 's/.*primaryCpuAbi=//p' | head -1 | tr -d '\r') installé=$(adb shell dumpsys package "$pkg" | sed -n 's/.*firstInstallTime=//p' | head -1 | tr -d '\r') fichiers=$(adb shell "du -sk /data/app/*/$pkg-*" | cut -f1 | xargs)Ko temoin=$(adb shell cat "/data/data/$pkg/files/temoin" 2>&1 | tr -d '\r') plantages=$(adb logcat -d | grep -cE "FATAL EXCEPTION|Fatal signal")"
  adb logcat -d | grep -E "FATAL EXCEPTION|Fatal signal|UnsatisfiedLink|dlopen failed" -A6 | head -14 | sed 's/^/JOURNAL /'
  adb exec-out screencap -p > ecran.png && convert ecran.png -resize 360x -quality 45 ecran.jpg && echo "PHOTO $quoi $(base64 -w0 ecran.jpg)"
  adb shell am force-stop "$pkg"
}
essai() {
  local nom=$1 pkg=$2 cat=$3
  adb install -r -g "publie/$nom.apk" | sed "s/^/RESULTAT $nom publié : /"
  ouvre "$nom-publie" "$pkg" "$cat"
  adb shell "mkdir -p /data/data/$pkg/files && echo garde > /data/data/$pkg/files/temoin"
  adb install -r -g "neuf/moonfin-${nom#moonfin-}/$nom.apk" | sed "s/^/RESULTAT $nom complet : /"
  ouvre "$nom-complet" "$pkg" "$cat"
  cp "neuf/moonfin-${nom#moonfin-}/$nom-arm64.maj" petit.apk
  adb install -r -g petit.apk | sed "s/^/RESULTAT $nom petit : /"
  ouvre "$nom-petit" "$pkg" "$cat"
}
B=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
id() { "$B/aapt2" dump packagename "$1"; }
essai moonfin-tv "$(id publie/moonfin-tv.apk)" android.intent.category.LEANBACK_LAUNCHER
essai moonfin-fold "$(id publie/moonfin-fold.apk)" android.intent.category.LAUNCHER

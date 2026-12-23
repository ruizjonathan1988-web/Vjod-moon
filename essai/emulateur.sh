#!/usr/bin/env bash
# Prépare l'émulateur de l'API demandée, puis lance pilote.py.
set -uo pipefail
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules > /dev/null
sudo udevadm control --reload-rules
sudo udevadm trigger --name-match=kvm
python3 -m pip install -q --break-system-packages pillow 2>&1 | tail -1
export ANDROID_AVD_HOME="$HOME/.android/avd"
mkdir -p "$ANDROID_AVD_HOME"
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
yes | sdkmanager --licenses > /dev/null 2>&1
image=''
for target in default google_apis; do
  if sdkmanager "emulator" "platform-tools" "system-images;android-$API;$target;x86_64" > sdk.txt 2>&1; then
    image="system-images;android-$API;$target;x86_64"
    break
  fi
done
[ -n "$image" ] || { tail -20 sdk.txt; exit 1; }
echo "image $image"
echo no | avdmanager create avd -n essai -k "$image" -d pixel_5 --force > avd.txt 2>&1 || { cat avd.txt; exit 1; }
emulator -avd essai -no-window -gpu swiftshader_indirect -noaudio -no-boot-anim -no-snapshot \
  -memory 4096 -cores 4 -partition-size 6000 > emulateur.txt 2>&1 &
adb wait-for-device
for _ in $(seq 1 150); do
  [ "$(adb shell getprop sys.boot_completed 2> /dev/null | tr -d '\r')" = 1 ] && break
  sleep 2
done
adb shell getprop ro.build.version.release
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 0
adb shell input keyevent 82
adb shell svc power stayon true
python3 essai/pilote.py "$PWD/apks"

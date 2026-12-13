#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
name="${1:-Swapper}"
sdk="${ANDROID_HOME:-}"
if [[ -f local.properties ]]; then
    sdk="$(sed -n 's/^sdk.dir=//p' local.properties)"
fi
if [[ -z "$sdk" || ! -x "$sdk/platform-tools/adb" || ! -x "$sdk/emulator/emulator" ]]; then
    echo "Set the SDK path in Android Studio and install Emulator and Platform Tools." >&2
    exit 1
fi
export ANDROID_HOME="$sdk" ANDROID_SDK_ROOT="$sdk"
if [[ "$name" == Swapper && -f .local/avd/Swapper.ini ]]; then
    export ANDROID_AVD_HOME="$PWD/.local/avd"
fi
if [[ -f .gradle/config.properties ]]; then
    jdk="$(sed -n 's/^java.home=//p' .gradle/config.properties)"
    if [[ -x "$jdk/bin/java" ]]; then export JAVA_HOME="$jdk"; fi
fi
adb="$sdk/platform-tools/adb"
emulator="$sdk/emulator/emulator"
if ! "$emulator" -list-avds | grep -Fxq -- "$name"; then
    echo "Create '$name' in Android Studio Device Manager or pass an existing AVD name." >&2
    exit 1
fi
./gradlew :app:assembleDebug
serial=emulator-5564
if ! "$adb" devices | grep -q "^$serial[[:space:]]"; then
    mkdir -p build
    nohup "$emulator" -avd "$name" -port 5564 -no-snapshot -no-boot-anim -no-metrics \
        >build/emulator.log 2>&1 </dev/null &
fi
for ((i=0; i<120; i++)); do
    if [[ "$("$adb" -s "$serial" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true)" == 1 ]]; then
        actual="$("$adb" -s "$serial" emu avd name | tr -d '\r' | sed -n '1p')"
        if [[ "$actual" != "$name" ]]; then
            echo "Port 5564 belongs to $actual, not $name. Nothing installed." >&2
            exit 1
        fi
        "$adb" -s "$serial" install -r app/build/outputs/apk/debug/app-debug.apk
        "$adb" -s "$serial" shell am start -W -n com.swapper.android/.MainActivity
        exit 0
    fi
    sleep 1
done
echo "Emulator did not finish booting. Check build/emulator.log." >&2
exit 1

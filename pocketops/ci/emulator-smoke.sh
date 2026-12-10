#!/usr/bin/env bash
set -euo pipefail
: "${RUNNER_TEMP:?}"
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux ]]
apk=$1
report=$2
package=dev.pocketops.candidate
system_image='system-images;android-36;google_apis_ps16k;x86_64'
sdk_tools="$ANDROID_HOME/cmdline-tools/latest/bin"
adb="$ANDROID_HOME/platform-tools/adb"
emulator="$ANDROID_HOME/emulator/emulator"
{
  printf 'apkSha256=%s\n' "$(sha256sum "$apk" | cut -d ' ' -f 1)"
  printf 'systemImage=%s\n' "$system_image"
} > "$report"
if [[ ! -c /dev/kvm ]]; then
  printf '%s\n' 'status=NOT_RUN' 'reason=/dev/kvm unavailable' >> "$report"
  exit 0
fi

if [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
  sudo setfacl -m "u:$(id -un):rw" /dev/kvm
fi
if ! timeout 300 "$sdk_tools/sdkmanager" emulator platform-tools "$system_image"; then
  printf '%s\n' 'status=NOT_RUN' 'reason=emulator or system image unavailable' >> "$report"
  exit 0
fi

export ANDROID_AVD_HOME="$RUNNER_TEMP/pocketops-avd"
export ANDROID_SERIAL=emulator-5554
mkdir -p "$ANDROID_AVD_HOME"
printf 'no\n' | "$sdk_tools/avdmanager" create avd --name pocketops-ci --package "$system_image"
"$emulator" -avd pocketops-ci -port 5554 -accel on -no-window -no-audio -no-snapshot \
  -gpu swiftshader > "$RUNNER_TEMP/pocketops-emulator.log" 2>&1 &
emulator_pid=$!
cleanup() {
  timeout 8 "$adb" emu kill >/dev/null 2>&1 || kill "$emulator_pid" 2>/dev/null || true
  wait "$emulator_pid" 2>/dev/null || true
}
trap cleanup EXIT

booted=''
for ((attempt = 0; attempt < 90; ++attempt)); do
  kill -0 "$emulator_pid"
  booted=$(timeout 4 "$adb" shell getprop sys.boot_completed 2>/dev/null || true)
  [[ "$booted" == 1 ]] && break
  sleep 2
done
[[ "$booted" == 1 ]]
page_size=$(timeout 10 "$adb" shell getconf PAGE_SIZE)
[[ "$page_size" == 16384 ]]
printf 'pageSize=%s\n' "$page_size" >> "$report"
timeout 90 "$adb" install "$apk"
timeout 30 "$adb" shell am start -W -n "$package/.MainActivity" | tee -a "$report" | grep -Fx 'Status: ok'
sleep 3
timeout 10 "$adb" shell pidof "$package" >/dev/null
timeout 10 "$adb" logcat -b crash -d > "$RUNNER_TEMP/pocketops-emulator-crashes.txt"
if grep -F "$package" "$RUNNER_TEMP/pocketops-emulator-crashes.txt"; then
  printf '%s\n' 'status=FAILED' 'reason=app crash recorded' >> "$report"
  exit 1
fi
printf '%s\n' 'status=EMULATOR_VERIFIED' 'scope=installation and startup only' >> "$report"

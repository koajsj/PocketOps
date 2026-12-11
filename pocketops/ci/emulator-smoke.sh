#!/usr/bin/env bash
set -euo pipefail
: "${RUNNER_TEMP:?}"
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux ]]
[[ $# == 2 || ( $# == 3 && "$3" == --device-acceptance ) ]]
apk=$1
report=$2
device_acceptance=${3:-}
package=dev.pocketops.candidate
system_image='system-images;android-36;google_apis_ps16k;x86_64'
emulator_ram_mb=4096
sdk_tools="$ANDROID_HOME/cmdline-tools/latest/bin"
adb="$ANDROID_HOME/platform-tools/adb"
emulator="$ANDROID_HOME/emulator/emulator"
{
  printf 'sourceCommit=%s\n' "$(git rev-parse HEAD)"
  printf 'apkSha256=%s\n' "$(sha256sum "$apk" | cut -d ' ' -f 1)"
  printf 'systemImage=%s\n' "$system_image"
  printf 'emulatorRamMb=%s\n' "$emulator_ram_mb"
} > "$report"

fail_smoke() {
  printf 'status=FAILED\nreason=%s\n' "$1" | tee -a "$report" >&2
  exit 1
}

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
if ! (cd pocketops/android && timeout 30 ./gradlew --stop --console=plain); then
  fail_smoke 'could not stop the Gradle daemon before emulator startup'
fi

export ANDROID_AVD_HOME="$RUNNER_TEMP/pocketops-avd"
export ANDROID_SERIAL=emulator-5554
mkdir -p "$ANDROID_AVD_HOME"
printf 'no\n' | "$sdk_tools/avdmanager" create avd --name pocketops-ci --package "$system_image"
"$emulator" -avd pocketops-ci -port 5554 -accel on -no-window -no-audio -no-snapshot \
  -memory "$emulator_ram_mb" -gpu swiftshader > "$RUNNER_TEMP/pocketops-emulator.log" 2>&1 &
emulator_pid=$!
cleanup() {
  timeout 8 "$adb" emu kill >/dev/null 2>&1 || kill "$emulator_pid" 2>/dev/null || true
  wait "$emulator_pid" 2>/dev/null || true
}
trap cleanup EXIT

booted=''
for ((attempt = 0; attempt < 90; ++attempt)); do
  if ! kill -0 "$emulator_pid"; then
    tail -n 30 "$RUNNER_TEMP/pocketops-emulator.log" >> "$report"
    fail_smoke 'emulator exited before boot'
  fi
  booted=$(timeout 4 "$adb" shell getprop sys.boot_completed 2>/dev/null || true)
  [[ "$booted" == 1 ]] && break
  sleep 2
done
[[ "$booted" == 1 ]] || fail_smoke 'emulator boot timed out'
page_size=$(timeout 10 "$adb" shell getconf PAGE_SIZE) || fail_smoke 'could not read emulator page size'
printf 'pageSize=%s\n' "$page_size" >> "$report"
[[ "$page_size" == 16384 ]] || fail_smoke 'expected a 16 KiB emulator page size'

record_guest_memory() {
  printf '%s\n' "$1" >> "$report"
  timeout 10 "$adb" shell cat /proc/meminfo 2>&1 \
    | sed -n '/^MemTotal:/p; /^MemAvailable:/p' >> "$report" || true
}

if ! timeout 90 "$adb" install "$apk" 2>&1 | tee -a "$report"; then
  fail_smoke 'APK installation failed'
fi
record_guest_memory 'Guest memory before launch:'

activity="$package/.MainActivity"
launch_log="$RUNNER_TEMP/pocketops-emulator-launch.txt"
exit_log="$RUNNER_TEMP/pocketops-emulator-exit-info.txt"
crash_log="$RUNNER_TEMP/pocketops-emulator-crashes.txt"
fail_startup() {
  record_guest_memory 'Guest memory after launch failure:'
  printf '%s\n' 'App exit history:' >> "$report"
  timeout 10 "$adb" shell dumpsys activity exit-info "$package" 2>&1 \
    | sed -n '1,65p' > "$exit_log" || true
  cat "$exit_log" >> "$report"
  printf '%s\n' 'Recent activity, Flutter and low-memory messages:' >> "$report"
  timeout 10 "$adb" logcat -b main -b system -b events -d -t 600 -v brief \
    -s ActivityManager:I ActivityTaskManager:I AndroidRuntime:E flutter:I lmkd:I \
    am_proc_start:I am_proc_died:I am_kill:I am_anr:I wm_activity_launch_time:I 2>&1 \
    | tail -n 80 >> "$report" || true
  if grep -Fq "process=$package reason=3 (LOW_MEMORY)" "$exit_log"; then
    fail_smoke 'Android low-memory killer stopped the app after launch'
  fi
  fail_smoke "$1"
}

launch_exit=0
timeout 30 "$adb" shell am start -W -n "$activity" > "$launch_log" 2>&1 || launch_exit=$?
printf 'amStartExit=%s\n' "$launch_exit" >> "$report"
tee -a "$report" < "$launch_log"

# Android's internal -W deadline can expire before the first frame on a
# busy VM. Observe the same launch, without restarting the Activity.
drawn=''
if (( launch_exit == 0 )) && grep -Eq '^Status: (ok|timeout)$' "$launch_log"; then
  deadline=$((SECONDS + 45))
  while (( SECONDS < deadline )); do
    drawn=$(timeout 5 "$adb" logcat -b events -d -t 400 -v brief -s wm_activity_launch_time:I 2>/dev/null \
      | awk -v component="$activity" 'index($0, "," component ",") { latest = $0 } END { print latest }') || drawn=''
    if [[ -n "$drawn" ]]; then
      printf 'firstFrame=%s\n' "$drawn" >> "$report"
      sleep 3
      break
    fi
    sleep 2
  done
fi

pid_exit=0
app_pids=$(timeout 10 "$adb" shell pidof "$package" 2>&1) || pid_exit=$?
printf 'pidQueryExit=%s\npidQueryOutput=%s\n' "$pid_exit" "$app_pids" >> "$report"

if ! timeout 10 "$adb" logcat -b crash -d -t 200 > "$crash_log" 2>&1; then
  cat "$crash_log" >> "$report"
  fail_startup 'could not read the emulator crash buffer'
fi
if grep -F -m 3 -B 2 -A 20 "$package" "$crash_log" | tee -a "$report"; then
  fail_startup 'app crash recorded'
fi
if (( launch_exit != 0 )) || ! grep -Eq '^Status: (ok|timeout)$' "$launch_log"; then
  fail_startup 'activity launch request failed'
fi
if (( pid_exit == 1 )) && [[ -z "$app_pids" ]]; then
  fail_startup 'app process was absent after launch'
fi
if (( pid_exit != 0 )) || [[ ! "$app_pids" =~ ^[0-9]+$ ]]; then
  fail_startup 'adb could not query the app process after launch'
fi
[[ -n "$drawn" ]] || fail_startup 'activity did not draw within the startup observation window'

foreground=$(timeout 10 "$adb" shell dumpsys activity activities 2>&1 \
  | awk '/topResumedActivity=/ { print }') || fail_startup 'could not query the foreground activity'
printf 'foregroundActivity=%s\n' "$foreground" >> "$report"
[[ "$foreground" == *" $activity "* ]] || fail_startup 'app activity was not in the foreground'
printf '%s\n' 'startup=VERIFIED' >> "$report"
if [[ "$device_acceptance" == --device-acceptance ]]; then
  if ! python3 "$(dirname "$0")/emulator-acceptance.py" "$adb" "$report"; then
    # The harness records sanitized assertion labels and never publishes UI field contents.
    grep -E '^(credential(Phase|Surface|Editor|Input|TopActivity|Window|ImeShown|UiState|NativeEvent|SshCounts|AppProcess|ExitReasons)|terminal(Draft|Clipboard|Navigation)|deviceAcceptance|hostedMandatory)=' "$report" >&2 || true
    fail_smoke 'device acceptance failed; see the assertion above or the retained report'
  fi
  printf '%s\n' 'scope=installation, startup and observed hosted device acceptance checks; see coverage entries' >> "$report"
else
  printf '%s\n' 'scope=installation and startup only' >> "$report"
fi
printf '%s\n' 'status=EMULATOR_VERIFIED' >> "$report"

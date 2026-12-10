#!/usr/bin/env bash
# Called by the hosted-runner workflow from the repository root.
set -euo pipefail

: "${RUNNER_TEMP:?A GitHub-hosted runner is required}"
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux && "${RUNNER_ARCH:-}" == X64 ]]
flutter_hash=4ad17fc8462fbcef2ba19ff4a78c0a16b7147fde1add8578e267ea62cdb92678
gradle_hash=46ac66d47f30f3dacfdf306e0b714a91a34fb94a22ba0a744b280933f47bc0cf
export PUB_CACHE="$RUNNER_TEMP/pocketops-pub"
echo "PUB_CACHE=$PUB_CACHE" >> "$GITHUB_ENV"

download() {
  local url=$1 digest=$2 file=$3
  curl --fail --silent --show-error --location --retry 3 --proto '=https' \
    "$url" --output "$file"
  printf '%s  %s\n' "$digest" "$file" | sha256sum --check -
}

case "$1" in
  flutter)
    sha256sum --strict --check docs/pocketops/dartssh2-source.sha256
    archive="$RUNNER_TEMP/pocketops-flutter.tar.xz"
    download https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.50.1-stable.tar.xz \
      "$flutter_hash" "$archive"
    tar -xJf "$archive" -C "$RUNNER_TEMP"
    rm -- "$archive"
    sdk="$RUNNER_TEMP/flutter"
    test "$(git -C "$sdk" rev-parse HEAD)" = ae9b586f34a8443573f82ef57c3bf914a908cbf7
    "$sdk/bin/flutter" --version --machine | jq -e '
      .frameworkVersion == "3.50.1" and .dartSdkVersion == "3.14.0"'
    echo "$sdk/bin" >> "$GITHUB_PATH"
    echo "POCKETOPS_FLUTTER=$sdk" >> "$GITHUB_ENV"
    ;;
  android)
    gradle="$RUNNER_TEMP/gradle-9.8.0/bin/gradle"
    sdkmanager="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
    "$sdkmanager" 'platforms;android-37.0' 'build-tools;36.1.0' 'ndk;28.2.13676358'
    archive="$RUNNER_TEMP/pocketops-gradle.zip"
    download https://services.gradle.org/distributions/gradle-9.8.0-all.zip "$gradle_hash" "$archive"
    test "$(sed -n 's/^distributionSha256Sum=//p' pocketops/android/gradle/wrapper/gradle-wrapper.properties)" = "$gradle_hash"
    unzip -q "$archive" -d "$RUNNER_TEMP"
    rm -- "$archive"
    mkdir -p "$RUNNER_TEMP/pocketops-wrapper"
    printf "rootProject.name = 'pocketops-wrapper'\n" > "$RUNNER_TEMP/pocketops-wrapper/settings.gradle"
    "$gradle" --no-daemon -p "$RUNNER_TEMP/pocketops-wrapper" wrapper --gradle-version 9.8.0 \
      --distribution-type all --gradle-distribution-sha256-sum "$gradle_hash"
    cp "$RUNNER_TEMP/pocketops-wrapper/gradlew" pocketops/android/
    cp "$RUNNER_TEMP/pocketops-wrapper/gradle/wrapper/gradle-wrapper.jar" pocketops/android/gradle/wrapper/
    printf 'sdk.dir=%s\nflutter.sdk=%s\n' "$ANDROID_HOME" "$POCKETOPS_FLUTTER" > pocketops/android/local.properties
    ;;
  verify)
    "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" 'build-tools;36.1.0'
    ;;
  *) exit 2 ;;
esac

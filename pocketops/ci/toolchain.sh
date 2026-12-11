#!/usr/bin/env bash
# Called by the hosted-runner workflow from the repository root.
set -euo pipefail

: "${RUNNER_TEMP:?A GitHub-hosted runner is required}"
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux && "${RUNNER_ARCH:-}" == X64 ]]
flutter_hash=4ad17fc8462fbcef2ba19ff4a78c0a16b7147fde1add8578e267ea62cdb92678
gradle_hash=46ac66d47f30f3dacfdf306e0b714a91a34fb94a22ba0a744b280933f47bc0cf
downloads="$RUNNER_TEMP/pocketops-sdk-downloads"
mkdir -p "$downloads"

download() {
  local url=$1 digest=$2 file=$3
  if [[ ! -f "$file" ]]; then
    # curl honors Retry-After on transient HTTP errors. Bound retries and request time.
    curl --fail --silent --show-error --location --retry 2 --retry-max-time 120 \
      --connect-timeout 20 --max-time 600 --proto '=https' --proto-redir '=https' \
      "$url" --output "$file.part"
    printf '%s  %s\n' "$digest" "$file.part" | sha256sum --check -
    mv -- "$file.part" "$file"
  else
    printf '%s  %s\n' "$digest" "$file" | sha256sum --check -
  fi
}

case "$1" in
  flutter)
    archive="$downloads/flutter_linux_3.50.1-stable.tar.xz"
    download https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.50.1-stable.tar.xz \
      "$flutter_hash" "$archive"
    tar -xJf "$archive" -C "$RUNNER_TEMP"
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
    archive="$downloads/gradle-9.8.0-all.zip"
    url=https://services.gradle.org/distributions/gradle-9.8.0-all.zip
    properties=pocketops/android/gradle/wrapper/gradle-wrapper.properties
    grep -Fxq 'distributionUrl=https\://services.gradle.org/distributions/gradle-9.8.0-all.zip' "$properties"
    grep -Fxq "distributionSha256Sum=$gradle_hash" "$properties"
    download "$url" "$gradle_hash" "$archive"
    unzip -q "$archive" -d "$RUNNER_TEMP"
    mkdir -p "$RUNNER_TEMP/pocketops-wrapper"
    printf "rootProject.name = 'pocketops-wrapper'\n" > "$RUNNER_TEMP/pocketops-wrapper/settings.gradle"
    "$gradle" --no-daemon -p "$RUNNER_TEMP/pocketops-wrapper" wrapper --gradle-version 9.8.0 \
      --distribution-type all --gradle-distribution-sha256-sum "$gradle_hash"
    cp "$RUNNER_TEMP/pocketops-wrapper/gradlew" pocketops/android/
    cp "$RUNNER_TEMP/pocketops-wrapper/gradle/wrapper/gradle-wrapper.jar" pocketops/android/gradle/wrapper/
    # The pinned Wrapper's PathAssembler uses the base-36 MD5 of the distribution URL.
    # Give it the verified ZIP so it can install and verify the same bytes without downloading twice.
    wrapper_dist="${GRADLE_USER_HOME:-$HOME/.gradle}/wrapper/dists/gradle-9.8.0-all/619e6l8zt76uzaekhqdol0b60"
    mkdir -p "$wrapper_dist"
    cp --reflink=auto "$archive" "$wrapper_dist/gradle-9.8.0-all.zip"
    rm -rf -- "$RUNNER_TEMP/gradle-9.8.0" "$RUNNER_TEMP/pocketops-wrapper"
    printf 'sdk.dir=%s\nflutter.sdk=%s\n' "$ANDROID_HOME" "$POCKETOPS_FLUTTER" > pocketops/android/local.properties
    ;;
  *) exit 2 ;;
esac

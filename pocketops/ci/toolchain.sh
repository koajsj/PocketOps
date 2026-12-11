#!/usr/bin/env bash
# Called by the hosted-runner workflow from the repository root.
set -euo pipefail

: "${RUNNER_TEMP:?A GitHub-hosted runner is required}"
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted &&
   "${GITHUB_REPOSITORY:-}" == koajsj/PocketOps && "${GITHUB_REF:-}" == refs/heads/main &&
   "${RUNNER_OS:-}" == Linux && "${RUNNER_ARCH:-}" == X64 ]]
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

ensure_build_tools() {
  local path="$ANDROID_HOME/build-tools/36.1.0"
  if [[ ! -x "$path/apksigner" || ! -x "$path/zipalign" ||
        ! -s "$path/source.properties" ]]; then
    "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" 'build-tools;36.1.0'
  fi
}

verify_wrapper() (
  cd "$1"
  sha256sum --status --check <<'SHA256'
a5a5c199ba02189ae8c46a334223371a20599d9c298ef65e7540ede4a3f72d59  gradlew
238e777fcddd7e34f9708186085def2abd6e08e658505b38718d79d74c21abd5  gradle-wrapper.jar
SHA256
)

install_wrapper() {
  verify_wrapper "$1"
  install -m 755 "$1/gradlew" pocketops/android/gradlew
  install -m 644 "$1/gradle-wrapper.jar" pocketops/android/gradle/wrapper/gradle-wrapper.jar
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
    packages=()
    [[ -s "$ANDROID_HOME/platforms/android-37.0/android.jar" &&
       -s "$ANDROID_HOME/platforms/android-37.0/source.properties" ]] || packages+=('platforms;android-37.0')
    [[ -s "$ANDROID_HOME/ndk/28.2.13676358/source.properties" ]] || packages+=('ndk;28.2.13676358')
    if (( ${#packages[@]} )); then
      "$sdkmanager" "${packages[@]}"
    fi
    ensure_build_tools
    archive="$downloads/gradle-9.8.0-all.zip"
    url=https://services.gradle.org/distributions/gradle-9.8.0-all.zip
    properties=pocketops/android/gradle/wrapper/gradle-wrapper.properties
    grep -Fxq 'distributionUrl=https\://services.gradle.org/distributions/gradle-9.8.0-all.zip' "$properties"
    grep -Fxq "distributionSha256Sum=$gradle_hash" "$properties"
    download "$url" "$gradle_hash" "$archive"
    cached_wrapper="$downloads/wrapper-9.8.0"
    mkdir -p "$cached_wrapper"
    if [[ ! -s "$cached_wrapper/gradlew" || ! -s "$cached_wrapper/gradle-wrapper.jar" ]] || ! verify_wrapper "$cached_wrapper"; then
      unzip -q "$archive" -d "$RUNNER_TEMP"
      mkdir -p "$RUNNER_TEMP/pocketops-wrapper"
      printf "rootProject.name = 'pocketops-wrapper'\n" > "$RUNNER_TEMP/pocketops-wrapper/settings.gradle"
      "$gradle" --no-daemon -p "$RUNNER_TEMP/pocketops-wrapper" wrapper --gradle-version 9.8.0 \
        --distribution-type all --gradle-distribution-sha256-sum "$gradle_hash"
      cp "$RUNNER_TEMP/pocketops-wrapper/gradlew" "$cached_wrapper/"
      cp "$RUNNER_TEMP/pocketops-wrapper/gradle/wrapper/gradle-wrapper.jar" "$cached_wrapper/"
      rm -rf -- "$RUNNER_TEMP/gradle-9.8.0" "$RUNNER_TEMP/pocketops-wrapper"
    fi
    install_wrapper "$cached_wrapper"
    # The pinned Wrapper's PathAssembler uses the base-36 MD5 of the distribution URL.
    # Give it the verified ZIP so it can install and verify the same bytes without downloading twice.
    wrapper_dist="${GRADLE_USER_HOME:-$HOME/.gradle}/wrapper/dists/gradle-9.8.0-all/619e6l8zt76uzaekhqdol0b60"
    mkdir -p "$wrapper_dist"
    cp --reflink=auto "$archive" "$wrapper_dist/gradle-9.8.0-all.zip"
    printf 'sdk.dir=%s\nflutter.sdk=%s\n' "$ANDROID_HOME" "$POCKETOPS_FLUTTER" > pocketops/android/local.properties
    ;;
  android-signing)
    ensure_build_tools
    ;;
  restore-wrapper)
    # The signer restores these only as source bundle data and never runs Gradle.
    install_wrapper "$2"
    ;;
  *) exit 2 ;;
esac

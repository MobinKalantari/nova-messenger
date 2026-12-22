#!/usr/bin/env bash
# NOVA Messenger - Flutter/Android environment helper (Git Bash on Windows).
# Usage:  source scripts/env_flutter.sh
# Mirrors are used because pub.dev / storage.googleapis.com were blocked on the
# build network. Adjust paths if your SDK lives elsewhere.

NOVA_FLUTTER_HOME="${NOVA_FLUTTER_HOME:-/d/flutter}"
NOVA_ANDROID_DEV="${NOVA_ANDROID_DEV:-$HOME/AndroidDev}"

export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://mirror.nju.edu.cn/flutter}"
export JAVA_HOME="$NOVA_ANDROID_DEV/jdk/jdk-17.0.2"
export ANDROID_HOME="$NOVA_ANDROID_DEV/sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export PATH="$NOVA_FLUTTER_HOME/bin:$JAVA_HOME/bin:$NOVA_ANDROID_DEV/gradle/bin:$ANDROID_HOME/platform-tools:$PATH"
export NOVA_LOCAL_PROPERTIES="sdk.dir=$(cygpath -w "$ANDROID_HOME" 2>/dev/null || echo "$ANDROID_HOME")"

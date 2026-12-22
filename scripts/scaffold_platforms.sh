#!/usr/bin/env bash
# Generate missing platform folders for the Flutter app, then patch the app name.
# Requires Flutter on PATH (see scripts/env_flutter.sh).
set -e
cd "$(dirname "$0")/../apps/nova_flutter"
flutter create --platforms=android,windows --org com.nova --project-name nova_flutter .
rm -f test/widget_test.dart
if [ -f android/app/src/main/AndroidManifest.xml ]; then
  sed -i 's/android:label="nova_flutter"/android:label="NOVA Messenger"/' android/app/src/main/AndroidManifest.xml
fi
echo "Platform folders are ready."

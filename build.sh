#!/usr/bin/env bash
# Produce one standalone TV APK from the Flutter SDK and this checkout.
set -euo pipefail
cd "$(dirname "$0")"
: "${FLUTTER_ROOT:?Set FLUTTER_ROOT to the Flutter SDK directory}"
: "${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK directory}"
export PATH="$FLUTTER_ROOT/bin:$PATH"
case "${1:-arm64-v8a}" in
  arm64-v8a) target=android-arm64; abi=arm64-v8a ;;
  armeabi-v7a) target=android-arm; abi=armeabi-v7a ;;
  *) echo 'Usage: ./build.sh [arm64-v8a|armeabi-v7a]' >&2; exit 2 ;;
esac
if [[ -n "${ROBOX_KEYSTORE:-}" ]]; then
  : "${ROBOX_STORE_PASSWORD:?Set the signing password}"
else
  echo 'Local build with Android debug signing key' >&2
fi
args=(-p android --console=plain "-PtvAbi=$abi")
pub=(get)
if [[ "${OFFLINE:-}" == 1 ]]; then args+=(--offline); pub+=(--offline); fi
if [[ "${CENTRAL_MIRROR:-}" == 1 ]]; then args+=(-I central-mirror.gradle); fi
flutter --no-version-check pub "${pub[@]}"
pack="build/pack/$abi"
output="build/aot/$abi"
flutter --no-version-check assemble --output="$output" \
  -dTargetFile=lib/main.dart -dAndroidArchs="$target" \
  -dTargetPlatform=android -dBuildMode=release -dTreeShakeIcons=false \
  -dTrackWidgetCreation=false aot_android_asset_bundle "android_aot_bundle_release_$target"

engine="$FLUTTER_ROOT/bin/cache/artifacts/engine/$target-release/flutter.jar"
mkdir -p "$pack/libs/$abi" "$pack/assets" build/apk
cp "$output/$abi/app.so" "$pack/libs/$abi/libapp.so"
rsync -a --delete "$output/flutter_assets/" "$pack/assets/flutter_assets/"
cp "$engine" "$pack/embedding.jar"
zip -qd "$pack/embedding.jar" 'lib/*'
unzip -p "$engine" "lib/$abi/libflutter.so" > "$pack/libs/$abi/libflutter.so"
llvm-strip --strip-unneeded "$pack/libs/$abi/libflutter.so"
gradle "${args[@]}" :app:assembleRelease
out="build/apk/robox-tv-$abi.apk"
cp android/app/build/outputs/apk/release/app-release.apk "$out"
"$ANDROID_HOME/build-tools/35.0.0/apksigner" verify "$out"
echo "$out"

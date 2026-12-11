#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"
: "${RUNNER_TEMP:?Set RUNNER_TEMP to an absolute build output directory}"
export IOS_DEVICE_TARGET=arm64-apple-ios14.0

sdk_path="$(xcrun --sdk iphoneos --show-sdk-path)"
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version

output_dir="$RUNNER_TEMP/ios-arm64-unsigned"
mkdir -p "$output_dir"

build_plugin() (
  cd "$1"
  library_name="$2"
  library_path="$output_dir/$library_name.dylib"
  native_makefile="$RUNNER_TEMP/$library_name-native.mk"

  # Reuse the project declarations with a native Xcode recipe.
  sed -E '/^[[:space:]]*include[[:space:]]+/d' Makefile > "$native_makefile"
  cat >> "$native_makefile" <<'MAKEFILE'

native_frameworks = $(sort $($(LIBRARY_NAME)_FRAMEWORKS))

.PHONY: native-build
native-build:
	@test -n "$($(LIBRARY_NAME)_FILES)"
	xcrun --sdk iphoneos clang -target "$(IOS_DEVICE_TARGET)" -isysroot "$(IOS_SDK_PATH)" \
		-dynamiclib $($(LIBRARY_NAME)_CFLAGS) $($(LIBRARY_NAME)_FILES) \
		$(foreach framework,$(native_frameworks),-framework $(framework)) \
		$($(LIBRARY_NAME)_LDFLAGS) -Wl,-no_adhoc_codesign \
		-install_name "@rpath/$(LIBRARY_NAME).dylib" -o "$(IOS_LIBRARY_OUTPUT)"
MAKEFILE

  make --no-print-directory -f "$native_makefile" native-build \
    "LIBRARY_NAME=$library_name" \
    "IOS_SDK_PATH=$sdk_path" "IOS_LIBRARY_OUTPUT=$library_path"

  [[ "$(xcrun lipo -archs "$library_path")" == arm64 ]]
  build_info="$(xcrun vtool -show-build "$library_path")"
  printf '%s\n' "$build_info"
  grep -Eq '^[[:space:]]*platform[[:space:]]+IOS[[:space:]]*$' <<< "$build_info"
  grep -Eq '^[[:space:]]*minos[[:space:]]+14\.0(\.0)?[[:space:]]*$' <<< "$build_info"

  header="$(xcrun otool -hv "$library_path")"
  grep -Eq '(^|[[:space:]])DYLIB([[:space:]]|$)' <<< "$header"
  load_commands="$(xcrun otool -l "$library_path")"
  if grep -Eq '^[[:space:]]*cmd[[:space:]]+LC_CODE_SIGNATURE[[:space:]]*$' <<< "$load_commands"; then
    printf 'Expected an unsigned library: %s\n' "$library_name" >&2
    exit 1
  fi

  exported_symbols="$(xcrun nm -gU "$library_path")"
  for class_name in WXMemberWorkbenchVC WXMemberCustomerVC WXSettingsHubVC WXRepurchaseMainVC WXPointsStore WXSyncService WXAppLock; do
    grep -Fq "_OBJC_CLASS_\$_$class_name" <<< "$exported_symbols"
  done

  (cd "$output_dir" && shasum -a 256 "$library_name.dylib")
)

build_plugin WeChatPointsTweak WeChatMemberCenter

#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
bundle="$work/MemberCenterSmoke.app"
bundle_id=local.membercentersmoke
mkdir -p "$bundle"

device="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = [(runtime, d) for runtime, group in json.load(sys.stdin)["devices"].items()
           if "SimRuntime.iOS-" in runtime
           for d in group if d["name"].startswith("iPhone")]
devices.sort(key=lambda entry: ("iPhone SE" not in entry[1]["name"], entry[1]["state"] != "Booted"))
if not devices:
    raise SystemExit("No available iPhone simulator")
runtime, selected = devices[0]
print(runtime.rsplit(".", 1)[-1], selected["name"], file=sys.stderr)
print(selected["udid"])
')"
xcrun simctl bootstatus "$device" -b > "$work/simulator-boot.log" 2>&1 &
boot_pid=$!

cd "$repo_root/WeChatPointsTweak"
sed -E '/^[[:space:]]*include[[:space:]]+/d' Makefile > "$work/smoke.mk"
cat >> "$work/smoke.mk" <<'MAKEFILE'

.PHONY: smoke-app
smoke-app:
	xcrun --sdk iphonesimulator clang -target "$(shell uname -m)-apple-ios14.0-simulator" \
		-isysroot "$(SIMULATOR_SDK)" $(WeChatMemberCenter_CFLAGS) -O0 \
		$(WeChatMemberCenter_FILES) ../tools/MemberCenterSmoke.m \
		$(foreach framework,$(WeChatMemberCenter_FRAMEWORKS),-framework $(framework)) \
		-o "$(SIMULATOR_EXE)"
MAKEFILE
make --no-print-directory -f "$work/smoke.mk" smoke-app \
    "SIMULATOR_SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)" \
    "SIMULATOR_EXE=$bundle/MemberCenterSmoke"

cat > "$bundle/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.membercentersmoke</string>
    <key>CFBundleExecutable</key><string>MemberCenterSmoke</string>
    <key>CFBundleName</key><string>MemberCenterSmoke</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleSupportedPlatforms</key><array><string>iPhoneSimulator</string></array>
    <key>UIDeviceFamily</key><array><integer>1</integer></array>
    <key>UILaunchScreen</key><dict/>
    <key>MinimumOSVersion</key><string>14.0</string>
</dict>
</plist>
PLIST

wait "$boot_pid" || { cat "$work/simulator-boot.log"; exit 1; }
xcrun simctl uninstall "$device" "$bundle_id" 2>/dev/null || true
xcrun simctl install "$device" "$bundle"
xcrun simctl launch "$device" "$bundle_id" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
container="$(xcrun simctl get_app_container "$device" "$bundle_id" data)"
report="$container/Documents/member-center-smoke.txt"
for attempt in {1..40}; do
    if [[ -f "$report" ]]; then
        cat "$report"
        if ! grep -qx PASS "$report"; then
            mkdir -p "$RUNNER_TEMP/member-center-smoke-diagnostics"
            cp "$report" "$RUNNER_TEMP/member-center-smoke-diagnostics/"
            find "$container/Documents" -maxdepth 1 -name '*.png' -exec cp {} "$RUNNER_TEMP/member-center-smoke-diagnostics/" \;
            exit 1
        fi
        mkdir -p "$RUNNER_TEMP/member-center-ui-preview"
        cp "$container/Documents/"{01-member-settings,02-repurchase-settings,03-follow-up,04-repurchase-queue,05-member-ledger}.png "$RUNNER_TEMP/member-center-ui-preview/"
        cp "$container/Documents/"{06-weekly-ranking,07-role-editor,08-weekly-large-type}.png "$RUNNER_TEMP/member-center-ui-preview/"
        cp "$container/Documents/"{09-follow-up-two-drafts,10-member-level-editor}.png "$RUNNER_TEMP/member-center-ui-preview/"
        cp "$container/Documents/"{11-shipping-import,12-repurchase-customer-list}.png "$RUNNER_TEMP/member-center-ui-preview/"
        cp "$container/Documents/13-notice-placeholder-copy.png" "$RUNNER_TEMP/member-center-ui-preview/"
        cp "$container/Documents/"{14-workbench,15-member-ledger-dark,16-customer-list,17-freight-settings,18-notice-settings,19-member-levels}.png "$RUNNER_TEMP/member-center-ui-preview/"
        cp "$container/Documents/"{20-purchase-history,21-points-account,22-customer-freight,23-freight-ledger,24-freight-grant,25-freight-debit,26-freight-restore,27-freight-batch,28-freight-confirm,29-notice-template-editor,30-notice-preview}.png "$RUNNER_TEMP/member-center-ui-preview/"
        cp "$container/Documents/"{31-freight-custom-expiry,32-customer-level-groups}.png "$RUNNER_TEMP/member-center-ui-preview/"
        cp "$report" "$container/Documents/07-audit-results.txt" "$RUNNER_TEMP/member-center-ui-preview/"
        cat "$container/Documents/07-audit-results.txt"
        exit
    fi
    sleep 1
done
diagnostics="${RUNNER_TEMP:-$work}/member-center-smoke-diagnostics"
mkdir -p "$diagnostics"
cp "$container/Documents/member-center-progress.txt" "$diagnostics/" 2>/dev/null || true
cat "$diagnostics/member-center-progress.txt" 2>/dev/null || true
xcrun simctl spawn "$device" launchctl list > "$diagnostics/processes.txt" 2>&1 || true
pid="$(pgrep -f '/MemberCenterSmoke.app/MemberCenterSmoke' | head -n 1 || true)"
if [[ -n "$pid" ]]; then
    sample "$pid" 3 -file "$diagnostics/thread-sample.txt" || true
else
    printf 'MemberCenterSmoke process not found at timeout\n' > "$diagnostics/thread-sample.txt"
fi
xcrun simctl spawn "$device" log show --last 2m --predicate 'process == "MemberCenterSmoke"' > "$diagnostics/app.log" 2>&1 || true
tail -n 100 "$diagnostics/app.log" || true
for crash in "$HOME/Library/Logs/DiagnosticReports/"*MemberCenterSmoke*; do
    [[ -f "$crash" ]] && cp "$crash" "$diagnostics/" || true
done
printf 'Smoke diagnostics saved to %s\n' "$diagnostics"
printf 'The simulator app did not produce a test report.\n' >&2
exit 1

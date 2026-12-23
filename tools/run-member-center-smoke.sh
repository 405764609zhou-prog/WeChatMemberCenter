#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
bundle="$work/MemberCenterSmoke.app"
bundle_id=local.membercentersmoke
diagnostics="${RUNNER_TEMP:-$work}/member-center-smoke-diagnostics"
previews="${RUNNER_TEMP:-$work}/member-center-ui-preview"
device=""
container=""
app_pid=""
capture_names=(01-member-settings 05-member-ledger 06-weekly-ranking 14-workbench 14-workbench-dark 15-member-ledger-dark 16-customer-list 19-member-levels 22-customer-freight 27-freight-batch 28-freight-confirm)
case "${1:-core}" in
    core) ;;
    full)
        capture_names=(01-member-settings 02-repurchase-settings 03-follow-up 04-repurchase-queue
            05-member-ledger 06-weekly-ranking 07-role-editor 08-weekly-large-type 09-follow-up-two-drafts
            10-member-level-editor 11-shipping-import 12-repurchase-customer-list 13-notice-placeholder-copy
            14-workbench 14-workbench-dark 15-member-ledger-dark 16-customer-list 17-freight-settings 18-notice-settings
            19-member-levels 20-purchase-history 21-points-account 22-customer-freight 23-freight-ledger
            24-freight-grant 25-freight-debit 26-freight-restore 27-freight-batch 28-freight-confirm
            29-notice-template-editor 30-notice-preview 31-freight-custom-expiry 32-customer-level-groups)
        ;;
    *) printf 'Usage: %s [core|full]\n' "$0" >&2; exit 2 ;;
esac
capture_names+=(33-sales-order-drawer 34-sales-order-slip 35-sales-order-brand 36-sales-order-matrix
    37-sales-order-multi-drawer 38-sales-order-freight-warning)
mkdir -p "$bundle"

stage() {
    printf '[smoke +%ss] %s\n' "$SECONDS" "$*" >&2
}

run_bounded() {
    python3 -c '
import os, signal, subprocess, sys

limit, *command = sys.argv[1:]
process = subprocess.Popen(command, start_new_session=True)
try:
    status = process.wait(timeout=int(limit))
except subprocess.TimeoutExpired:
    print(f"Timed out after {limit}s: {command[0]}", file=sys.stderr)
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    process.wait()
    status = 124
sys.exit(status if status >= 0 else 128 - status)
' "$@"
}

collect_failure() {
    local result=$?
    if (( result == 0 )); then return; fi
    mkdir -p "$diagnostics"
    for f in simulator-boot.log simctl-devices.stderr.log simctl-devices.json launch.out launch.err; do
        cp "$work/$f" "$diagnostics/" 2>/dev/null || true
    done
    [[ ! -s "$work/launch.out" ]] || { printf -- '--- launch.out ---\n' >&2; cat "$work/launch.out" >&2; }
    [[ ! -s "$work/launch.err" ]] || { printf -- '--- launch.err ---\n' >&2; cat "$work/launch.err" >&2; }
    if [[ -z "$container" && -n "$device" ]]; then
        container="$(xcrun simctl get_app_container "$device" "$bundle_id" data 2>/dev/null || true)"
    fi
    if [[ -n "$container" ]]; then
        local documents="$container/Documents"
        for name in member-center-progress.txt member-center-smoke.txt 07-audit-results.txt; do
            [[ ! -f "$documents/$name" ]] || cp "$documents/$name" "$diagnostics/"
        done
        if [[ -d "$documents" ]]; then
            find "$documents" -maxdepth 1 -name '*.png' -exec cp {} "$diagnostics/" \;
        fi
        [[ ! -s "$documents/member-center-progress.txt" ]] || cat "$documents/member-center-progress.txt"
    fi
    local pid="$app_pid"
    if [[ -z "$pid" ]]; then
        pid="$(pgrep -f '/MemberCenterSmoke.app/MemberCenterSmoke' | head -n 1 || true)"
    fi
    if [[ -n "$pid" ]]; then
        run_bounded 15 sample "$pid" 3 -file "$diagnostics/thread-sample.txt" || true
    else
        printf 'MemberCenterSmoke process not found at failure\n' > "$diagnostics/thread-sample.txt"
    fi
    if [[ -n "$device" ]]; then
        run_bounded 20 xcrun simctl spawn "$device" launchctl list > "$diagnostics/processes.txt" 2>&1 || true
        run_bounded 25 xcrun simctl spawn "$device" log show --last 3m \
            --predicate 'process == "MemberCenterSmoke"' > "$diagnostics/app.log" 2>&1 || true
        [[ ! -s "$diagnostics/app.log" ]] || tail -n 60 "$diagnostics/app.log" >&2 || true
    fi
    for crash in "$HOME/Library/Logs/DiagnosticReports/"*MemberCenterSmoke*; do
        [[ -f "$crash" ]] && cp "$crash" "$diagnostics/" || true
    done
    printf 'Smoke diagnostics saved to %s\n' "$diagnostics" >&2
}
trap collect_failure EXIT

stage "Find iPhone simulator (runner architecture: $(uname -m))"
simctl_start=$SECONDS
if ! run_bounded 90 xcrun simctl list devices available -j > "$work/simctl-devices.json" 2> "$work/simctl-devices.stderr.log"; then
    stage "First simctl list timed out or failed after $((SECONDS - simctl_start))s; restarting CoreSimulatorService and retrying once"
    killall -9 com.apple.CoreSimulator.CoreSimulatorService 2>/dev/null || true
    sleep 2
    if ! run_bounded 90 xcrun simctl list devices available -j > "$work/simctl-devices.json" 2>> "$work/simctl-devices.stderr.log"; then
        stage "simctl device enumeration failed after $((SECONDS - simctl_start))s"
        cat "$work/simctl-devices.stderr.log" >&2 || true
        exit 1
    fi
fi
stage "simctl device enumeration completed in $((SECONDS - simctl_start))s"
device="$(python3 -c '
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
' < "$work/simctl-devices.json")"
stage "Resolve iPhoneSimulator SDK path"
if [[ -n "${DEVELOPER_DIR:-}" && -d "$DEVELOPER_DIR/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk" ]]; then
    simulator_sdk="$DEVELOPER_DIR/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk"
else
    simulator_sdk="$(run_bounded 90 xcrun --sdk iphonesimulator --show-sdk-path)"
fi
stage "Boot iPhone simulator in parallel with the test build"
run_bounded 300 xcrun simctl bootstatus "$device" -b > "$work/simulator-boot.log" 2>&1 &
boot_pid=$!

cd "$repo_root/WeChatPointsTweak"
mkdir -p "$work/objs"
sed -E '/^[[:space:]]*include[[:space:]]+/d' Makefile > "$work/smoke.mk"
cat >> "$work/smoke.mk" <<'MAKEFILE'

SMOKE_SRCS := $(WeChatMemberCenter_FILES) ../tools/MemberCenterSmoke.m
SMOKE_OBJS := $(patsubst %,$(OBJ_DIR)/%.o,$(subst /,__,$(subst ..,UP,$(SMOKE_SRCS))))

define SMOKE_COMPILE_RULE
$(OBJ_DIR)/$(subst /,__,$(subst ..,UP,$(1))).o: $(1)
	xcrun --sdk iphonesimulator clang -target "$(shell uname -m)-apple-ios14.0-simulator" \
		-isysroot "$(SIMULATOR_SDK)" $(WeChatMemberCenter_CFLAGS) -DWX_SMOKE_TEST=1 -O0 \
		-c $$< -o $$@
endef
$(foreach src,$(SMOKE_SRCS),$(eval $(call SMOKE_COMPILE_RULE,$(src))))

.PHONY: smoke-app
smoke-app: $(SMOKE_OBJS)
	xcrun --sdk iphonesimulator clang -target "$(shell uname -m)-apple-ios14.0-simulator" \
		-isysroot "$(SIMULATOR_SDK)" \
		$(SMOKE_OBJS) \
		$(foreach framework,$(WeChatMemberCenter_FRAMEWORKS),-framework $(framework)) \
		-o "$(SIMULATOR_EXE)"
MAKEFILE
stage "Compile the simulator test app"
jobs="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
run_bounded 510 make -j"$jobs" --no-print-directory -f "$work/smoke.mk" smoke-app \
    "OBJ_DIR=$work/objs" \
    "SIMULATOR_SDK=$simulator_sdk" \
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
    <key>UIApplicationSceneManifest</key>
    <dict>
        <key>UIApplicationSupportsMultipleScenes</key><false/>
        <key>UISceneConfigurations</key>
        <dict>
            <key>UIWindowSceneSessionRoleApplication</key>
            <array>
                <dict>
                    <key>UISceneConfigurationName</key><string>Default Configuration</string>
                    <key>UISceneDelegateClassName</key><string>MemberCenterSmokeSceneDelegate</string>
                </dict>
            </array>
        </dict>
    </dict>
</dict>
</plist>
PLIST

wait "$boot_pid" || { cat "$work/simulator-boot.log"; exit 1; }
stage "Install the test app"
xcrun simctl uninstall "$device" "$bundle_id" 2>/dev/null || true
xcrun simctl install "$device" "$bundle"
stage "Launch functional checks with ${#capture_names[@]} screenshots"
export SIMCTL_CHILD_MEMBER_CENTER_SMOKE_PREVIEWS="${capture_names[*]}"
launch_started=$SECONDS
xcrun simctl launch "$device" "$bundle_id" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN \
    > "$work/launch.out" 2> "$work/launch.err" &
launch_pid=$!
while kill -0 "$launch_pid" 2>/dev/null; do
    if (( SECONDS - launch_started >= 360 )); then
        stage "simctl launch timed out after 360s"
        kill -9 "$launch_pid" 2>/dev/null || true
        wait "$launch_pid" 2>/dev/null || true
        exit 124
    fi
    sleep 1
done
wait "$launch_pid"
launch_result="$(cat "$work/launch.out")"
printf '%s\n' "$launch_result"
if [[ "$launch_result" =~ :[[:space:]]+([0-9]+)$ ]]; then app_pid="${BASH_REMATCH[1]}"; fi
container="$(xcrun simctl get_app_container "$device" "$bundle_id" data)"
started=$SECONDS

documents="$container/Documents"
report="$documents/member-center-smoke.txt"
progress="$documents/member-center-progress.txt"
last_update=$SECONDS
last_progress=""
publish_progress() {
    if [[ -s "$progress" ]]; then
        snapshot="$(cat "$progress")"
        if [[ "$snapshot" != "$last_progress" ]]; then
            while IFS= read -r line; do
                if [[ -n "$line" ]]; then stage "App: $line"; fi
            done <<< "${snapshot#"$last_progress"}"
            last_progress="$snapshot"
            last_update=$SECONDS
        fi
    fi
}
while [[ ! -f "$report" ]]; do
    publish_progress
    if (( SECONDS - started >= 300 )); then
        stage "Test report timed out after 300s"
        exit 1
    fi
    if (( SECONDS - last_update >= 150 )); then
        stage "No test progress for 150s"
        exit 1
    fi
    sleep 2
done
publish_progress
cat "$report"
[[ "$(cat "$report")" == PASS ]] || exit 1
if [[ "$(grep -Ec 'Sales orders S[0-9]{2}-[a-z-]+ PASS' "$documents/member-center-progress.txt")" != 18 ]]; then
    stage "Expected all 18 sales order assertions in the smoke report"
    exit 1
fi
stage "Functional checks passed; collect previews"
mkdir -p "$previews"
for name in "${capture_names[@]}"; do
    if [[ ! -s "$documents/$name.png" ]]; then
        stage "Missing preview: $name.png"
        exit 1
    fi
    cp "$documents/$name.png" "$previews/"
done
cp "$report" "$documents/07-audit-results.txt" "$previews/"
cat "$documents/07-audit-results.txt"
stage "Simulator validation finished"

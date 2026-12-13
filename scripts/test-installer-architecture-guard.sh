#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
BUILD_SCRIPT="$ROOT/scripts/build-virtual-mic-driver-pkg.sh"
VERIFY_SCRIPT="$ROOT/scripts/verify-virtual-mic-driver-pkg.sh"
PREINSTALL="$ROOT/packaging/virtual-mic-driver/install/preinstall"
POSTINSTALL="$ROOT/packaging/virtual-mic-driver/install/postinstall"
SIRI_PREINSTALL="$ROOT/packaging/virtual-mic-driver/siri-remote/install/preinstall"
SIRI_POSTINSTALL="$ROOT/packaging/virtual-mic-driver/siri-remote/install/postinstall"
UNINSTALL_POSTINSTALL="$ROOT/packaging/virtual-mic-driver/uninstall/postinstall"
RESOURCES="$ROOT/packaging/virtual-mic-driver/distribution/Resources"
LOCK_TEST_DIR="$(/usr/bin/mktemp -d /private/tmp/remotemic-installer-signing-lock-test.XXXXXX)"
FAKE_PRODUCTSIGN="$LOCK_TEST_DIR/fake-productsign"
SIGN_LOG="$LOCK_TEST_DIR/sign.log"
SIGN_LOCK="$LOCK_TEST_DIR/installer-signing.lock"
COMPONENT_SIGN_MUTATION="$LOCK_TEST_DIR/component-sign-mutation.sh"
PRODUCT_SIGN_MUTATION="$LOCK_TEST_DIR/product-sign-mutation.sh"

extract_stage_block() {
  local script_file="$1"
  local stage_name="$2"
  /usr/bin/awk -v stage_name="$stage_name" '
    $0 ~ ("^run_release_stage " stage_name " ") { capture = 1 }
    capture { print }
    capture && NF == 0 { exit }
  ' "$script_file"
}

assert_unsigned_stage_block() {
  local script_file="$1"
  local stage_name="$2"
  local expected_tool="$3"
  local expected_output="$4"
  local stage_block
  stage_block="$(extract_stage_block "$script_file" "$stage_name")"
  if [[ -z "$stage_block" ]]; then
    print -u2 "missing release stage block: $stage_name"
    return 1
  fi
  if ! print -r -- "$stage_block" | /usr/bin/grep -Fq "$expected_tool"; then
    print -u2 "$stage_name does not call $expected_tool"
    return 1
  fi
  if ! print -r -- "$stage_block" | /usr/bin/grep -Fq "$expected_output"; then
    print -u2 "$stage_name does not write $expected_output"
    return 1
  fi
  if print -r -- "$stage_block" | \
      /usr/bin/grep -Eq '(^|[[:space:]])--sign([[:space:]]|$)'; then
    print -u2 "$stage_name must remain unsigned"
    return 1
  fi
}

mutate_stage_with_sign() {
  local source_script="$1"
  local stage_name="$2"
  local tool_name="$3"
  local destination_script="$4"
  /usr/bin/awk -v stage_name="$stage_name" -v tool_name="$tool_name" '
    $0 ~ ("^run_release_stage " stage_name " ") { capture = 1 }
    {
      print
      if (capture && !mutated && index($0, tool_name) != 0) {
        print "  --sign \"$INSTALLER_SIGNING_IDENTITY\" \\"
        mutated = 1
      }
    }
    END { if (!mutated) exit 1 }
  ' "$source_script" > "$destination_script"
}

for distribution in \
  "$ROOT/packaging/virtual-mic-driver/distribution/apple-silicon.xml" \
  "$ROOT/packaging/virtual-mic-driver/distribution/intel.xml"; do
  /usr/bin/xmllint --noout "$distribution"
  /usr/bin/grep -Fq 'hostArchitectures="arm64,x86_64"' "$distribution"
  /usr/bin/grep -Fq "system.sysctl('hw.optional.arm64')" "$distribution"
  /usr/bin/grep -Fq "my.result.type = 'Fatal'" "$distribution"
  /usr/bin/grep -Fq 'my.result.message = system.localizedString' "$distribution"
  /usr/bin/grep -Fq '<installation-check script="installationCheck()"/>' "$distribution"
  /usr/bin/grep -Fq '>RemoteMicComponent.pkg</pkg-ref>' "$distribution"
  /usr/bin/grep -Fq '>SiriRemoteComponent.pkg</pkg-ref>' "$distribution"
  /usr/bin/grep -Fq 'customize="always"' "$distribution"
  /usr/bin/grep -Fq 'id="siri-remote"' "$distribution"
  /usr/bin/grep -Fq 'function siriRemoteSupportWasPreviouslyInstalled()' "$distribution"
  /usr/bin/grep -Fq "my.target.receiptForIdentifier('com.hd838a.RemoteMic.siri-remote')" "$distribution"
  if /usr/bin/grep -Eq 'system\.files\.|allow-external-scripts="true"' "$distribution"; then
    print -u2 "Siri Remote detection must use Installer receipts without external-script access"
    exit 1
  fi
  /usr/bin/grep -Fq 'start_selected="siriRemoteSupportWasPreviouslyInstalled()"' "$distribution"
done

python3 - "$ROOT" <<'PY_SIRI_RECEIPT'
import pathlib, subprocess, sys, xml.etree.ElementTree as ET
root = pathlib.Path(sys.argv[1])
runner = r"""
const assert = require('node:assert/strict');
const vm = require('node:vm');
for (const [scenario, receipt, expected] of [
  ['fresh', null, false], ['installed', {version:'1.9.21'}, true],
  ['missing', undefined, false], ['no_target', null, false]]) {
  const context = { my: { target: scenario === 'no_target' ? null : {
    receiptForIdentifier(identifier) {
      assert.equal(identifier, 'com.hd838a.RemoteMic.siri-remote');
      return receipt;
    }
  } } };
  vm.createContext(context);
  vm.runInContext(process.argv[1], context);
  assert.equal(vm.runInContext('siriRemoteSupportWasPreviouslyInstalled()', context), expected);
}
"""
for variant in ['apple-silicon','intel']:
    script = ET.parse(root/'packaging/virtual-mic-driver/distribution'/f'{variant}.xml').findtext('script')
    subprocess.run(['node','-e',runner,script],check=True)
    print(f'SIRI RECEIPT PREDICATE PASS: {variant}')
PY_SIRI_RECEIPT

for strings_file in "$RESOURCES"/*.lproj/Localizable.strings; do
  /usr/bin/plutil -lint "$strings_file"
  /usr/bin/grep -Fq 'wrong_architecture_apple_silicon' "$strings_file"
  /usr/bin/grep -Fq 'wrong_architecture_intel' "$strings_file"
  /usr/bin/grep -Fq 'unsupported_system_apple_silicon' "$strings_file"
  /usr/bin/grep -Fq 'unsupported_system_intel' "$strings_file"
  /usr/bin/grep -Fq 'Intel' "$strings_file"
  /usr/bin/grep -Fq 'Apple Silicon' "$strings_file"
done

for package_script in "$PREINSTALL" "$POSTINSTALL" "$SIRI_PREINSTALL" "$SIRI_POSTINSTALL"; do
  /bin/zsh -n "$package_script"
  /usr/bin/grep -Fq '/usr/sbin/sysctl -in hw.optional.arm64' "$package_script"
  if /usr/bin/grep -Fq '/usr/bin/uname -m' "$package_script"; then
    print -u2 "installer script still relies on uname: $package_script"
    exit 1
  fi
done

for package_script in "$SIRI_PREINSTALL" "$SIRI_POSTINSTALL" "$UNINSTALL_POSTINSTALL"; do
  /usr/bin/grep -Fq 'com.hd838a.SayAll.AppleRemoteHCIService' "$package_script"
  /usr/bin/grep -Fq 'PrivilegedHelperTools' "$package_script"
  /usr/bin/grep -Fq 'LaunchDaemons' "$package_script"
done
/usr/bin/grep -Fq 'launchctl bootstrap system' "$SIRI_POSTINSTALL"
/usr/bin/grep -Fq 'launchctl bootout' "$SIRI_PREINSTALL"
/usr/bin/grep -Fq 'launchctl bootout' "$UNINSTALL_POSTINSTALL"
/usr/bin/grep -Fq -- '--restore' "$SIRI_PREINSTALL"
/usr/bin/grep -Fq -- '--restore' "$UNINSTALL_POSTINSTALL"
/usr/bin/grep -Fq 'APP_DESTINATION=' "$POSTINSTALL"
if /usr/bin/grep -Eq 'HCI_SERVICE_DESTINATION=|HCI_SERVICE_PLIST=|launchctl bootstrap|launchctl bootout' \
    "$PREINSTALL" "$POSTINSTALL"; then
  print -u2 "base component scripts must not install or bootstrap Siri Remote system service"
  exit 1
fi
/usr/bin/grep -Fq 'queue_owned_hci_service' "$UNINSTALL_POSTINSTALL"
# 历史版本兼容：新增 App 身份不得删除旧路径或旧 Bundle ID。
for app_destination in 'Applications/SayAll.app' 'Applications/Remote Mic.app' 'Applications/无线麦.app'; do
  /usr/bin/grep -Fq "$app_destination" "$UNINSTALL_POSTINSTALL"
done
/usr/bin/grep -Fq 'BUNDLE_IDENTIFIER="com.hd838a.RemoteMic"' "$UNINSTALL_POSTINSTALL"
/usr/bin/grep -Fq 'SIRI_REMOTE_PACKAGE_ID="com.hd838a.RemoteMic.siri-remote"' \
  "$UNINSTALL_POSTINSTALL"
/usr/bin/grep -Fq -- '--forget' "$UNINSTALL_POSTINSTALL"
/usr/bin/grep -Fq 'persistent-apps' "$UNINSTALL_POSTINSTALL"
/usr/bin/grep -Fq '/usr/bin/killall Dock' "$UNINSTALL_POSTINSTALL"
/usr/bin/grep -Fq 'cleanup_siri_receipt' "$UNINSTALL_POSTINSTALL"
/usr/bin/grep -Fq 'cleanup_dock_tiles' "$UNINSTALL_POSTINSTALL"
if /usr/bin/grep -Eq 'Library/Preferences|Library/Logs' "$UNINSTALL_POSTINSTALL"; then
  print -u2 "uninstaller must not target app preferences or logs"
  exit 1
fi
if /usr/bin/grep -Eq '(/bin/)?rm([[:space:]]|$)|unlink|find[[:space:]].*-delete' \
    "$PREINSTALL" "$POSTINSTALL" "$UNINSTALL_POSTINSTALL"; then
  print -u2 "installer scripts must never permanently delete HCI or driver files"
  exit 1
fi

/usr/bin/grep -Fq '/usr/bin/productbuild' "$BUILD_SCRIPT"
/usr/bin/grep -Fq 'COMPONENT_PLIST=' "$BUILD_SCRIPT"
/usr/bin/grep -Fq '/usr/bin/pkgbuild' "$BUILD_SCRIPT"
/usr/bin/grep -Fq -- '--analyze' "$BUILD_SCRIPT"
/usr/bin/grep -Fq 'BundleIsRelocatable false' "$BUILD_SCRIPT"
/usr/bin/grep -Fq 'BundleIsRelocatable bool false' "$BUILD_SCRIPT"
/usr/bin/grep -Fq 'Applications/SayAll.app' "$BUILD_SCRIPT"
/usr/bin/grep -Fq 'SIRI_REMOTE_COMPONENT_PACKAGE=' "$BUILD_SCRIPT"
/usr/bin/grep -Fq 'UNSIGNED_INSTALL_PACKAGE=' "$BUILD_SCRIPT"
/usr/bin/grep -Fq 'installer-signing-probe-productsign' "$BUILD_SCRIPT"
/usr/bin/grep -Fq 'run_locked_productsign installer-productsign' "$BUILD_SCRIPT"
/usr/bin/grep -Fq 'plutil -insert PackageBuild -string "$BUILD"' "$BUILD_SCRIPT"
/usr/bin/grep -Fq 'Siri Remote helper is missing from the release App' "$BUILD_SCRIPT"
/usr/bin/grep -Fq '/usr/bin/lockf -k -t "$INSTALLER_SIGNING_LOCK_TIMEOUT_SECONDS"' \
  "$BUILD_SCRIPT"
if /usr/bin/grep -Fq 'INSTALL_COMPONENT_SIGNING_ARGS' "$BUILD_SCRIPT"; then
  print -u2 "component package must remain unsigned inside the final product archive"
  exit 1
fi
assert_unsigned_stage_block \
  "$BUILD_SCRIPT" installer-component-pkgbuild /usr/bin/pkgbuild \
  '"$INSTALL_COMPONENT_PACKAGE"'
assert_unsigned_stage_block \
  "$BUILD_SCRIPT" siri-remote-component-pkgbuild /usr/bin/pkgbuild \
  '"$SIRI_REMOTE_COMPONENT_PACKAGE"'
assert_unsigned_stage_block \
  "$BUILD_SCRIPT" installer-productbuild /usr/bin/productbuild \
  '"$UNSIGNED_INSTALL_PACKAGE"'

mutate_stage_with_sign \
  "$BUILD_SCRIPT" installer-component-pkgbuild /usr/bin/pkgbuild \
  "$COMPONENT_SIGN_MUTATION"
/bin/zsh -n "$COMPONENT_SIGN_MUTATION"
if assert_unsigned_stage_block \
    "$COMPONENT_SIGN_MUTATION" installer-component-pkgbuild /usr/bin/pkgbuild \
    '"$INSTALL_COMPONENT_PACKAGE"' \
    > "$LOCK_TEST_DIR/component-sign-mutation.log" 2>&1; then
  print -u2 "component package mutation unexpectedly accepted --sign"
  exit 1
fi
/usr/bin/grep -Fq 'installer-component-pkgbuild must remain unsigned' \
  "$LOCK_TEST_DIR/component-sign-mutation.log"

mutate_stage_with_sign \
  "$BUILD_SCRIPT" installer-productbuild /usr/bin/productbuild \
  "$PRODUCT_SIGN_MUTATION"
/bin/zsh -n "$PRODUCT_SIGN_MUTATION"
if assert_unsigned_stage_block \
    "$PRODUCT_SIGN_MUTATION" installer-productbuild /usr/bin/productbuild \
    '"$UNSIGNED_INSTALL_PACKAGE"' \
    > "$LOCK_TEST_DIR/product-sign-mutation.log" 2>&1; then
  print -u2 "Distribution product mutation unexpectedly accepted --sign"
  exit 1
fi
/usr/bin/grep -Fq 'installer-productbuild must remain unsigned' \
  "$LOCK_TEST_DIR/product-sign-mutation.log"
/usr/bin/grep -Fq '/usr/sbin/installer -showChoicesXML' "$VERIFY_SCRIPT"
/usr/bin/grep -Fq 'wrong-architecture product package unexpectedly passed Installer evaluation' \
  "$VERIFY_SCRIPT"
/usr/bin/grep -Fq 'Status: no signature' "$VERIFY_SCRIPT"
/usr/bin/grep -Fq 'The deployable outer product archive is the Installer trust boundary.' \
  "$VERIFY_SCRIPT"
/usr/bin/grep -Fq '/usr/sbin/spctl -a -vv -t install "$PACKAGE"' "$VERIFY_SCRIPT"

{
  print '#!/bin/zsh'
  print 'set -euo pipefail'
  print 'lane="$1"'
  print 'print -r -- "start:$lane" >> "$FAKE_SIGN_LOG"'
  print '/bin/sleep 0.3'
  print 'print -r -- "end:$lane" >> "$FAKE_SIGN_LOG"'
} > "$FAKE_PRODUCTSIGN"
/bin/chmod 755 "$FAKE_PRODUCTSIGN"
: > "$SIGN_LOG"

FAKE_SIGN_LOG="$SIGN_LOG" /usr/bin/lockf -k -t 5 \
  "$SIGN_LOCK" "$FAKE_PRODUCTSIGN" apple-silicon &
apple_sign_pid=$!
FAKE_SIGN_LOG="$SIGN_LOG" /usr/bin/lockf -k -t 5 \
  "$SIGN_LOCK" "$FAKE_PRODUCTSIGN" intel &
intel_sign_pid=$!
wait "$apple_sign_pid"
wait "$intel_sign_pid"

sign_events=("${(@f)$(<"$SIGN_LOG")}")
if (( ${#sign_events[@]} != 4 )); then
  print -u2 "unexpected Installer signing lock event count"
  exit 1
fi
first_lane="${sign_events[1]#start:}"
second_lane="${sign_events[3]#start:}"
test "${sign_events[2]}" = "end:$first_lane"
test "${sign_events[4]}" = "end:$second_lane"
test "$first_lane" != "$second_lane"

"$ROOT/scripts/test-uninstaller-cleanup.sh"

print "INSTALLER ARCHITECTURE GUARD TEST PASS"

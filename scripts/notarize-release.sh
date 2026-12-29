#!/bin/zsh
set -euo pipefail
umask 022

ROOT="${0:A:h:h}"

# 发布基线门禁：Draft / Pre-release 只能从最新 origin/main（外加允许的打包提交）构建。
# 2026-11-05 的 284 从旧功能分支打出，包比 main 落后 11 个合并，说明却写着 main 的 SHA。
# RELEASE_BASELINE_CHECK=0 只给脚本自身的回归测试用，发布候选不得关闭。
if [[ "${RELEASE_BASELINE_CHECK:-1}" == "1" ]]; then
  baseline_args=()
  if [[ -n "${RELEASE_BASELINE_REF:-}" ]]; then
    baseline_args+=(--base "$RELEASE_BASELINE_REF")
  elif [[ -n "${EXPECTED_COMMIT:-}" ]]; then
    # CI 的源码是 dispatch 指定的精确提交，祖先关系由 verify-public-release-source.sh 校验。
    # dispatch 之后 main 可能前进，若仍按 origin/main 判定会被误判成「落后 main」。
    baseline_args+=(--base "$EXPECTED_COMMIT")
  fi
  for required_commit in ${=RELEASE_BASELINE_REQUIRE:-}; do
    baseline_args+=(--require "$required_commit")
  done
  "$ROOT/scripts/verify-release-baseline.sh" "${baseline_args[@]}"
else
  print -u2 "WARNING: release baseline check disabled (RELEASE_BASELINE_CHECK=0); never use this for a release candidate"
fi

process_finished() {
  local target_pid="$1"
  local process_state
  if ! /bin/kill -0 "$target_pid" 2>/dev/null; then
    return 0
  fi
  process_state="$(/bin/ps -o stat= -p "$target_pid" 2>/dev/null | /usr/bin/tr -d ' ' || true)"
  [[ -z "$process_state" || "$process_state" == Z* ]]
}

# Sparkle native phased rollout: seconds between the 7 update groups; 0 disables.
SPARKLE_PHASED_ROLLOUT_INTERVAL="${SPARKLE_PHASED_ROLLOUT_INTERVAL:-86400}"
if ! [[ "$SPARKLE_PHASED_ROLLOUT_INTERVAL" =~ ^(0|[1-9][0-9]{0,17})$ ]]; then
  print -u2 "SPARKLE_PHASED_ROLLOUT_INTERVAL must be a non-negative integer number of seconds that fits in a 64-bit integer"
  exit 1
fi
export SPARKLE_PHASED_ROLLOUT_INTERVAL

# Both architectures use the same single-lane signing and notarization path.
# `--private-draft` is the fast internal path: both architectures are built by
# default, no DMG is produced or uploaded, and the uninstaller package is not
# notarized because it is never uploaded. `--include-intel` is accepted for
# backward compatibility and is a no-op.
run_multi=0
private_draft=0
case "${1:-}" in
  --all)
    run_multi=1
    shift
    ;;
  --private-draft)
    run_multi=1
    private_draft=1
    shift
    if [[ "${1:-}" == --include-intel ]]; then
      shift
    fi
    ;;
  --include-intel)
    print -u2 -- "--include-intel requires --private-draft"
    exit 1
    ;;
esac

if (( run_multi == 1 )); then
  if [[ "$#" -ne 0 ]]; then
    print -u2 "usage: $0 [--all | --private-draft [--include-intel]]"
    exit 1
  fi
  if (( private_draft == 1 )); then
    export PRIVATE_DRAFT_SKIP_UNINSTALLER_NOTARIZATION="${PRIVATE_DRAFT_SKIP_UNINSTALLER_NOTARIZATION:-1}"
    export PRIVATE_DRAFT_SKIP_DMG="${PRIVATE_DRAFT_SKIP_DMG:-1}"
    export GENERATE_SPARKLE_UPDATE="${GENERATE_SPARKLE_UPDATE:-0}"
    export PARALLEL_RELEASE_VARIANTS="${PARALLEL_RELEASE_VARIANTS:-1}"
    run_variants=(apple-silicon intel)
  else
    run_variants=(apple-silicon intel)
  fi
  GENERATE_SPARKLE_UPDATE="${GENERATE_SPARKLE_UPDATE:-1}"
  if [[ "$GENERATE_SPARKLE_UPDATE" == "1" && ${#run_variants[@]} -ne 2 ]]; then
    print -u2 "Sparkle update generation requires both Apple Silicon and Intel variants"
    exit 1
  fi
  PARALLEL_RELEASE_VARIANTS="${PARALLEL_RELEASE_VARIANTS:-0}"
  RELEASE_VARIANT_RUNNER="${RELEASE_VARIANT_RUNNER:-$ROOT/scripts/notarize-release.sh}"
  RELEASE_STAGE_TIMEOUTS="${RELEASE_STAGE_TIMEOUTS:-0}"
  RELEASE_VARIANT_TIMEOUT_SECONDS="${RELEASE_VARIANT_TIMEOUT_SECONDS:-1140}"
  RELEASE_STAGE_RUNNER="$ROOT/scripts/run-release-stage.sh"
  # 并行模式下两条 lane 的输出会交错，失败时无法判断是哪条 lane 出的问题。
  # 每条 lane 额外写一份独立日志（实时输出照旧），退出码仍取 lane 本身。
  RELEASE_VARIANT_LOG_DIR="${RELEASE_VARIANT_LOG_DIR:-$ROOT/.build/release-logs}"

  case "$PARALLEL_RELEASE_VARIANTS" in
    0|1) ;;
    *) print -u2 "PARALLEL_RELEASE_VARIANTS must be 0 or 1"; exit 1 ;;
  esac
  case "$RELEASE_STAGE_TIMEOUTS" in
    0|1) ;;
    *) print -u2 "RELEASE_STAGE_TIMEOUTS must be 0 or 1"; exit 1 ;;
  esac
  case "$GENERATE_SPARKLE_UPDATE" in
    0|1) ;;
    *) print -u2 "GENERATE_SPARKLE_UPDATE must be 0 or 1"; exit 1 ;;
  esac
  if [[ ! -x "$RELEASE_VARIANT_RUNNER" ]]; then
    print -u2 "release variant runner is not executable: $RELEASE_VARIANT_RUNNER"
    exit 1
  fi
  if [[ "$RELEASE_STAGE_TIMEOUTS" == "1" && ! -x "$RELEASE_STAGE_RUNNER" ]]; then
    print -u2 "release stage runner is unavailable"
    exit 1
  fi

  run_variant() {
    local variant="$1"
    # 父进程已经跑过基线门禁；两条 lane 并行时各自 fetch 会争 FETCH_HEAD 锁。
    if [[ "$RELEASE_STAGE_TIMEOUTS" == "1" ]]; then
      "$RELEASE_STAGE_RUNNER" "$variant" signed-variant \
        "$RELEASE_VARIANT_TIMEOUT_SECONDS" -- \
        env RELEASE_VARIANT="$variant" RELEASE_BASELINE_CHECK=0 "$RELEASE_VARIANT_RUNNER"
    else
      RELEASE_VARIANT="$variant" RELEASE_BASELINE_CHECK=0 "$RELEASE_VARIANT_RUNNER"
    fi
  }

  start_variant() {
    local variant="$1"
    local lane_log="$RELEASE_VARIANT_LOG_DIR/$variant.log"
    /bin/mkdir -p "$RELEASE_VARIANT_LOG_DIR"
    # `> >(...)` 让子进程的退出码原样传回 `wait`，`tee` 只做副本，不吞状态。
    if [[ "$RELEASE_STAGE_TIMEOUTS" == "1" ]]; then
      {
        "$RELEASE_STAGE_RUNNER" "$variant" signed-variant \
          "$RELEASE_VARIANT_TIMEOUT_SECONDS" -- \
          env RELEASE_VARIANT="$variant" "$RELEASE_VARIANT_RUNNER"
      } > >(/usr/bin/tee -a "$lane_log") 2>&1 &
    else
      {
        RELEASE_VARIANT="$variant" "$RELEASE_VARIANT_RUNNER"
      } > >(/usr/bin/tee -a "$lane_log") 2>&1 &
    fi
    REPLY=$!
  }

  dump_variant_log() {
    local variant="$1"
    local lane_log="$RELEASE_VARIANT_LOG_DIR/$variant.log"
    [[ -f "$lane_log" ]] || return 0
    print -u2 "RELEASE VARIANT LOG TAIL variant=$variant file=$lane_log"
    /usr/bin/tail -n 40 "$lane_log" >&2
  }


  stop_variant_job() {
    local target_pid="$1"
    local variant="$2"
    local attempt
    print -u2 "RELEASE VARIANT CANCEL variant=$variant"
    /bin/kill -TERM "$target_pid" 2>/dev/null || true
    for attempt in {1..30}; do
      /bin/kill -0 "$target_pid" 2>/dev/null || break
      /bin/sleep 0.1
    done
    /bin/kill -KILL "$target_pid" 2>/dev/null || true
    wait "$target_pid" 2>/dev/null || true
  }

  if [[ "$PARALLEL_RELEASE_VARIANTS" == "1" && ${#run_variants[@]} -gt 1 ]]; then
    # 上一轮的 lane 日志不能混进本轮，先清空再起 lane。
    /bin/mkdir -p "$RELEASE_VARIANT_LOG_DIR"
    for variant in "${run_variants[@]}"; do
      : > "$RELEASE_VARIANT_LOG_DIR/$variant.log"
    done
    print "RELEASE VARIANT LOG DIR: $RELEASE_VARIANT_LOG_DIR"
    typeset -A variant_pids
    typeset -A variant_done
    for variant in "${run_variants[@]}"; do
      start_variant "$variant"
      variant_pids[$variant]="$REPLY"
      variant_done[$variant]=0
    done
    remaining=${#run_variants[@]}
    while (( remaining > 0 )); do
      for variant in "${run_variants[@]}"; do
        (( variant_done[$variant] == 0 )) || continue
        variant_pid="${variant_pids[$variant]}"
        if process_finished "$variant_pid"; then
          if wait "$variant_pid"; then variant_status=0; else variant_status=$?; fi
          variant_done[$variant]=1
          remaining=$(( remaining - 1 ))
          if (( variant_status != 0 )); then
            for other_variant in "${run_variants[@]}"; do
              (( variant_done[$other_variant] == 0 )) || continue
              stop_variant_job "${variant_pids[$other_variant]}" "$other_variant"
            done
            print -u2 "parallel signed release variant packaging failed: $variant exit=$variant_status"
            dump_variant_log "$variant"
            exit 1
          fi
        fi
      done
      if (( remaining > 0 )); then
        /bin/sleep 0.2
      fi
    done
  else
    for variant in "${run_variants[@]}"; do
      run_variant "$variant"
    done
  fi

  if [[ "$GENERATE_SPARKLE_UPDATE" == "1" ]]; then
    VERSION="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - \
      "$ROOT/Resources/Info.plist")"
    BUILD="$(/usr/bin/plutil -extract CFBundleVersion raw -o - \
      "$ROOT/Resources/Info.plist")"
    /usr/bin/cmp -s \
      "$ROOT/dist/SayAll-$VERSION-$BUILD.zh.txt" \
      "$ROOT/dist/intel/SayAll-$VERSION-$BUILD-Intel.zh.txt"
    /usr/bin/cmp -s \
      "$ROOT/dist/SayAll-$VERSION-$BUILD.en.txt" \
      "$ROOT/dist/intel/SayAll-$VERSION-$BUILD-Intel.en.txt"
    /usr/bin/grep -Fq \
      "SayAll-$VERSION-$BUILD.zh.txt" \
      "$ROOT/dist/intel/appcast-intel.xml"
    /usr/bin/grep -Fq \
      "SayAll-$VERSION-$BUILD.en.txt" \
      "$ROOT/dist/intel/appcast-intel.xml"
    if /usr/bin/grep -Fq "SayAll-$VERSION-$BUILD-Intel.zh.txt" \
        "$ROOT/dist/intel/appcast-intel.xml" || \
       /usr/bin/grep -Fq "SayAll-$VERSION-$BUILD-Intel.en.txt" \
        "$ROOT/dist/intel/appcast-intel.xml"; then
      print -u2 "Intel appcast must reuse the shared localized release notes"
      exit 1
    fi
  fi

  print "SIGNED MACOS RELEASE VARIANTS PASS"

  exit 0
fi
source "$ROOT/scripts/release-variant.sh"
OUTPUT_DIR="$RELEASE_OUTPUT_DIR"
PLIST="$ROOT/Resources/Info.plist"
DISPLAY_NAME="SayAll"
VERSION="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$PLIST")"
BUILD="$(/usr/bin/plutil -extract CFBundleVersion raw -o - "$PLIST")"
RELEASE_TAG="${RELEASE_TAG:-v$VERSION}"
APP="$OUTPUT_DIR/$DISPLAY_NAME.app"
INSTALL_PACKAGE="$OUTPUT_DIR/$RELEASE_INSTALL_PACKAGE_NAME"
UNINSTALL_PACKAGE="$OUTPUT_DIR/$RELEASE_UNINSTALL_PACKAGE_NAME"
DMG="$OUTPUT_DIR/SayAll-$VERSION-$BUILD$RELEASE_ASSET_SUFFIX.dmg"
UPDATE_ZIP="$OUTPUT_DIR/SayAll-$VERSION-$BUILD$RELEASE_ASSET_SUFFIX.zip"
APPCAST="$OUTPUT_DIR/$RELEASE_APPCAST_NAME"
ZH_RELEASE_NOTES="$OUTPUT_DIR/SayAll-$VERSION-$BUILD$RELEASE_ASSET_SUFFIX.zh.txt"
EN_RELEASE_NOTES="$OUTPUT_DIR/SayAll-$VERSION-$BUILD$RELEASE_ASSET_SUFFIX.en.txt"
PUBLISHED_ZH_NOTES_BASENAME="SayAll-$VERSION-$BUILD.zh.txt"
PUBLISHED_EN_NOTES_BASENAME="SayAll-$VERSION-$BUILD.en.txt"
ZIP_BASENAME="${UPDATE_ZIP:t}"
CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:?Set CODE_SIGN_IDENTITY to a Developer ID Application identity}"
INSTALLER_SIGNING_IDENTITY="${INSTALLER_SIGNING_IDENTITY:?Set INSTALLER_SIGNING_IDENTITY to a Developer ID Installer identity}"
GENERATE_SPARKLE_UPDATE="${GENERATE_SPARKLE_UPDATE:-1}"
SPARKLE_PRIVATE_KEY_FILE="${SPARKLE_PRIVATE_KEY_FILE:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-RemoteMic-notary}"
NOTARY_KEYCHAIN="${NOTARY_KEYCHAIN:-}"
EXPECTED_DEVELOPER_TEAM_ID="${EXPECTED_DEVELOPER_TEAM_ID:-L3QHLDRPAY}"
PARALLEL_PACKAGE_NOTARIZATION="${PARALLEL_PACKAGE_NOTARIZATION:-0}"
PRIVATE_DRAFT_SKIP_UNINSTALLER_NOTARIZATION="${PRIVATE_DRAFT_SKIP_UNINSTALLER_NOTARIZATION:-0}"
PRIVATE_DRAFT_SKIP_DMG="${PRIVATE_DRAFT_SKIP_DMG:-0}"
RELEASE_STAGE_TIMEOUTS="${RELEASE_STAGE_TIMEOUTS:-0}"
RELEASE_NOTARY_TIMEOUT_SECONDS="${RELEASE_NOTARY_TIMEOUT_SECONDS:-600}"
RELEASE_STAPLE_TIMEOUT_SECONDS="${RELEASE_STAPLE_TIMEOUT_SECONDS:-45}"
RELEASE_CODESIGN_TIMEOUT_SECONDS="${RELEASE_CODESIGN_TIMEOUT_SECONDS:-45}"
RELEASE_VERIFY_TIMEOUT_SECONDS="${RELEASE_VERIFY_TIMEOUT_SECONDS:-60}"
# Both architectures can incur a cold SwiftPM dependency build and dSYM
# generation. A 600s limit still clipped valid cold builds on hosted runners;
# 750s keeps the child budget below the 900s app-build envelope while leaving
# room for compile-time variance.
RELEASE_SWIFT_BUILD_TIMEOUT_SECONDS="${RELEASE_SWIFT_BUILD_TIMEOUT_SECONDS:-750}"
# The app-build envelope wraps the cold Swift build. Keep it above the Swift
# budget so the outer timer cannot kill a valid build before the inner budget.
RELEASE_APP_BUILD_TIMEOUT_SECONDS="${RELEASE_APP_BUILD_TIMEOUT_SECONDS:-900}"
RELEASE_STAGE_RUNNER="$ROOT/scripts/run-release-stage.sh"
PRIVATE_PRODUCTION_ENV="$ROOT/Apps/MobileWeb/.private/production.env"
CDN_DOWNLOAD_PREFIX="${RELEASE_DOWNLOAD_PREFIX:-https://download.sayall.app/mac/releases/$RELEASE_TAG/}"
RELEASE_PAGE="${RELEASE_PAGE_URL:-https://github.com/HD838A/remote-mic-app/releases/tag/$RELEASE_TAG}"
# Build caches are keyed by product source, not by the packaging Build number.
# Version/build only live in Info.plist and are injected after the Swift build,
# so a new packaging worktree for the same main source can reuse compiled
# objects instead of paying for another cold build.
RELEASE_CACHE_SOURCE_KEY="${SAYALL_RELEASE_CACHE_SOURCE_KEY:-}"
if [[ -z "$RELEASE_CACHE_SOURCE_KEY" ]]; then
  if [[ -n "${EXPECTED_COMMIT:-}" ]]; then
    RELEASE_CACHE_SOURCE_KEY="$EXPECTED_COMMIT"
  elif git -C "$ROOT" merge-base --is-ancestor origin/main HEAD 2>/dev/null; then
    RELEASE_CACHE_SOURCE_KEY="$(git -C "$ROOT" rev-parse origin/main)"
  else
    RELEASE_CACHE_SOURCE_KEY="$(git -C "$ROOT" rev-parse HEAD)"
  fi
fi
[[ "$RELEASE_CACHE_SOURCE_KEY" =~ ^[0-9a-f]{40}$ ]] || {
  print -u2 "release build cache source key must be a full 40-character SHA"
  exit 1
}
DEFAULT_RELEASE_BUILD_SCRATCH_PATH="/private/tmp/remote-mic-swiftpm/$RELEASE_CACHE_SOURCE_KEY/$RELEASE_VARIANT-sayall-ai-macro-platform"
DEFAULT_RELEASE_BUILD_CACHE_PATH="/private/tmp/remote-mic-swiftpm-cache/$RELEASE_CACHE_SOURCE_KEY/$RELEASE_VARIANT-sayall-ai-macro-platform"
RELEASE_BUILD_SCRATCH_PATH="${REMOTE_MIC_BUILD_SCRATCH_PATH:-$DEFAULT_RELEASE_BUILD_SCRATCH_PATH}"
RELEASE_BUILD_CACHE_PATH="${REMOTE_MIC_BUILD_CACHE_PATH:-$DEFAULT_RELEASE_BUILD_CACHE_PATH}"
GENERATE_APPCAST="$RELEASE_BUILD_SCRATCH_PATH/artifacts/sparkle/Sparkle/bin/generate_appcast"
SIGN_UPDATE="$RELEASE_BUILD_SCRATCH_PATH/artifacts/sparkle/Sparkle/bin/sign_update"

if [[ "$#" -ne 0 ]]; then
  print -u2 "usage: CODE_SIGN_IDENTITY=... INSTALLER_SIGNING_IDENTITY=... SPARKLE_PRIVATE_KEY_FILE=... $0"
  exit 1
fi
if [[ "$EXPECTED_DEVELOPER_TEAM_ID" != "L3QHLDRPAY" ]]; then
  print -u2 "refusing to release for an unexpected Apple Developer Team"
  exit 1
fi
case "$PARALLEL_PACKAGE_NOTARIZATION" in
  0|1) ;;
  *) print -u2 "PARALLEL_PACKAGE_NOTARIZATION must be 0 or 1"; exit 1 ;;
esac
case "$PRIVATE_DRAFT_SKIP_UNINSTALLER_NOTARIZATION" in
  0|1) ;;
  *) print -u2 "PRIVATE_DRAFT_SKIP_UNINSTALLER_NOTARIZATION must be 0 or 1"; exit 1 ;;
esac
case "$PRIVATE_DRAFT_SKIP_DMG" in
  0|1) ;;
  *) print -u2 "PRIVATE_DRAFT_SKIP_DMG must be 0 or 1"; exit 1 ;;
esac
case "$GENERATE_SPARKLE_UPDATE" in
  0|1) ;;
  *) print -u2 "GENERATE_SPARKLE_UPDATE must be 0 or 1"; exit 1 ;;
esac
case "$RELEASE_STAGE_TIMEOUTS" in
  0|1) ;;
  *) print -u2 "RELEASE_STAGE_TIMEOUTS must be 0 or 1"; exit 1 ;;
esac
if [[ "$RELEASE_STAGE_TIMEOUTS" == "1" && ! -x "$RELEASE_STAGE_RUNNER" ]]; then
  print -u2 "release stage runner is unavailable"
  exit 1
fi
if ! print -r -- "$RELEASE_TAG" | rg -q '^v[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$'; then
  print -u2 "RELEASE_TAG must be a version tag such as v1.5.0 or v1.5.0-rc.1"
  exit 1
fi
if [[ "$CODE_SIGN_IDENTITY" != "Developer ID Application: "* ]]; then
  print -u2 "CODE_SIGN_IDENTITY must name a Developer ID Application identity"
  exit 1
fi
if [[ "$INSTALLER_SIGNING_IDENTITY" != "Developer ID Installer: "* ]]; then
  print -u2 "INSTALLER_SIGNING_IDENTITY must name a Developer ID Installer identity"
  exit 1
fi
if [[ "$GENERATE_SPARKLE_UPDATE" == "1" && ! -r "$SPARKLE_PRIVATE_KEY_FILE" ]]; then
  print -u2 "SPARKLE_PRIVATE_KEY_FILE is not readable"
  exit 1
fi
if [[ -z "${REMOTE_WEB_RELAY_URL:-}" && -r "$PRIVATE_PRODUCTION_ENV" ]]; then
  REMOTE_WEB_RELAY_URL="$(/usr/bin/sed -n 's/^REMOTE_WEB_RELAY_URL=//p' \
    "$PRIVATE_PRODUCTION_ENV" | /usr/bin/tail -n 1)"
fi
if [[ -z "${EARLY_ACCESS_SERVICE_URL:-}" && -r "$PRIVATE_PRODUCTION_ENV" ]]; then
  EARLY_ACCESS_SERVICE_URL="$(/usr/bin/sed -n 's/^EARLY_ACCESS_SERVICE_URL=//p' \
    "$PRIVATE_PRODUCTION_ENV" | /usr/bin/tail -n 1)"
fi
if [[ "${REMOTE_WEB_RELAY_URL:-}" != wss://?*/ws ]]; then
  print -u2 "REMOTE_WEB_RELAY_URL must be a production wss:// URL ending in /ws"
  exit 1
fi
if ! print -r -- "${EARLY_ACCESS_SERVICE_URL:-}" | rg -q '^https://[^/?#]+/?$'; then
  print -u2 "EARLY_ACCESS_SERVICE_URL must be a production root HTTPS URL"
  exit 1
fi
for command in codesign ditto security xcrun; do
  command -v "$command" >/dev/null 2>&1 || {
    print -u2 "Missing required command: $command"
    exit 1
  }
done
NOTARY_KEYCHAIN_ARGS=()
if [[ -n "$NOTARY_KEYCHAIN" ]]; then
  test -f "$NOTARY_KEYCHAIN"
  NOTARY_KEYCHAIN_ARGS=(--keychain "$NOTARY_KEYCHAIN")
fi
if ! security find-identity -v -p codesigning | rg -Fq "\"$CODE_SIGN_IDENTITY\""; then
  print -u2 "Developer ID Application identity is unavailable in the local keychain"
  exit 1
fi
if ! security find-identity -v -p basic | rg -Fq "\"$INSTALLER_SIGNING_IDENTITY\""; then
  print -u2 "Developer ID Installer identity is unavailable in the local keychain"
  exit 1
fi

WORK_DIR="$(/usr/bin/mktemp -d /private/tmp/remotemic-notarize-release.XXXXXX)"
APP_NOTARY_ZIP="$WORK_DIR/SayAll-$VERSION-$BUILD$RELEASE_ASSET_SUFFIX-notarization.zip"
SPARKLE_ARCHIVES="$WORK_DIR/sparkle-archives"
ZH_NOTES_BASENAME="${ZH_RELEASE_NOTES:t}"
EN_NOTES_BASENAME="${EN_RELEASE_NOTES:t}"

cleanup() {
  local user_home trash_directory trash_destination
  case "$WORK_DIR" in
    /private/tmp/remotemic-notarize-release.*)
      user_home="$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory | awk '{print $2}')"
      trash_directory="$user_home/.Trash"
      trash_destination="$trash_directory/${WORK_DIR:t}.notarize-release.$(date -u +%Y%m%dT%H%M%SZ).$$"
      if [[ -d "$trash_directory" && ! -e "$trash_destination" ]] && \
          /bin/mv -n -- "$WORK_DIR" "$trash_destination"; then
        print "NOTARIZATION WORKSPACE MOVED TO TRASH: $trash_destination"
      else
        print -u2 "NOTARIZATION WORKSPACE PRESERVED: $WORK_DIR"
      fi
      ;;
    *) print -u2 "refusing to clean unexpected notarization work path: $WORK_DIR" ;;
  esac
}
trap cleanup EXIT

run_release_stage() {
  local stage="$1"
  local timeout_seconds="$2"
  shift 2
  if [[ "$RELEASE_STAGE_TIMEOUTS" == "1" ]]; then
    "$RELEASE_STAGE_RUNNER" "$RELEASE_VARIANT" "$stage" "$timeout_seconds" -- "$@"
  else
    "$@"
  fi
}

notarize() {
  local stage="$1"
  local artifact="$2"
  run_release_stage "$stage" "$RELEASE_NOTARY_TIMEOUT_SECONDS" \
    xcrun notarytool submit "$artifact" \
      --keychain-profile "$NOTARY_PROFILE" \
      "${NOTARY_KEYCHAIN_ARGS[@]}" \
      --wait
}

staple_and_validate() {
  local stage_prefix="$1"
  local artifact="$2"
  run_release_stage "$stage_prefix-staple" "$RELEASE_STAPLE_TIMEOUT_SECONDS" \
    xcrun stapler staple "$artifact"
  run_release_stage "$stage_prefix-staple-validate" "$RELEASE_STAPLE_TIMEOUT_SECONDS" \
    xcrun stapler validate "$artifact"
}

start_notarize() {
  local stage="$1"
  local artifact="$2"
  if [[ "$RELEASE_STAGE_TIMEOUTS" == "1" ]]; then
    "$RELEASE_STAGE_RUNNER" "$RELEASE_VARIANT" "$stage" \
      "$RELEASE_NOTARY_TIMEOUT_SECONDS" -- \
      xcrun notarytool submit "$artifact" \
        --keychain-profile "$NOTARY_PROFILE" \
        "${NOTARY_KEYCHAIN_ARGS[@]}" \
        --wait &
  else
    notarize "$stage" "$artifact" &
  fi
  REPLY=$!
}


collect_parallel_descendants() {
  local parent_pid="$1"
  local child_pid
  while IFS= read -r child_pid; do
    [[ -n "$child_pid" ]] || continue
    collect_parallel_descendants "$child_pid"
    PARALLEL_DESCENDANT_PIDS+=("$child_pid")
  done < <(/usr/bin/pgrep -P "$parent_pid" 2>/dev/null || true)
}

stop_parallel_job() {
  local target_pid="$1"
  local stage="$2"
  local process_id
  local attempt
  print -u2 "RELEASE PARALLEL CANCEL lane=$RELEASE_VARIANT stage=$stage"
  typeset -ga PARALLEL_DESCENDANT_PIDS=()
  collect_parallel_descendants "$target_pid"
  for process_id in "${PARALLEL_DESCENDANT_PIDS[@]}" "$target_pid"; do
    /bin/kill -TERM "$process_id" 2>/dev/null || true
  done
  for attempt in {1..30}; do
    /bin/kill -0 "$target_pid" 2>/dev/null || break
    /bin/sleep 0.1
  done
  PARALLEL_DESCENDANT_PIDS=()
  collect_parallel_descendants "$target_pid"
  for process_id in "${PARALLEL_DESCENDANT_PIDS[@]}" "$target_pid"; do
    /bin/kill -KILL "$process_id" 2>/dev/null || true
  done
  wait "$target_pid" 2>/dev/null || true
}

extract_release_notes() {
  local source_file="$1"
  local destination_file="$2"
  /usr/bin/awk -v version="$VERSION" '
    index($0, "## " version) == 1 { active = 1; next }
    active && /^## / { exit }
    active && /^- / { print }
  ' "$source_file" > "$destination_file"
  rg -q '^- ' "$destination_file"
}

export CODE_SIGN_IDENTITY
export INSTALLER_SIGNING_IDENTITY
export EXPECTED_DEVELOPER_TEAM_ID
export REQUIRE_DEVELOPER_ID_SIGNING=1
export REQUIRE_WEB_REMOTE_CONFIGURATION=1
export REQUIRE_EARLY_ACCESS_CONFIGURATION=1
export REQUIRE_SAYALL_AI_PACKAGE="${REQUIRE_SAYALL_AI_PACKAGE:-0}"
export REQUIRE_SAYALL_COMBINATION_ACTIONS=1
export REQUIRE_SAYALL_BUTTON_PROFILES="${REQUIRE_SAYALL_BUTTON_PROFILES:-0}"
export SAYALL_BUILD_CHANNEL=release
export SAYALL_PRIVATE_PLATFORM_MODE=required
export SAYALL_PRIVATE_ARTIFACTS_SOURCE=release
export REQUIRE_RELEASE_BUILD_CHANNEL=1
export REQUIRE_DIAGNOSTIC_PUBLIC_KEY=1
export REQUIRE_DIAGNOSTIC_SERVICE=1
# Keep all protected dependency inputs in the environment passed to the
# bounded release-stage runner.  The runner starts a child process, so values
# held only as non-exported shell variables would otherwise disappear and the
# build could silently fall back to the public/legacy package flavor.
SAYALL_AI_PACKAGE_PATH="${SAYALL_AI_PACKAGE_PATH:-}"
SAYALL_COMBINATION_ACTIONS_PATH="${SAYALL_COMBINATION_ACTIONS_PATH:-}"
SAYALL_BUTTON_PROFILES_PACKAGE_PATH="${SAYALL_BUTTON_PROFILES_PACKAGE_PATH:-}"
SAYALL_MAC_REMOTE_PACKAGE_PATH="${SAYALL_MAC_REMOTE_PACKAGE_PATH:-}"
SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH="${SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH:-}"
SAYALL_SIRI_REMOTE_PACKAGE_PATH="${SAYALL_SIRI_REMOTE_PACKAGE_PATH:-}"
SAYALL_CHROMECAST_PACKAGE_PATH="${SAYALL_CHROMECAST_PACKAGE_PATH:-}"
export SAYALL_AI_PACKAGE_PATH
export SAYALL_COMBINATION_ACTIONS_PATH
export SAYALL_BUTTON_PROFILES_PACKAGE_PATH
export SAYALL_MAC_REMOTE_PACKAGE_PATH
export SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH
export SAYALL_SIRI_REMOTE_PACKAGE_PATH
export SAYALL_CHROMECAST_PACKAGE_PATH
export REMOTE_WEB_RELAY_URL
export EARLY_ACCESS_SERVICE_URL
export REQUIRE_NOTARIZATION=0
export REMOTE_MIC_BUILD_SCRATCH_PATH="$RELEASE_BUILD_SCRATCH_PATH"
export REMOTE_MIC_BUILD_CACHE_PATH="$RELEASE_BUILD_CACHE_PATH"
export RELEASE_STAGE_TIMEOUTS
export RELEASE_SWIFT_BUILD_TIMEOUT_SECONDS

run_release_stage privacy-policy-remote-verify 60 \
  "$ROOT/scripts/verify-installer-privacy-policy.py" --remote
run_release_stage app-build "$RELEASE_APP_BUILD_TIMEOUT_SECONDS" \
  "$ROOT/scripts/build-app.sh"
if [[ -z "${REMOTE_MIC_SENTRY_DSN:-}" ]]; then
  print -u2 "REMOTE_MIC_SENTRY_DSN is required for protected releases"
  exit 1
fi
run_release_stage app-verify-pre-notary "$RELEASE_VERIFY_TIMEOUT_SECONDS" \
  "$ROOT/scripts/verify-app.sh" "$APP"
if [[ "$GENERATE_SPARKLE_UPDATE" == "1" ]]; then
  test -x "$GENERATE_APPCAST"
  test -x "$SIGN_UPDATE"
fi

run_release_stage app-notary-archive 60 \
  /usr/bin/ditto -c -k --keepParent "$APP" "$APP_NOTARY_ZIP"
notarize app-notary "$APP_NOTARY_ZIP"
staple_and_validate app "$APP"
run_release_stage app-verify-notarized "$RELEASE_VERIFY_TIMEOUT_SECONDS" \
  env REQUIRE_NOTARIZATION=1 "$ROOT/scripts/verify-app.sh" "$APP"

run_release_stage driver-build 180 "$ROOT/scripts/build-virtual-mic-driver.sh"
run_release_stage driver-package-build 180 "$ROOT/scripts/build-virtual-mic-driver-pkg.sh"

if [[ "$PARALLEL_PACKAGE_NOTARIZATION" == "1" && "$PRIVATE_DRAFT_SKIP_UNINSTALLER_NOTARIZATION" != "1" ]]; then
  start_notarize installer-pkg-notary "$INSTALL_PACKAGE"
  install_notary_pid="$REPLY"
  start_notarize uninstaller-pkg-notary "$UNINSTALL_PACKAGE"
  uninstall_notary_pid="$REPLY"
  install_notary_done=0
  uninstall_notary_done=0
  while (( install_notary_done == 0 || uninstall_notary_done == 0 )); do
    if (( install_notary_done == 0 )) && process_finished "$install_notary_pid"; then
      if wait "$install_notary_pid"; then install_notary_status=0; else install_notary_status=$?; fi
      install_notary_done=1
      if (( install_notary_status != 0 )); then
        (( uninstall_notary_done == 0 )) && \
          stop_parallel_job "$uninstall_notary_pid" uninstaller-pkg-notary
        print -u2 "parallel package notarization failed: installer exit=$install_notary_status"
        exit 1
      fi
    fi
    if (( uninstall_notary_done == 0 )) && process_finished "$uninstall_notary_pid"; then
      if wait "$uninstall_notary_pid"; then uninstall_notary_status=0; else uninstall_notary_status=$?; fi
      uninstall_notary_done=1
      if (( uninstall_notary_status != 0 )); then
        (( install_notary_done == 0 )) && \
          stop_parallel_job "$install_notary_pid" installer-pkg-notary
        print -u2 "parallel package notarization failed: uninstaller exit=$uninstall_notary_status"
        exit 1
      fi
    fi
    (( install_notary_done != 0 && uninstall_notary_done != 0 )) || /bin/sleep 0.2
  done
else
  notarize installer-pkg-notary "$INSTALL_PACKAGE"
  if [[ "$PRIVATE_DRAFT_SKIP_UNINSTALLER_NOTARIZATION" == "1" ]]; then
    print "PRIVATE DRAFT: skipped uninstaller notarization and stapling"
  else
    notarize uninstaller-pkg-notary "$UNINSTALL_PACKAGE"
  fi
fi

staple_and_validate installer-pkg "$INSTALL_PACKAGE"
run_release_stage installer-pkg-verify "$RELEASE_VERIFY_TIMEOUT_SECONDS" \
  env REQUIRE_NOTARIZATION=1 \
  "$ROOT/scripts/verify-virtual-mic-driver-pkg.sh" "$INSTALL_PACKAGE" install

if [[ "$PRIVATE_DRAFT_SKIP_UNINSTALLER_NOTARIZATION" == "1" ]]; then
  # The uninstaller is never uploaded in a private Draft. Keep its structural
  # and Developer ID verification so the local package still matches policy,
  # but do not spend a notarization round on bytes that will not be distributed.
  run_release_stage uninstaller-pkg-verify "$RELEASE_VERIFY_TIMEOUT_SECONDS" \
    "$ROOT/scripts/verify-virtual-mic-driver-pkg.sh" "$UNINSTALL_PACKAGE" uninstall
else
  staple_and_validate uninstaller-pkg "$UNINSTALL_PACKAGE"
  run_release_stage uninstaller-pkg-verify "$RELEASE_VERIFY_TIMEOUT_SECONDS" \
    env REQUIRE_NOTARIZATION=1 \
    "$ROOT/scripts/verify-virtual-mic-driver-pkg.sh" "$UNINSTALL_PACKAGE" uninstall
fi

if [[ "$PRIVATE_DRAFT_SKIP_DMG" == "1" ]]; then
  print "PRIVATE DRAFT: skipped DMG build, notarization, and upload"
else
  run_release_stage dmg-build 120 env BUILD_COMPONENTS=0 "$ROOT/scripts/build-dmg.sh"
  notarize dmg-notary "$DMG"
  staple_and_validate dmg "$DMG"
  (
    cd "$OUTPUT_DIR"
    shasum -a 256 "${DMG:t}" > "${DMG:t}.sha256"
  )
  run_release_stage dmg-verify "$RELEASE_VERIFY_TIMEOUT_SECONDS" \
    env REQUIRE_NOTARIZATION=1 "$ROOT/scripts/verify-dmg.sh" "$DMG"
fi

if [[ "$GENERATE_SPARKLE_UPDATE" == "1" ]]; then
  case "$UPDATE_ZIP" in
    "$OUTPUT_DIR"/SayAll-*.zip) ;;
    *) print -u2 "refusing to replace unexpected Sparkle archive: $UPDATE_ZIP"; exit 1 ;;
  esac
  case "$APPCAST" in
    "$OUTPUT_DIR"/appcast.xml|"$OUTPUT_DIR"/appcast-intel.xml) ;;
    *) print -u2 "refusing to replace unexpected appcast path: $APPCAST"; exit 1 ;;
  esac
  for previous_sparkle_output in \
    "$UPDATE_ZIP" "$APPCAST" "$ZH_RELEASE_NOTES" "$EN_RELEASE_NOTES"; do
    if [[ -e "$previous_sparkle_output" || -L "$previous_sparkle_output" ]]; then
      USER_HOME_DIRECTORY="$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory | awk '{print $2}')"
      TRASH_DIRECTORY="$USER_HOME_DIRECTORY/.Trash"
      TRASH_DESTINATION="$TRASH_DIRECTORY/${previous_sparkle_output:t}.notarize-release.$(date -u +%Y%m%dT%H%M%SZ).$$"
      test -d "$TRASH_DIRECTORY"
      test ! -e "$TRASH_DESTINATION"
      /bin/mv -n -- "$previous_sparkle_output" "$TRASH_DESTINATION"
      print "PREVIOUS SPARKLE OUTPUT MOVED TO TRASH: $TRASH_DESTINATION"
    fi
  done
  /usr/bin/ditto -c -k --keepParent "$APP" "$UPDATE_ZIP"
  /bin/mkdir -p "$SPARKLE_ARCHIVES"
  /usr/bin/ditto --norsrc --noqtn --noacl "$UPDATE_ZIP" "$SPARKLE_ARCHIVES/$ZIP_BASENAME"
  extract_release_notes \
    "$ROOT/Resources/zh-Hans.lproj/ReleaseHistory.md" \
    "$SPARKLE_ARCHIVES/$ZH_NOTES_BASENAME"
  extract_release_notes \
    "$ROOT/Resources/en.lproj/ReleaseHistory.md" \
    "$SPARKLE_ARCHIVES/$EN_NOTES_BASENAME"
  phased_rollout_args=()
  if [[ "$SPARKLE_PHASED_ROLLOUT_INTERVAL" != "0" ]]; then
    phased_rollout_args=(--phased-rollout-interval "$SPARKLE_PHASED_ROLLOUT_INTERVAL")
  fi
  "$GENERATE_APPCAST" \
    --ed-key-file "$SPARKLE_PRIVATE_KEY_FILE" \
    --download-url-prefix "$CDN_DOWNLOAD_PREFIX" \
    --release-notes-url-prefix "$CDN_DOWNLOAD_PREFIX" \
    --link "$RELEASE_PAGE" \
    --versions "$BUILD" \
    --maximum-versions 1 \
    "${phased_rollout_args[@]}" \
    -o "$APPCAST" \
    "$SPARKLE_ARCHIVES"
  if [[ "$RELEASE_VARIANT" == "intel" ]]; then
    APPCAST_WITH_SHARED_NOTES="$WORK_DIR/appcast-intel-shared-notes.xml"
    /usr/bin/sed \
      -e "s#${ZH_NOTES_BASENAME}#${PUBLISHED_ZH_NOTES_BASENAME}#g" \
      -e "s#${EN_NOTES_BASENAME}#${PUBLISHED_EN_NOTES_BASENAME}#g" \
      "$APPCAST" > "$APPCAST_WITH_SHARED_NOTES"
    /bin/mv "$APPCAST_WITH_SHARED_NOTES" "$APPCAST"
  fi
  /usr/bin/ditto --norsrc --noqtn --noacl \
    "$SPARKLE_ARCHIVES/$ZH_NOTES_BASENAME" "$ZH_RELEASE_NOTES"
  /usr/bin/ditto --norsrc --noqtn --noacl \
    "$SPARKLE_ARCHIVES/$EN_NOTES_BASENAME" "$EN_RELEASE_NOTES"

  if rg -Fq 'Remote-Mic-' "$APPCAST"; then
    print -u2 "final Sparkle appcast contains a legacy Remote-Mic asset name"
    exit 1
  fi
  ENCLOSURE_SIGNATURE="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$APPCAST" | head -n 1)"
  test -n "$ENCLOSURE_SIGNATURE"
  rg -Fq "url=\"$CDN_DOWNLOAD_PREFIX$ZIP_BASENAME\"" "$APPCAST"
  rg -Fq "$CDN_DOWNLOAD_PREFIX$PUBLISHED_ZH_NOTES_BASENAME" "$APPCAST"
  rg -Fq "$CDN_DOWNLOAD_PREFIX$PUBLISHED_EN_NOTES_BASENAME" "$APPCAST"
  rg -Fq "<sparkle:version>$BUILD</sparkle:version>" "$APPCAST"
  if [[ "$SPARKLE_PHASED_ROLLOUT_INTERVAL" != "0" ]]; then
    if ! rg -Fq "<sparkle:phasedRolloutInterval>$SPARKLE_PHASED_ROLLOUT_INTERVAL</sparkle:phasedRolloutInterval>" "$APPCAST"; then
      print -u2 "Sparkle appcast is missing the configured phased rollout interval"
      exit 1
    fi
  elif rg -Fq '<sparkle:phasedRolloutInterval>' "$APPCAST"; then
    print -u2 "Sparkle appcast contains an unexpected phased rollout interval"
    exit 1
  fi
  "$SIGN_UPDATE" --verify --ed-key-file "$SPARKLE_PRIVATE_KEY_FILE" "$UPDATE_ZIP" "$ENCLOSURE_SIGNATURE"
  "$SIGN_UPDATE" --ed-key-file "$SPARKLE_PRIVATE_KEY_FILE" "$APPCAST"
  "$SIGN_UPDATE" --verify --ed-key-file "$SPARKLE_PRIVATE_KEY_FILE" "$APPCAST"
fi

print "NOTARIZED RELEASE READY"
print "RELEASE VARIANT: $RELEASE_VARIANT"
print "RELEASE TAG: $RELEASE_TAG"
if [[ "$PRIVATE_DRAFT_SKIP_DMG" != "1" ]]; then
  print "DMG: $DMG"
  print "SHA256: $DMG.sha256"
fi
print "INSTALL PACKAGE: $INSTALL_PACKAGE"
print "UNINSTALL PACKAGE: $UNINSTALL_PACKAGE"
if [[ "$GENERATE_SPARKLE_UPDATE" == "1" ]]; then
  print "SPARKLE ZIP: $UPDATE_ZIP"
  print "APPCAST: $APPCAST"
  print "SPARKLE PHASED ROLLOUT INTERVAL: $SPARKLE_PHASED_ROLLOUT_INTERVAL"
  print "ZH RELEASE NOTES: $ZH_RELEASE_NOTES"
  print "EN RELEASE NOTES: $EN_RELEASE_NOTES"
else
  print "SPARKLE UPDATE: skipped for private test package"
fi

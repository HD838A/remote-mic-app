#!/bin/zsh
set -euo pipefail
umask 077

ROOT="${REPOSITORY_ROOT:-${0:A:h:h}}"
REPOSITORY="${GITHUB_REPOSITORY:-HD838A/remote-mic-app}"
GH_BIN="${GH_BIN:-gh}"

if [[ "$#" -lt 4 ]]; then
  print -u2 "usage: $0 <requested-version> <build> <zh-notes-file> <en-notes-file> [--private-platform-version X.Y.Z] [--policy-json PATH]"
  exit 2
fi

REQUESTED_VERSION="$1"
REQUESTED_BUILD="$2"
ZH_NOTES="$3"
EN_NOTES="$4"
shift 4

PRIVATE_PLATFORM_VERSION=""
POLICY_JSON=""
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --private-platform-version)
      [[ "$#" -ge 2 ]] || { print -u2 "missing value for --private-platform-version"; exit 2; }
      PRIVATE_PLATFORM_VERSION="$2"
      shift 2
      ;;
    --policy-json)
      [[ "$#" -ge 2 ]] || { print -u2 "missing value for --policy-json"; exit 2; }
      POLICY_JSON="$2"
      shift 2
      ;;
    *)
      print -u2 "unknown argument: $1"
      exit 2
      ;;
  esac
done

[[ "$REPOSITORY" == "HD838A/remote-mic-app" ]] || {
  print -u2 "Preview bundle preparation is restricted to HD838A/remote-mic-app"
  exit 1
}
for command_name in git python3 plutil rg "$GH_BIN"; do
  command -v "$command_name" >/dev/null 2>&1 || {
    print -u2 "Missing required command: $command_name"
    exit 1
  }
done
[[ -z "$PRIVATE_PLATFORM_VERSION" || "$PRIVATE_PLATFORM_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
  print -u2 "private platform version must be X.Y.Z"
  exit 2
}
[[ -z "$POLICY_JSON" || -f "$POLICY_JSON" ]] || {
  print -u2 "policy JSON does not exist: $POLICY_JSON"
  exit 2
}

cd "$ROOT"
[[ -z "$(git status --porcelain)" ]] || {
  print -u2 "release bundle preparation requires a clean worktree"
  exit 1
}
branch="$(git symbolic-ref --quiet --short HEAD)" || {
  print -u2 "release bundle preparation requires a named branch"
  exit 1
}
[[ "$branch" != main ]] || {
  print -u2 "create a normal PR branch from origin/main before preparing a release bundle"
  exit 1
}
git fetch --no-tags origin main
base_commit="$(git rev-parse origin/main)"
[[ "$(git rev-parse HEAD)" == "$base_commit" ]] || {
  print -u2 "release bundle branch must start at the latest origin/main"
  exit 1
}

# Sync the deployed privacy policy before version metadata. The sync script
# uses the official page's user agent and fails closed on fetch or parse errors.
if [[ -n "$POLICY_JSON" ]]; then
  python3 "$ROOT/scripts/sync-installer-privacy-policy.py" --policy-json "$POLICY_JSON"
else
  python3 "$ROOT/scripts/sync-installer-privacy-policy.py"
fi

if [[ -n "$PRIVATE_PLATFORM_VERSION" ]]; then
  python3 - "$ROOT/config/release-dependencies.json" "$PRIVATE_PLATFORM_VERSION" <<'PY'
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
version = sys.argv[2]
data = json.loads(path.read_text(encoding="utf-8"))
platform = data.get("dependencies", {}).get("sayAllPrivatePlatform")
if not isinstance(platform, dict):
    raise SystemExit("release dependency manifest is missing sayAllPrivatePlatform")
if platform.get("repository") != "GetSayAll/sayall-private-platform":
    raise SystemExit("unexpected private platform repository")
platform["version"] = version
path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
PY
fi

extras="$(git diff --name-only | LC_ALL=C /usr/bin/sort)"
while IFS= read -r path; do
  [[ -n "$path" ]] || continue
  case "$path" in
    config/release-dependencies.json|\
    packaging/virtual-mic-driver/distribution/Resources/en.lproj/License.txt|\
    packaging/virtual-mic-driver/distribution/Resources/zh-Hans.lproj/License.txt|\
    packaging/virtual-mic-driver/privacy-policy.lock.json)
      ;;
    *)
      print -u2 "release bundle changed an unexpected file: $path"
      exit 1
      ;;
  esac
done <<< "$extras"

print "RELEASE BUNDLE INPUTS READY"
print "PRIVATE_PLATFORM_VERSION: ${PRIVATE_PLATFORM_VERSION:-unchanged}"
print "POLICY_JSON: ${POLICY_JSON:-deployed policy.json}"
if [[ -n "$extras" ]]; then
  print "EXTRA_PATHS:"
  print -r -- "$extras"
fi

PREVIEW_RELEASE_BUNDLE=1 PREVIEW_RELEASE_EXTRA_PATHS="$extras" \
  zsh "$ROOT/scripts/prepare-preview-release.sh" \
    "$REQUESTED_VERSION" "$REQUESTED_BUILD" "$ZH_NOTES" "$EN_NOTES"

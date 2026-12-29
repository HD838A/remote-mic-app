#!/usr/bin/env bash
set -euo pipefail
umask 077

ROOT="${REPOSITORY_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
REPOSITORY="${GITHUB_REPOSITORY:-HD838A/remote-mic-app}"
PRIVATE_REPOSITORY="${SAYALL_PRIVATE_REPOSITORY:-GetSayAll/sayall-private-platform}"
GH_BIN="${GH_BIN:-gh}"
FEED_WORKFLOW="mac-update-feed-preflight.yml"
FEED_POLL_SECONDS="${RELEASE_FEED_POLL_SECONDS:-10}"
FEED_WAIT_SECONDS="${RELEASE_FEED_WAIT_SECONDS:-780}"
MODE="${1:-}"
TAG="${2:-}"
BUILD="${3:-}"
SOURCE_BRANCH="${4:-}"
SOURCE_COMMIT="${5:-}"
CDN_PROBE_BIN="$ROOT/scripts/verify-preview-cdn-availability.sh"

[[ "$REPOSITORY" == "HD838A/remote-mic-app" ]] || {
  echo "Release readiness is restricted to HD838A/remote-mic-app" >&2
  exit 1
}
if [[ "$#" -ne 5 || ( "$MODE" != preview && "$MODE" != smoke ) ||
      ! "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ || ! "$BUILD" =~ ^[1-9][0-9]*$ ||
      ( "$SOURCE_BRANCH" != main && ! "$SOURCE_BRANCH" =~ ^hotfix/v[0-9]+\.[0-9]+\.[0-9]+$ ) ||
      ! "$SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]]; then
  echo "usage: $0 <preview|smoke> <tag> <build> <source-branch> <source-commit>" >&2
  exit 2
fi
if ! [[ "$FEED_POLL_SECONDS" =~ ^[1-9][0-9]*$ && "$FEED_WAIT_SECONDS" =~ ^[1-9][0-9]*$ ]]; then
  echo "feed wait values must be positive integers" >&2
  exit 2
fi
for command_name in jq curl shasum unzip python3 "$GH_BIN"; do
  command -v "$command_name" >/dev/null 2>&1 || {
    echo "Missing required command: $command_name" >&2
    exit 1
  }
done
[[ -x "$CDN_PROBE_BIN" ]] || {
  echo "Missing executable CDN occupancy checker: $CDN_PROBE_BIN" >&2
  exit 1
}

WORK_DIR="$(/usr/bin/mktemp -d /private/tmp/sayall-release-readiness.XXXXXX)"
cleanup() {
  local user_home trash_directory trash_destination
  user_home="$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory | awk '{print $2}')"
  trash_directory="$user_home/.Trash"
  trash_destination="$trash_directory/$(basename "$WORK_DIR").release-readiness.$(date -u +%Y%m%dT%H%M%SZ).$$"
  if [[ -d "$trash_directory" && ! -e "$trash_destination" ]] && \
      /bin/mv -n -- "$WORK_DIR" "$trash_destination"; then
    return 0
  fi
  echo "READINESS WORKSPACE PRESERVED: $WORK_DIR" >&2
}
trap cleanup EXIT

# Read-only GitHub queries are retried within the gate's bounded wait. A single
# transient connection reset must not discard a successful staging readiness
# check or force a duplicate dispatch.
gh_read() {
  local attempt
  for attempt in 1 2 3; do
    if "$GH_BIN" "$@"; then
      return 0
    fi
    (( attempt < 3 )) && /bin/sleep 5
  done
  return 1
}

check_runner() {
  local runners
  runners="$(gh_read api "repos/$PRIVATE_REPOSITORY/actions/runners" --jq '
    .runners[] | select(.status == "online") |
    select([.labels[].name] | index("sayall-private-ci")) |
    .name
  ')" || {
    echo "unable to query the private self-hosted runner" >&2
    return 1
  }
  [[ -n "$runners" ]] || {
    echo "no online sayall-private-ci runner is available" >&2
    return 1
  }
  echo "private runner online"
}

check_feed_preflight() {
  local previous last_id deadline now response matches count run_status run_conclusion run_url
  previous="$(gh_read run list --repo "$REPOSITORY" \
    --workflow "$FEED_WORKFLOW" --branch main --event workflow_dispatch --limit 20 \
    --json databaseId)" || {
    echo "unable to inspect previous feed readiness Runs" >&2
    return 1
  }
  last_id="$(printf '%s\n' "$previous" | jq -r '[.[].databaseId] | max // 0')"
  [[ "$last_id" =~ ^[0-9]+$ ]] || {
    echo "feed readiness Run history returned an invalid ID" >&2
    return 1
  }
  "$GH_BIN" workflow run "$FEED_WORKFLOW" --repo "$REPOSITORY" --ref main \
    --raw-field "tag=$TAG" || {
    echo "unable to dispatch the feed readiness workflow" >&2
    return 1
  }
  deadline=$(( $(/bin/date +%s) + FEED_WAIT_SECONDS ))
  while :; do
    response="$(gh_read run list --repo "$REPOSITORY" \
      --workflow "$FEED_WORKFLOW" --branch main --event workflow_dispatch --limit 20 \
      --json databaseId,displayTitle,status,conclusion,url)" || {
      echo "unable to query the feed readiness workflow" >&2
      return 1
    }
    matches="$(printf '%s\n' "$response" | jq -c \
      --arg title "mac-update-feed-preflight $TAG" --argjson last "$last_id" \
      '[.[] | select(.displayTitle == $title and .databaseId > $last)]')"
    count="$(printf '%s\n' "$matches" | jq -r length)"
    if (( count > 1 )); then
      echo "multiple feed readiness Runs matched; inspect GitHub before retrying" >&2
      return 1
    fi
    if (( count == 1 )); then
      run_status="$(printf '%s\n' "$matches" | jq -r '.[0].status')"
      run_conclusion="$(printf '%s\n' "$matches" | jq -r '.[0].conclusion')"
      run_url="$(printf '%s\n' "$matches" | jq -r '.[0].url')"
      if [[ "$run_status" == completed ]]; then
        if [[ "$run_conclusion" == success ]]; then
          echo "feed preflight passed: $run_url"
          return 0
        fi
        echo "feed preflight did not succeed: $run_url" >&2
        return 1
      fi
    fi
    now="$(/bin/date +%s)"
    if (( now >= deadline )); then
      if [[ -n "${run_url:-}" ]]; then
        echo "feed preflight exceeded ${FEED_WAIT_SECONDS}s: $run_url" >&2
      else
        echo "feed preflight exceeded ${FEED_WAIT_SECONDS}s before a Run was visible" >&2
      fi
      return 1
    fi
    /bin/sleep "$FEED_POLL_SECONDS"
  done
}

check_cdn() {
  local status=0
  if [[ "$MODE" == smoke ]]; then
    "$CDN_PROBE_BIN" "$TAG" "$BUILD" --contract-only || status=$?
  else
    "$CDN_PROBE_BIN" "$TAG" "$BUILD" || status=$?
  fi
  return "$status"
}

check_stable_and_baseline() {
  local release stable_tag baseline_version assets count name digest size url
  local zip_path actual_size actual_digest
  release="$(gh_read api "repos/$REPOSITORY/releases/latest")" || {
    echo "unable to resolve releases/latest" >&2
    return 1
  }
  stable_tag="$(printf '%s\n' "$release" | jq -r '.tag_name')"
  printf '%s\n' "$release" | jq -e \
    --arg tag "$stable_tag" \
    '.tag_name == $tag and ($tag | test("^v[0-9]+[.][0-9]+[.][0-9]+$")) and .draft == false and .prerelease == false' >/dev/null || {
    echo "releases/latest is not a formal stable Release: $stable_tag" >&2
    return 1
  }
  baseline_version="${stable_tag#v}"
  assets="$(printf '%s\n' "$release" | jq -c --arg version "$baseline_version" '
    [.assets[] | select(.name | test("^(SayAll|Remote-Mic)-" + $version + "(-[0-9]+)?[.]zip$"))]
  ')"
  count="$(printf '%s\n' "$assets" | jq -r length)"
  if (( count != 1 )); then
    echo "stable baseline must expose exactly one ZIP asset; found $count" >&2
    return 1
  fi
  name="$(printf '%s\n' "$assets" | jq -r '.[0].name')"
  digest="$(printf '%s\n' "$assets" | jq -r '.[0].digest')"
  size="$(printf '%s\n' "$assets" | jq -r '.[0].size')"
  url="$(printf '%s\n' "$assets" | jq -r '.[0].browser_download_url')"
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ && "$size" =~ ^[1-9][0-9]*$ ]] || {
    echo "stable baseline ZIP has no GitHub SHA-256 or size" >&2
    return 1
  }
  [[ "$url" == "https://github.com/$REPOSITORY/releases/download/$stable_tag/$name" ]] || {
    echo "stable baseline ZIP URL is not the canonical GitHub asset URL" >&2
    return 1
  }
  zip_path="$WORK_DIR/baseline.zip"
  curl --fail --silent --show-error --location --max-time 300 "$url" --output "$zip_path" || {
    echo "unable to download the stable baseline ZIP" >&2
    return 1
  }
  actual_size="$(/usr/bin/stat -f '%z' "$zip_path")"
  actual_digest="sha256:$(shasum -a 256 "$zip_path" | awk '{print $1}')"
  if [[ "$actual_size" != "$size" || "$actual_digest" != "$digest" ]]; then
    echo "stable baseline ZIP bytes do not match the GitHub asset" >&2
    return 1
  fi
  unzip -tq "$zip_path" >/dev/null || {
    echo "stable baseline ZIP is not a readable archive" >&2
    return 1
  }
  unzip -Z1 "$zip_path" > "$WORK_DIR/baseline-files.txt"
  grep -Fq '.app/' "$WORK_DIR/baseline-files.txt" || {
    echo "stable baseline ZIP does not contain an App bundle" >&2
    return 1
  }
  echo "stable baseline available: $stable_tag ($name, $size bytes)"
}

run_check() {
  local name="$1"
  shift
  if "$@" > "$WORK_DIR/$name.log" 2>&1; then
    printf '%s\n' 0 > "$WORK_DIR/$name.status"
  else
    printf '%s\n' "$?" > "$WORK_DIR/$name.status"
  fi
}

runner_status=0
check_runner > "$WORK_DIR/runner.log" 2>&1 || runner_status=$?
if (( runner_status != 0 )); then
  echo "READINESS runner failed exit=$runner_status"
  cat "$WORK_DIR/runner.log" >&2
  exit 1
fi
echo "READINESS runner passed"
cat "$WORK_DIR/runner.log"

checks=(cdn)
if [[ "$MODE" == preview ]]; then
  checks+=(feed stable)
fi

pids=()
run_check cdn check_cdn & pids+=("$!")
if [[ "$MODE" == preview ]]; then
  run_check feed check_feed_preflight & pids+=("$!")
  run_check stable check_stable_and_baseline & pids+=("$!")
fi
for pid in "${pids[@]}"; do
  wait "$pid" 2>/dev/null || true
done

overall=0
occupied=0
for name in "${checks[@]}"; do
  status="$(cat "$WORK_DIR/$name.status" 2>/dev/null || echo 1)"
  if [[ "$status" == 0 ]]; then
    echo "READINESS $name passed"
    cat "$WORK_DIR/$name.log"
  elif [[ "$status" == 42 ]]; then
    occupied=1
    echo "READINESS $name occupied"
    cat "$WORK_DIR/$name.log" >&2
  else
    overall=1
    echo "READINESS $name failed exit=$status"
    cat "$WORK_DIR/$name.log" >&2
  fi
done
if (( occupied != 0 )); then
  exit 42
fi
if (( overall != 0 )); then
  exit 1
fi
echo "RELEASE READINESS result=passed mode=$MODE tag=$TAG build=$BUILD"

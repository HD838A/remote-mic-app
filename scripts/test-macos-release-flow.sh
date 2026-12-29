#!/bin/zsh
set -euo pipefail
umask 077
SCRIPT_ROOT="${0:A:h:h}"

# Subshells preserve each fixture's variables, traps and recoverable cleanup.
test_ready_ci() (
ROOT="$SCRIPT_ROOT"
export RELEASE_CONTROL_PLANE_DIFF_BIN="$ROOT/scripts/verify-release-control-plane-diff.sh"
WORK_DIR="$(/usr/bin/mktemp -d /private/tmp/sayall-release-ready-gate-test.XXXXXX)"

cleanup() {
  local trash_root="$HOME/.Trash"
  local trash_target="$trash_root/sayall-release-ready-gate-test.$(/bin/date +%s).$$.$RANDOM"
  /bin/mkdir -p "$trash_root"
  [[ -d "$WORK_DIR" ]] && /bin/mv "$WORK_DIR" "$trash_target"
}
trap cleanup EXIT

source_remote="$WORK_DIR/source-remote.git"
source_repo="$WORK_DIR/source-repo"
fixture_root="$WORK_DIR/gh-fixtures"
/usr/bin/git init -q --bare "$source_remote"
/usr/bin/git init -q "$source_repo"
/usr/bin/git -C "$source_repo" config user.name "Release Gate Fixture"
/usr/bin/git -C "$source_repo" config user.email "release-gate-fixture@example.invalid"
/bin/mkdir -p "$source_repo/Sources" "$source_repo/Screenshots" "$fixture_root"
print -r -- 'product baseline' > "$source_repo/Sources/Product.swift"
/usr/bin/git -C "$source_repo" add Sources/Product.swift
/usr/bin/git -C "$source_repo" commit -q -m 'full product baseline'
/usr/bin/git -C "$source_repo" branch -M main
/usr/bin/git -C "$source_repo" remote add origin "$source_remote"
/usr/bin/git -C "$source_repo" push -q origin main
product_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"

print -r -- 'screenshot-only change' > "$source_repo/Screenshots/fixture.jpg"
/usr/bin/git -C "$source_repo" add Screenshots/fixture.jpg
/usr/bin/git -C "$source_repo" commit -q -m 'docs-only screenshot change'
/usr/bin/git -C "$source_repo" push -q origin main
docs_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"

write_run_json() {
  local run_id="$1"
  local commit="$2"
  local mode="$3"
  jq -n \
    --arg sha "$commit" \
    --arg url "https://github.example.invalid/runs/$run_id" \
    --arg mode "$mode" \
    '{
      workflowName: "macOS CI",
      event: "push",
      status: "completed",
      conclusion: "success",
      headBranch: "main",
      headSha: $sha,
      url: $url,
      updatedAt: "2026-09-27T00:00:00Z",
      jobs: [
        {
          name: "Swift tests and build (Apple Silicon)",
          status: "completed",
          conclusion: "success",
          steps: (
            if $mode == "full" then [
              {name: "Run documentation checks", conclusion: "skipped"},
              {name: "Run release control-plane fixture", conclusion: "skipped"},
              {name: "Run Swift tests", conclusion: "success"},
              {name: "Run project self-test", conclusion: "success"},
              {name: "Build release configuration", conclusion: "success"}
            ] else [
              {name: "Run documentation checks", conclusion: "success"},
              {name: "Run release control-plane fixture", conclusion: "skipped"},
              {name: "Run Swift tests", conclusion: "skipped"},
              {name: "Run project self-test", conclusion: "skipped"},
              {name: "Build release configuration", conclusion: "skipped"}
            ] end
          )
        },
        {
          name: "Swift tests and build (Intel Ventura)",
          status: "completed",
          conclusion: "success",
          steps: (
            if $mode == "full" then [
              {name: "Run documentation checks", conclusion: "skipped"},
              {name: "Run release control-plane fixture", conclusion: "skipped"},
              {name: "Run Swift tests", conclusion: "success"},
              {name: "Run project self-test", conclusion: "success"},
              {name: "Build release configuration", conclusion: "success"}
            ] else [
              {name: "Run documentation checks", conclusion: "success"},
              {name: "Run release control-plane fixture", conclusion: "skipped"},
              {name: "Run Swift tests", conclusion: "skipped"},
              {name: "Run project self-test", conclusion: "skipped"},
              {name: "Build release configuration", conclusion: "skipped"}
            ] end
          )
        }
      ]
    }' > "$fixture_root/run-$run_id.json"
}

write_run_json 100 "$product_commit" full
write_run_json 101 "$docs_commit" docs
print -r -- 100 > "$fixture_root/commit-$product_commit.id"
print -r -- 101 > "$fixture_root/commit-$docs_commit.id"

fake_gh="$WORK_DIR/fake-gh"
print -r -- '#!/bin/zsh
set -euo pipefail
fixture_root="${FIXTURE_ROOT:?}"
if [[ "$1" == run && "$2" == list ]]; then
  commit=""
  previous=""
  for argument in "$@"; do
    if [[ "$previous" == "--commit" ]]; then commit="$argument"; fi
    previous="$argument"
  done
  [[ -r "$fixture_root/commit-$commit.id" ]] || exit 1
  /bin/cat "$fixture_root/commit-$commit.id"
  exit 0
fi
if [[ "$1" == run && "$2" == view ]]; then
  cat "$fixture_root/run-$3.json"
  exit 0
fi
exit 1
' > "$fake_gh"
/bin/chmod 755 "$fake_gh"

docs_output="$WORK_DIR/docs-output.json"
docs_result="$(REPOSITORY_ROOT="$source_repo" GITHUB_REPOSITORY=HD838A/remote-mic-app GH_BIN="$fake_gh" FIXTURE_ROOT="$fixture_root" RELEASE_READY_PROOF_OUTPUT="$docs_output" \
  "$ROOT/scripts/verify-release-ready-main-ci.sh" "$docs_commit" main)"
print -r -- "$docs_result" | /usr/bin/grep -Fq 'PRODUCT_PROOF_COMMIT: '
/usr/bin/jq -e --arg candidate "$docs_commit" --arg commit "$product_commit" \
  '.candidateCommit == $candidate and .productProofCommit == $commit' "$docs_output" >/dev/null

print -r -- 'product change after docs' > "$source_repo/Sources/Product.swift"
/usr/bin/git -C "$source_repo" add Sources/Product.swift
/usr/bin/git -C "$source_repo" commit -q -m 'product change without product CI'
/usr/bin/git -C "$source_repo" push -q origin main
bad_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"
write_run_json 102 "$bad_commit" docs
print -r -- 102 > "$fixture_root/commit-$bad_commit.id"

if REPOSITORY_ROOT="$source_repo" GITHUB_REPOSITORY=HD838A/remote-mic-app GH_BIN="$fake_gh" FIXTURE_ROOT="$fixture_root" \
    "$ROOT/scripts/verify-release-ready-main-ci.sh" "$bad_commit" main > "$WORK_DIR/bad-output.log" 2>&1; then
  print -u2 -- 'release gate accepted a product change without a full product CI run'
  exit 1
fi
/usr/bin/grep -Fq 'source changes after the inherited product proof are not docs-only' "$WORK_DIR/bad-output.log"
print -r -- 'docs-only release gate fixture passed'

# Product steps live on public jobs; summary jobs must not substitute for them.
write_run_json 103 "$bad_commit" full
jq '.jobs |= map(.name = ("Public " + .name))' "$fixture_root/run-103.json" > "$WORK_DIR/modern-run.json"
/bin/mv "$WORK_DIR/modern-run.json" "$fixture_root/run-103.json"
print -r -- 103 > "$fixture_root/commit-$bad_commit.id"
REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" FIXTURE_ROOT="$fixture_root" \
  "$ROOT/scripts/verify-release-ready-main-ci.sh" "$bad_commit" main > "$WORK_DIR/modern-pass.log"
jq '.jobs[1].steps |= map(select(.name != "Build release configuration"))' \
  "$fixture_root/run-103.json" > "$WORK_DIR/incomplete-run.json"
/bin/mv "$WORK_DIR/incomplete-run.json" "$fixture_root/run-103.json"
if REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" FIXTURE_ROOT="$fixture_root" \
    "$ROOT/scripts/verify-release-ready-main-ci.sh" "$bad_commit" main > "$WORK_DIR/incomplete.log" 2>&1; then
  print -u2 "release gate accepted an incomplete public product lane"
  exit 1
fi
print "MODERN PRODUCT PROOF FIXTURE PASS"

# A control-plane run reuses the latest complete public product proof.
write_run_json 103 "$bad_commit" full
jq '.jobs |= map(.name = ("Public " + .name))' "$fixture_root/run-103.json" > "$WORK_DIR/modern-run.json"
/bin/mv "$WORK_DIR/modern-run.json" "$fixture_root/run-103.json"
/bin/mkdir -p "$source_repo/scripts"
print -r -- fixture > "$source_repo/scripts/stage-macos-preview.sh"
/usr/bin/git -C "$source_repo" add scripts/stage-macos-preview.sh
/usr/bin/git -C "$source_repo" commit -q -m 'control-plane change'
/usr/bin/git -C "$source_repo" push -q origin main
control_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"
write_run_json 104 "$control_commit" full
jq '.jobs |= map(
  .name |= sub("^Swift tests and build"; "Release script checks") |
  .steps = [{name:"Run release control-plane fixture",conclusion:"success"}]
)' "$fixture_root/run-104.json" > "$WORK_DIR/control-run.json"
/bin/mv "$WORK_DIR/control-run.json" "$fixture_root/run-104.json"
print -r -- 104 > "$fixture_root/commit-$control_commit.id"
REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" FIXTURE_ROOT="$fixture_root" \
  RELEASE_READY_PROOF_OUTPUT="$WORK_DIR/control-proof.json" \
  "$ROOT/scripts/verify-release-ready-main-ci.sh" "$control_commit" main > "$WORK_DIR/control-pass.log"
jq -e --arg commit "$bad_commit" '.productProofCommit == $commit' "$WORK_DIR/control-proof.json" >/dev/null

# Subsequent manual tooling cannot be mistaken for a fresh product proof.
/bin/mkdir -p "$source_repo/script"
print -r -- fixture > "$source_repo/script/build_and_run.sh"
/usr/bin/git -C "$source_repo" add .
/usr/bin/git -C "$source_repo" commit -q -m 'manual tooling change'
/usr/bin/git -C "$source_repo" push -q origin main
tooling_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"
write_run_json 105 "$tooling_commit" docs
jq '.jobs |= map(.name = ("Public " + .name) |
  .steps |= map(if .name == "Run documentation checks" then .name = "Run tooling checks" else . end)
)' "$fixture_root/run-105.json" > "$WORK_DIR/tooling-run.json"
/bin/mv "$WORK_DIR/tooling-run.json" "$fixture_root/run-105.json"
print -r -- 105 > "$fixture_root/commit-$tooling_commit.id"
REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" FIXTURE_ROOT="$fixture_root" \
  RELEASE_READY_PROOF_OUTPUT="$WORK_DIR/tooling-proof.json" \
  "$ROOT/scripts/verify-release-ready-main-ci.sh" "$tooling_commit" main > "$WORK_DIR/tooling-pass.log"
jq -e --arg commit "$bad_commit" '.productProofCommit == $commit' "$WORK_DIR/tooling-proof.json" >/dev/null
print "CONTROL AND TOOLING PROOF FIXTURE PASS"

# A repository-only run must inherit a real product proof, not become one.
# Remove the fixture-only control/tooling paths recoverably to isolate the diff.
/bin/mv "$source_repo/scripts/stage-macos-preview.sh" "$WORK_DIR/stage-macos-preview.saved"
/bin/mv "$source_repo/script/build_and_run.sh" "$WORK_DIR/build-and-run.saved"
print -r -- fixture > "$source_repo/scripts/verify-repository-governance.sh"
print -r -- fixture > "$source_repo/AGENTS.md"
/usr/bin/git -C "$source_repo" add -A
/usr/bin/git -C "$source_repo" commit -q -m 'repository-only change'
/usr/bin/git -C "$source_repo" push -q origin main
repository_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"
write_run_json 106 "$repository_commit" docs
jq '.jobs |= map(.name = ("Public " + .name) |
  .steps |= map(if .name == "Run documentation checks" then .name = "Run repository checks" else . end)
)' "$fixture_root/run-106.json" > "$WORK_DIR/repository-run.json"
/bin/mv "$WORK_DIR/repository-run.json" "$fixture_root/run-106.json"
print -r -- 106 > "$fixture_root/commit-$repository_commit.id"
REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" FIXTURE_ROOT="$fixture_root" \
  RELEASE_READY_PROOF_OUTPUT="$WORK_DIR/repository-proof.json" \
  "$ROOT/scripts/verify-release-ready-main-ci.sh" "$repository_commit" main > "$WORK_DIR/repository-pass.log"
jq -e --arg commit "$bad_commit" \
  '.productProofCommit == $commit and .sourceCiRunId == 106 and .productCiRunId == 103' \
  "$WORK_DIR/repository-proof.json" >/dev/null

# Reject a failed check, wrong source identity or PR proof even if the run is green.
for mutation in \
  '.jobs[1].steps[0].conclusion = "failure"' \
  '.headSha = "0000000000000000000000000000000000000000"' \
  '.event = "pull_request"'; do
  /bin/cp "$fixture_root/run-106.json" "$WORK_DIR/repository-original.json"
  jq "$mutation" "$WORK_DIR/repository-original.json" > "$fixture_root/run-106.json"
  if REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" FIXTURE_ROOT="$fixture_root" \
      "$ROOT/scripts/verify-release-ready-main-ci.sh" "$repository_commit" main > "$WORK_DIR/rejected.log" 2>&1; then
    print -u2 "release gate accepted invalid repository CI evidence"
    exit 1
  fi
  /bin/mv "$WORK_DIR/repository-original.json" "$fixture_root/run-106.json"
done

print -r -- 'unverified product change' > "$source_repo/Sources/Product.swift"
/usr/bin/git -C "$source_repo" add .
/usr/bin/git -C "$source_repo" commit -q -m 'mixed repository and product change'
/usr/bin/git -C "$source_repo" push -q origin main
mixed_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"
jq --arg sha "$mixed_commit" '.headSha = $sha' "$fixture_root/run-106.json" > "$fixture_root/run-107.json"
print -r -- 107 > "$fixture_root/commit-$mixed_commit.id"
if REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" FIXTURE_ROOT="$fixture_root" \
    "$ROOT/scripts/verify-release-ready-main-ci.sh" "$mixed_commit" main > "$WORK_DIR/mixed-rejected.log" 2>&1; then
  print -u2 "repository checks concealed an unverified product change"
  exit 1
fi
/usr/bin/grep -Fq 'source changes after the inherited product proof are not docs-only' "$WORK_DIR/mixed-rejected.log"
print "REPOSITORY PROOF INHERITANCE AND REJECTION FIXTURE PASS"

# Consolidated jobs must prove both public builds. Private integration has its own
# manually dispatched workflow and is never a prerequisite for public CI.
write_run_json 108 "$mixed_commit" full
jq '
  def passed($name): {name:$name, conclusion:"success"};
  def job($name; $steps): {name:$name, status:"completed", conclusion:"success", steps:$steps};
  [passed("Build release configuration (Apple Silicon)"),
   passed("Build release configuration (Intel Ventura)")] as $builds |
  .jobs = [
    job("Classify changed files"; []),
    job("Public Swift tests and dual-architecture build";
      [passed("Run Swift tests"), passed("Run project self-test"),
       passed("Run core first-voice journey gate")] + $builds),
    job("Swift tests and build (Apple Silicon)"; [passed("Require every applicable macOS CI lane")]),
    job("Swift tests and build (Intel Ventura)"; [passed("Require every applicable macOS CI lane")])
  ]' "$fixture_root/run-108.json" > "$WORK_DIR/consolidated.json"
/bin/cp "$WORK_DIR/consolidated.json" "$fixture_root/run-108.json"
print -r -- 108 > "$fixture_root/commit-$mixed_commit.id"
REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" FIXTURE_ROOT="$fixture_root" \
  "$ROOT/scripts/verify-release-ready-main-ci.sh" "$mixed_commit" main > "$WORK_DIR/consolidated-pass.log"
for mutation in \
  '.jobs[1].steps |= map(select(.name != "Build release configuration (Intel Ventura)"))' \
  '.jobs[1].steps |= map(select(.name != "Build release configuration (Apple Silicon)"))' \
  '.jobs[3].steps |= map(select(.name != "Require every applicable macOS CI lane"))' \
  '.jobs[3].conclusion = "failure"' \
  '.jobs[3].conclusion = "cancelled"' \
  '.jobs[3].conclusion = "skipped"' \
  '.jobs[0].conclusion = "failure"' \
  '.jobs[2].conclusion = "failure"' \
  '.event = "pull_request"' \
  '.headSha = "0000000000000000000000000000000000000000"'; do
  jq "$mutation" "$WORK_DIR/consolidated.json" > "$fixture_root/run-108.json"
  if REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" FIXTURE_ROOT="$fixture_root" \
      "$ROOT/scripts/verify-release-ready-main-ci.sh" "$mixed_commit" main > "$WORK_DIR/consolidated-rejected.log" 2>&1; then
    print -u2 "release gate accepted incomplete consolidated product evidence: $mutation"
    exit 1
  fi
done
/bin/cp "$WORK_DIR/consolidated.json" "$fixture_root/run-108.json"

# Modern lightweight and control-only jobs inherit, never substitute for product proof.
for lightweight in docs tooling repository control; do
  print -r -- "$lightweight" > "$source_repo/README.md"
  if [[ "$lightweight" == control ]]; then
    print -r -- fixture > "$source_repo/scripts/stage-macos-preview.sh"
  fi
  /usr/bin/git -C "$source_repo" add .
  /usr/bin/git -C "$source_repo" commit -q -m "consolidated $lightweight fixture"
  /usr/bin/git -C "$source_repo" push -q origin main
  lightweight_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"
  case "$lightweight" in
    docs) check_step='Run documentation checks' ;;
    tooling) check_step='Run tooling checks' ;;
    repository) check_step='Run repository checks' ;;
    control) check_step='Run release control-plane fixture' ;;
  esac
  jq --arg sha "$lightweight_commit" --arg step "$check_step" '
    .headSha = $sha | .jobs = [.jobs[1] |
      .steps = [{name:$step,conclusion:"success"}]]' \
    "$WORK_DIR/consolidated.json" > "$fixture_root/run-109.json"
  print -r -- 109 > "$fixture_root/commit-$lightweight_commit.id"
  REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" FIXTURE_ROOT="$fixture_root" \
    RELEASE_READY_PROOF_OUTPUT="$WORK_DIR/lightweight-proof.json" \
    "$ROOT/scripts/verify-release-ready-main-ci.sh" "$lightweight_commit" main > "$WORK_DIR/lightweight-pass.log"
  jq -e --arg commit "$mixed_commit" '.productProofCommit == $commit and .productCiRunId == 108' \
    "$WORK_DIR/lightweight-proof.json" >/dev/null
done
print "CONSOLIDATED CI PROOF AND REJECTION FIXTURE PASS"

)

test_metadata_ready_ci() (
ROOT="$SCRIPT_ROOT"
export RELEASE_CONTROL_PLANE_DIFF_BIN="$ROOT/scripts/verify-release-control-plane-diff.sh"
WORK_DIR="$(/usr/bin/mktemp -d /private/tmp/sayall-release-metadata-gate-test.XXXXXX)"
cleanup() {
  local trash_root="$HOME/.Trash"
  local trash_target="$trash_root/sayall-release-metadata-gate-test.$(/bin/date +%s).$.$RANDOM"
  /bin/mkdir -p "$trash_root"
  [[ -d "$WORK_DIR" ]] && /bin/mv "$WORK_DIR" "$trash_target"
}
trap cleanup EXIT

source_remote="$WORK_DIR/source-remote.git"
source_repo="$WORK_DIR/source-repo"
fixture_root="$WORK_DIR/gh-fixtures"
/usr/bin/git init -q --bare "$source_remote"
/usr/bin/git init -q "$source_repo"
/usr/bin/git -C "$source_repo" config user.name "Release Metadata Gate Fixture"
/usr/bin/git -C "$source_repo" config user.email "release-metadata-gate-fixture@example.invalid"
/bin/mkdir -p "$source_repo/Sources" "$source_repo/Resources/zh-Hans.lproj" "$source_repo/Resources/en.lproj" "$fixture_root"
print -r -- 'product baseline' > "$source_repo/Sources/Product.swift"
cat > "$source_repo/Resources/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>com.example.metadata-gate</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
</dict>
</plist>
PLIST
print -r -- '## 1.0.0（预发布）' > "$source_repo/Resources/zh-Hans.lproj/ReleaseHistory.md"
print -r -- '## 1.0.0 (Pre-release)' > "$source_repo/Resources/en.lproj/ReleaseHistory.md"
/usr/bin/git -C "$source_repo" add .
/usr/bin/git -C "$source_repo" commit -q -m 'full product baseline'
/usr/bin/git -C "$source_repo" branch -M main
/usr/bin/git -C "$source_repo" remote add origin "$source_remote"
/usr/bin/git -C "$source_repo" push -q origin main
product_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"

python3 - "$source_repo/Resources/Info.plist" <<'PY'
from pathlib import Path
import re
import sys
path = Path(sys.argv[1])
data = path.read_text()
for key, value in (("CFBundleShortVersionString", "1.0.1"), ("CFBundleVersion", "2")):
    data = re.sub(
        rf"(<key>{key}</key>\s*<string>)[^<]*(</string>)",
        lambda match: match.group(1) + value + match.group(2),
        data,
        count=1,
    )
path.write_text(data)
PY
python3 - "$source_repo/Resources/zh-Hans.lproj/ReleaseHistory.md" '## 1.0.1（预发布）' <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
path.write_text(sys.argv[2] + "\n\n- fixture\n\n" + path.read_text())
PY
python3 - "$source_repo/Resources/en.lproj/ReleaseHistory.md" '## 1.0.1 (Pre-release)' <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
path.write_text(sys.argv[2] + "\n\n- fixture\n\n" + path.read_text())
PY
/usr/bin/git -C "$source_repo" add .
/usr/bin/git -C "$source_repo" commit -q -m 'release metadata change'
/usr/bin/git -C "$source_repo" push -q origin main
metadata_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"

cat > "$WORK_DIR/fake-gh" <<'GH'
#!/bin/zsh
set -euo pipefail
fixture_root="${FIXTURE_ROOT:?}"
if [[ "$1" == run && "$2" == list ]]; then
  commit=""
  previous=""
  for argument in "$@"; do
    if [[ "$previous" == "--commit" ]]; then commit="$argument"; fi
    previous="$argument"
  done
  [[ -r "$fixture_root/commit-$commit.id" ]] || exit 1
  /bin/cat "$fixture_root/commit-$commit.id"
  exit 0
fi
if [[ "$1" == run && "$2" == view ]]; then
  cat "$fixture_root/run-$3.json"
  exit 0
fi
exit 1
GH
/bin/chmod 755 "$WORK_DIR/fake-gh"

write_metadata_run() {
  local run_id="$1" commit="$2" mode="$3"
  jq -n --arg sha "$commit" --arg url "https://github.example.invalid/runs/$run_id" --arg mode "$mode" '
    {
      workflowName: "macOS CI", event: "push", status: "completed", conclusion: "success",
      headBranch: "main", headSha: $sha, url: $url, updatedAt: "2026-09-27T00:00:00Z",
      jobs: [
        {name: "Swift tests and build (Apple Silicon)", status: "completed", conclusion: "success",
         steps: (if $mode == "full" then [
           {name: "Run Swift tests", conclusion: "success"},
           {name: "Run project self-test", conclusion: "success"},
           {name: "Build release configuration", conclusion: "success"}
         ] else [{name: "Run release metadata checks", conclusion: "success"}] end)},
        {name: "Swift tests and build (Intel Ventura)", status: "completed", conclusion: "success",
         steps: (if $mode == "full" then [
           {name: "Run Swift tests", conclusion: "success"},
           {name: "Run project self-test", conclusion: "success"},
           {name: "Build release configuration", conclusion: "success"}
         ] else [{name: "Run release metadata checks", conclusion: "success"}] end)}
      ]
    }' > "$fixture_root/run-$run_id.json"
}
write_metadata_run 220 "$product_commit" full
write_metadata_run 221 "$metadata_commit" metadata
print -r -- 220 > "$fixture_root/commit-$product_commit.id"
print -r -- 221 > "$fixture_root/commit-$metadata_commit.id"
REPOSITORY_ROOT="$source_repo" GH_BIN="$WORK_DIR/fake-gh" FIXTURE_ROOT="$fixture_root" \
  RELEASE_READY_PROOF_OUTPUT="$WORK_DIR/metadata-proof.json" \
  "$ROOT/scripts/verify-release-ready-main-ci.sh" "$metadata_commit" main > "$WORK_DIR/metadata-pass.log"
jq -e --arg candidate "$metadata_commit" --arg product "$product_commit" \
  '.candidateCommit == $candidate and .productProofCommit == $product' "$WORK_DIR/metadata-proof.json" >/dev/null

print -r -- 'product change after metadata' > "$source_repo/Sources/Product.swift"
/usr/bin/git -C "$source_repo" add .
/usr/bin/git -C "$source_repo" commit -q -m 'product change with metadata CI'
/usr/bin/git -C "$source_repo" push -q origin main
mixed_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"
write_metadata_run 222 "$mixed_commit" metadata
print -r -- 222 > "$fixture_root/commit-$mixed_commit.id"
if REPOSITORY_ROOT="$source_repo" GH_BIN="$WORK_DIR/fake-gh" FIXTURE_ROOT="$fixture_root" \
    "$ROOT/scripts/verify-release-ready-main-ci.sh" "$mixed_commit" main > "$WORK_DIR/metadata-rejected.log" 2>&1; then
  print -u2 "release metadata gate accepted a product change"
  exit 1
fi
/usr/bin/grep -Fq 'source changes after the inherited product proof are not release-metadata-only' "$WORK_DIR/metadata-rejected.log"
print "RELEASE METADATA READY CI FIXTURE PASS"
)

test_metadata() (
ROOT="$SCRIPT_ROOT"
WORK_DIR="$(/usr/bin/mktemp -d /private/tmp/sayall-prepare-preview-release-test.XXXXXX)"
ORIGIN="$WORK_DIR/origin.git"
CHECKOUT="$WORK_DIR/checkout"
BRANCH="$WORK_DIR/metadata"
FAKE_GH="$WORK_DIR/fake-gh"

cleanup() {
  local trash_root="$HOME/.Trash"
  local trash_target="$trash_root/sayall-prepare-preview-release-test.$(/bin/date +%s).$$.$RANDOM"
  /bin/mkdir -p "$trash_root"
  [[ -d "$WORK_DIR" ]] && /bin/mv "$WORK_DIR" "$trash_target"
}
trap cleanup EXIT

/usr/bin/git init -q --bare "$ORIGIN"
/usr/bin/git clone -q "$ORIGIN" "$CHECKOUT"
/bin/mkdir -p "$CHECKOUT/Resources/zh-Hans.lproj" "$CHECKOUT/Resources/en.lproj" "$CHECKOUT/scripts"
/bin/cp "$ROOT/scripts/prepare-preview-release.sh" "$CHECKOUT/scripts/prepare-preview-release.sh"
/bin/cp "$ROOT/scripts/verify-preview-cdn-availability.sh" "$CHECKOUT/scripts/verify-preview-cdn-availability.sh"
/bin/chmod 755 "$CHECKOUT/scripts/prepare-preview-release.sh"
/bin/chmod 755 "$CHECKOUT/scripts/verify-preview-cdn-availability.sh"
/bin/mkdir -p "$CHECKOUT/config"
/bin/cp "$ROOT/config/release-assets.json" "$CHECKOUT/config/"
/bin/cp "$ROOT/scripts/release-assets.py" "$CHECKOUT/scripts/"
print -r -- '<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleShortVersionString</key><string>1.9.10</string>
<key>CFBundleVersion</key><string>139</string>
</dict></plist>' > "$CHECKOUT/Resources/Info.plist"
print -r -- '# History

## 1.9.10

- Previous.' > "$CHECKOUT/Resources/zh-Hans.lproj/ReleaseHistory.md"
print -r -- '# History

## 1.9.10

- Previous.' > "$CHECKOUT/Resources/en.lproj/ReleaseHistory.md"
/usr/bin/git -C "$CHECKOUT" add .
/usr/bin/git -C "$CHECKOUT" -c user.name=Fixture -c user.email=fixture@example.invalid commit -q -m base
/usr/bin/git -C "$CHECKOUT" branch -M main
/usr/bin/git -C "$CHECKOUT" tag v1.9.10
/usr/bin/git -C "$CHECKOUT" push -q origin main --tags
/usr/bin/git clone -q "$ORIGIN" "$BRANCH"
/usr/bin/git -C "$BRANCH" checkout -q -b codex/release-metadata origin/main

print -r -- '#!/bin/zsh
set -euo pipefail
if [[ "$1" == release && "$2" == list ]]; then
  print -r -- "[{\"tagName\":\"windows-2.0.0-local.20261217\"},{\"tagName\":\"windows-2.0.0-local.20261213-4\"},{\"tagName\":\"v2.0.0-local.271\"},{\"tagName\":\"v2.0.5-local.393\"},{\"tagName\":\"v2.0.6-local.394\"},{\"tagName\":\"remote-mic-1.8.5-intel-ventura-test-build66-20260812\"}]" \
    | /usr/bin/jq -r "${@[-1]}"
  exit 0
fi
if [[ "$1" == api && "$2" == --include ]]; then
  print -r -- "HTTP/2.0 404 Not Found"
  exit 1
fi
print -u2 -- "unexpected fake gh invocation: $*"
exit 1' > "$FAKE_GH"
/bin/chmod 755 "$FAKE_GH"

FAKE_BIN="$WORK_DIR/bin"
/bin/mkdir -p "$FAKE_BIN"
print -r -- '#!/bin/zsh
set -euo pipefail
if [[ "$*" == *release-contract.json* ]]; then
  /bin/cp "$CDN_CONTRACT_FIXTURE" "${@[-1]}"
else
  print -rn -- 404
fi' > "$FAKE_BIN/curl"
export CDN_CONTRACT_FIXTURE="$ROOT/config/release-assets.json"
/bin/chmod 755 "$FAKE_BIN/curl"

zh_notes="$WORK_DIR/zh.md"
en_notes="$WORK_DIR/en.md"
print -r -- '- 修复预览发布流程。' > "$zh_notes"
print -r -- '- Improved preview release flow.' > "$en_notes"

PATH="$FAKE_BIN:$PATH" REPOSITORY_ROOT="$BRANCH" GH_BIN="$FAKE_GH" \
  "$BRANCH/scripts/prepare-preview-release.sh" 1.9.10 1 "$zh_notes" "$en_notes" \
  > "$WORK_DIR/result.txt"

/usr/bin/grep -Fq 'SELECTED_VERSION: 1.9.11' "$WORK_DIR/result.txt"
/usr/bin/grep -Fq 'SELECTED_BUILD: 404' "$WORK_DIR/result.txt"
test "$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$BRANCH/Resources/Info.plist")" = 1.9.11
test "$(/usr/bin/plutil -extract CFBundleVersion raw -o - "$BRANCH/Resources/Info.plist")" = 404
test "$(/usr/bin/git -C "$BRANCH" diff --name-only | LC_ALL=C /usr/bin/sort)" = \
  $'Resources/Info.plist\nResources/en.lproj/ReleaseHistory.md\nResources/zh-Hans.lproj/ReleaseHistory.md'
/usr/bin/grep -Fq '## 1.9.11（预发布）' "$BRANCH/Resources/zh-Hans.lproj/ReleaseHistory.md"
/usr/bin/grep -Fq '## 1.9.11 (Pre-release)' "$BRANCH/Resources/en.lproj/ReleaseHistory.md"

print -r -- 'bundle base' > "$CHECKOUT/bundle-extra.txt"
/usr/bin/git -C "$CHECKOUT" add bundle-extra.txt
/usr/bin/git -C "$CHECKOUT" -c user.name=Fixture -c user.email=fixture@example.invalid commit -q -m 'bundle extra base'
/usr/bin/git -C "$CHECKOUT" push -q origin main
BUNDLE_BRANCH="$WORK_DIR/bundle-branch"
/usr/bin/git clone -q "$ORIGIN" "$BUNDLE_BRANCH"
/usr/bin/git -C "$BUNDLE_BRANCH" checkout -q -b codex/release-bundle origin/main
print -r -- 'bundle fixture changed' > "$BUNDLE_BRANCH/bundle-extra.txt"
PATH="$FAKE_BIN:$PATH" REPOSITORY_ROOT="$BUNDLE_BRANCH" GH_BIN="$FAKE_GH" PREVIEW_RELEASE_BUNDLE=1 PREVIEW_RELEASE_EXTRA_PATHS=bundle-extra.txt "$BUNDLE_BRANCH/scripts/prepare-preview-release.sh" 1.9.12 1 "$zh_notes" "$en_notes" > "$WORK_DIR/bundle-result.txt"
/usr/bin/grep -Fq 'SELECTED_VERSION: 1.9.12' "$WORK_DIR/bundle-result.txt"
/usr/bin/grep -Fq 'PREVIEW_RELEASE_BUNDLE: 1' "$WORK_DIR/bundle-result.txt"
test "$(/usr/bin/git -C "$BUNDLE_BRANCH" diff --name-only | LC_ALL=C /usr/bin/sort)" = \
  $'Resources/Info.plist\nResources/en.lproj/ReleaseHistory.md\nResources/zh-Hans.lproj/ReleaseHistory.md\nbundle-extra.txt'
/usr/bin/grep -Fq '## 1.9.12（预发布）' "$BUNDLE_BRANCH/Resources/zh-Hans.lproj/ReleaseHistory.md"

ERROR_BRANCH="$WORK_DIR/error-branch"
ERROR_GH="$WORK_DIR/error-gh"
/usr/bin/git clone -q "$ORIGIN" "$ERROR_BRANCH"
/usr/bin/git -C "$ERROR_BRANCH" checkout -q -b codex/release-metadata-error origin/main
print -r -- '#!/bin/zsh
set -euo pipefail
if [[ "$1" == release && "$2" == list ]]; then
  print -rn -- 394
  exit 0
fi
if [[ "$1" == api && "$2" == --include ]]; then
  print -r -- "HTTP/2.0 500 Internal Server Error"
  exit 1
fi
exit 1' > "$ERROR_GH"
/bin/chmod 755 "$ERROR_GH"
if PATH="$FAKE_BIN:$PATH" REPOSITORY_ROOT="$ERROR_BRANCH" GH_BIN="$ERROR_GH" \
  "$ERROR_BRANCH/scripts/prepare-preview-release.sh" 1.9.11 141 "$zh_notes" "$en_notes" \
  > "$WORK_DIR/error-result.txt" 2> "$WORK_DIR/error-stderr.txt"; then
  print -u2 "prepare-preview-release treated a GitHub error as an available version"
  exit 1
fi
/usr/bin/grep -Fq 'unable to check GitHub Release v1.9.11 (HTTP 500' "$WORK_DIR/error-stderr.txt"
test "$(/usr/bin/git -C "$ERROR_BRANCH" status --porcelain)" = ""

REMOTE_ERROR_BRANCH="$WORK_DIR/remote-error-branch"
REMOTE_ERROR_GH="$WORK_DIR/remote-error-gh"
/usr/bin/git clone -q "$ORIGIN" "$REMOTE_ERROR_BRANCH"
/usr/bin/git -C "$REMOTE_ERROR_BRANCH" checkout -q -b codex/release-metadata-remote-error origin/main
print -r -- '#!/bin/zsh
set -euo pipefail
exit 1' > "$REMOTE_ERROR_GH"
/bin/chmod 755 "$REMOTE_ERROR_GH"
if PATH="$FAKE_BIN:$PATH" REPOSITORY_ROOT="$REMOTE_ERROR_BRANCH" GH_BIN="$REMOTE_ERROR_GH" \
  "$REMOTE_ERROR_BRANCH/scripts/prepare-preview-release.sh" 1.9.11 141 "$zh_notes" "$en_notes" \
  > "$WORK_DIR/remote-error-result.txt" 2> "$WORK_DIR/remote-error-stderr.txt"; then
  print -u2 "prepare-preview-release guessed a Build number without readable private Draft tags"
  exit 1
fi
/usr/bin/grep -Fq 'unable to read remote private Draft build tags from GetSayAll/SayAll' \
  "$WORK_DIR/remote-error-stderr.txt"
test "$(/usr/bin/git -C "$REMOTE_ERROR_BRANCH" status --porcelain)" = ""

test -x "$ROOT/scripts/prepare-preview-release-bundle.sh"
/usr/bin/grep -Fq 'sync-installer-privacy-policy.py' "$ROOT/scripts/prepare-preview-release-bundle.sh"
/usr/bin/grep -Fq 'private-platform-version' "$ROOT/scripts/prepare-preview-release-bundle.sh"
/usr/bin/grep -Fq 'PREVIEW_RELEASE_BUNDLE=1' "$ROOT/scripts/prepare-preview-release-bundle.sh"
print "PREVIEW RELEASE PREPARATION FIXTURE PASS"

)

test_flow() (
export SAYALL_PRIVATE_PLATFORM_MODE=public
ROOT="$SCRIPT_ROOT"
WORK_DIR="$(/usr/bin/mktemp -d /private/tmp/sayall-macos-release-flow-test.XXXXXX)"

cleanup() {
  local trash_root="$HOME/.Trash"
  local trash_target="$trash_root/sayall-macos-release-flow-test.$(/bin/date +%s).$$.$RANDOM"
  /bin/mkdir -p "$trash_root"
  [[ -d "$WORK_DIR" ]] && /bin/mv "$WORK_DIR" "$trash_target"
}
trap cleanup EXIT

for script in \
  prepare-preview-release.sh stage-macos-preview.sh prepare-public-release-assets.sh \
  verify-public-release-source.sh \
  verify-preview-cdn-availability.sh \
  verify-release-readiness.sh \
  verify-staged-release-assets.sh recover-preview-stage.sh publish-staged-preview.sh \
  publish-preview-release.sh promote-preview-release.sh prepare-staged-preview-ui-test.sh \
  verify-release-metadata.sh verify-preview-ui-assets.sh \
  record-preview-ui-attestation.sh; do
  [[ -x "$ROOT/scripts/$script" ]] || {
    print -u2 "release helper is not executable: $script"
    exit 1
  }
done

for script in \
  prepare-preview-release.sh stage-macos-preview.sh prepare-public-release-assets.sh \
  verify-public-release-source.sh \
  verify-preview-cdn-availability.sh \
  verify-release-readiness.sh \
  recover-preview-stage.sh publish-staged-preview.sh publish-preview-release.sh \
  promote-preview-release.sh prepare-staged-preview-ui-test.sh \
  verify-release-metadata.sh verify-preview-ui-assets.sh \
  record-preview-ui-attestation.sh; do
  case "$script" in
    prepare-public-release-assets.sh|stage-macos-preview.sh|prepare-preview-release.sh)
      zsh -n "$ROOT/scripts/$script" ;;
    *)
      bash -n "$ROOT/scripts/$script" ;;
  esac
done

test_ready_ci
test_metadata_ready_ci
python3 "$ROOT/scripts/test-private-platform.py"

package_workflow="$ROOT/.github/workflows/mac-release-package.yml"
publication_workflow="$ROOT/.github/workflows/mac-preview-publication.yml"
stable_workflow="$ROOT/.github/workflows/mac-stable-promote.yml"
ci_workflow="$ROOT/.github/workflows/mac-ci.yml"
python3 - "$ci_workflow" <<'PYTHON'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
assert source.index("- name: Run release control-plane fixture") < source.index("- name: Run Swift tests")
assert source.count("./scripts/test-macos-release-flow.sh") == 1
assert source.count("--skip releaseControlPlaneFixtureHasExecutableRegressionCoverage") == 2
assert "Run release metadata checks" in source
assert "release_metadata_only" in source
PYTHON
python3 - "$package_workflow" <<'PYTHON'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
sign_step = source.split("- name: Sign, notarize, staple, and verify both variants", 1)[1]
sign_step = sign_step.split("- name: Prepare canonical public asset bundle", 1)[0]
assert "EXPECTED_COMMIT: ${{ inputs.expected_commit }}" in sign_step
PYTHON

private_ci_workflow="$ROOT/.github/workflows/mac-private-ci.yml"
notarize_release="$ROOT/scripts/notarize-release.sh"
opus_build="$ROOT/scripts/build-apple-remote-opus.sh"

/usr/bin/grep -Fq 'RELEASE_SWIFT_BUILD_TIMEOUT_SECONDS="${RELEASE_SWIFT_BUILD_TIMEOUT_SECONDS:-750}"' \
  "$notarize_release"
/usr/bin/grep -Fq 'RELEASE_CACHE_SOURCE_KEY' "$notarize_release"
/usr/bin/grep -Fq 'merge-base --is-ancestor origin/main HEAD' "$notarize_release"
/usr/bin/grep -Fq '/private/tmp/remote-mic-swiftpm/$RELEASE_CACHE_SOURCE_KEY' "$notarize_release"

/usr/bin/grep -Fq -- 'verify-release-asset-source.sh' "$ROOT/scripts/package-macos-release-in-actions.sh" || {
  print -u2 "CI packaging must read the source commit back from every artifact"
  exit 1
}
/usr/bin/grep -Fq -- '--disable-keychain' "$ROOT/scripts/build-app.sh"
/usr/bin/grep -Fq 'xcrun swift build --disable-keychain' "$ROOT/scripts/test.sh"
if [[ "$(/usr/bin/grep -c -- '--disable-keychain' "$ROOT/scripts/build-app.sh")" -lt 2 ]]; then
  print -u2 "local SwiftPM entry points must disable macOS Keychain credential lookup"
  exit 1
fi

/usr/bin/grep -Fq 'mode:' "$package_workflow"
/usr/bin/grep -Fq 'expected_commit:' "$package_workflow"
/usr/bin/grep -Fq 'source_branch:' "$package_workflow"
/usr/bin/grep -Fq 'INCLUDE_SAYALL_AI: ${{ inputs.include_ai && '\''1'\'' || '\''0'\'' }}' "$package_workflow"
/usr/bin/grep -Fq 'INCLUDE_SAYALL_AI="${INCLUDE_SAYALL_AI:-0}"' "$ROOT/scripts/stage-macos-preview.sh"
/usr/bin/grep -Fq -- 'include_ai=$include_ai' "$ROOT/scripts/stage-macos-preview.sh"
/usr/bin/grep -Fq 'phased_rollout_interval:' "$package_workflow"
phased_input="$(/usr/bin/awk '/^      phased_rollout_interval:/ { capture=1; next } capture && /^concurrency:/ { exit } capture { print }' "$package_workflow")"
print -r -- "$phased_input" | /usr/bin/grep -Fq 'default: "86400"'
print -r -- "$phased_input" | /usr/bin/grep -Fq 'type: string'
/usr/bin/grep -Fq 'SPARKLE_PHASED_ROLLOUT_INTERVAL: ${{ inputs.phased_rollout_interval }}' "$package_workflow"
[[ "$(/usr/bin/grep -Fc '[[ "$SPARKLE_PHASED_ROLLOUT_INTERVAL" =~ ^(0|[1-9][0-9]{0,17})$ ]]' "$package_workflow")" -eq 2 ]]
[[ "$(/usr/bin/grep -Fc 'phased_rollout_interval must be a non-negative integer number of seconds that fits in a 64-bit integer' "$package_workflow")" -eq 2 ]]
/usr/bin/grep -Fq 'SPARKLE_PHASED_ROLLOUT_INTERVAL="${SPARKLE_PHASED_ROLLOUT_INTERVAL:-86400}"' "$notarize_release"
/usr/bin/grep -Fq 'export SPARKLE_PHASED_ROLLOUT_INTERVAL' "$notarize_release"
/usr/bin/grep -Fq -- '--phased-rollout-interval' "$notarize_release"
/usr/bin/grep -Fq 'phased_rollout_args=()' "$notarize_release"
/usr/bin/grep -Fq 'if [[ "$SPARKLE_PHASED_ROLLOUT_INTERVAL" != "0" ]]; then' "$notarize_release"
/usr/bin/grep -Fq 'phased_rollout_args=(--phased-rollout-interval "$SPARKLE_PHASED_ROLLOUT_INTERVAL")' "$notarize_release"
/usr/bin/grep -Fq 'Sparkle appcast is missing the configured phased rollout interval' "$notarize_release"
/usr/bin/grep -Fq 'Sparkle appcast contains an unexpected phased rollout interval' "$notarize_release"
/usr/bin/grep -Fq 'SPARKLE PHASED ROLLOUT INTERVAL: $SPARKLE_PHASED_ROLLOUT_INTERVAL' "$notarize_release"
/usr/bin/grep -Fq 'SPARKLE_PHASED_ROLLOUT_INTERVAL="${SPARKLE_PHASED_ROLLOUT_INTERVAL:-86400}"' "$ROOT/scripts/stage-macos-preview.sh"
/usr/bin/grep -Fq -- 'phased_rollout_interval=$SPARKLE_PHASED_ROLLOUT_INTERVAL' "$ROOT/scripts/stage-macos-preview.sh"
for invalid_interval in invalid 1234567890123456789; do
  if SPARKLE_PHASED_ROLLOUT_INTERVAL="$invalid_interval" "$ROOT/scripts/stage-macos-preview.sh" preview > "$WORK_DIR/phased-rejected-$invalid_interval.log" 2>&1; then
    print -u2 "stage-macos-preview accepted an invalid Sparkle phased rollout interval: $invalid_interval"
    exit 1
  fi
  /usr/bin/grep -Fq 'SPARKLE_PHASED_ROLLOUT_INTERVAL must be a non-negative integer number of seconds that fits in a 64-bit integer' "$WORK_DIR/phased-rejected-$invalid_interval.log"
done
/usr/bin/grep -Fq 'Verify and prepare published private artifacts' "$package_workflow"
/usr/bin/grep -Fq 'prepare-private-artifact-package.sh' "$package_workflow"
/usr/bin/grep -Fq 'SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH=$PRIVATE_ARTIFACT_PACKAGE' "$package_workflow"
for requirement in REQUIRE_SAYALL_PRIVATE_ARTIFACT_PACKAGE REQUIRE_SAYALL_BUTTON_PROFILES \
  REQUIRE_SAYALL_COMBINATION_ACTIONS REQUIRE_SAYALL_CHROMECAST REQUIRE_SAYALL_MAC_REMOTE_PACKAGE; do
  /usr/bin/grep -Fq "$requirement=1" "$package_workflow"
done
/usr/bin/grep -Fq 'SAYALL_BUILD_CHANNEL=release' "$package_workflow"
if /usr/bin/grep -Eq 'build-private-xcframeworks|[.]private-dependencies/sayall-private-platform|[.]private-dependencies/sayall-ai' "$package_workflow"; then
  print -u2 "public staging must exclude private source checkouts and compiler fallbacks"
  exit 1
fi
ai_input="$(/usr/bin/awk '/^      include_ai:/ { capture=1; next } capture && /^concurrency:/ { exit } capture { print }' "$package_workflow")"
print -r -- "$ai_input" | /usr/bin/grep -Fq 'default: false'
print -r -- "$ai_input" | /usr/bin/grep -Fq 'type: boolean'
if INCLUDE_SAYALL_AI=1 "$ROOT/scripts/stage-macos-preview.sh" preview > "$WORK_DIR/ai-rejected.log" 2>&1; then
  print -u2 "source-only AI distribution must stop before dispatch"
  exit 1
fi
/usr/bin/grep -Fq 'published binary artifact contract' "$WORK_DIR/ai-rejected.log"
prepare_features="$(/usr/bin/awk '
  /- name: Verify and prepare published private artifacts/ { found=1; next }
  found && /run: \|/ { capture=1; next }
  capture && /^      - name:/ { exit }
  capture { print }
' "$package_workflow")"
if GH_TOKEN= /bin/bash -e -c "$prepare_features" > "$WORK_DIR/missing-private-read.log" 2>&1; then
  print -u2 "missing private attachment access must stop before preparing artifacts"
  exit 1
fi
/usr/bin/grep -Fq 'Private release attachment access is required' "$WORK_DIR/missing-private-read.log"
ai_requirement="$(/usr/bin/grep '^export REQUIRE_SAYALL_AI_PACKAGE=' "$notarize_release")"
[[ "$(env -u REQUIRE_SAYALL_AI_PACKAGE /bin/zsh -c "$ai_requirement; print -- \$REQUIRE_SAYALL_AI_PACKAGE")" == 0 ]]
[[ "$(REQUIRE_SAYALL_AI_PACKAGE=1 /bin/zsh -c "$ai_requirement; print -- \$REQUIRE_SAYALL_AI_PACKAGE")" == 1 ]]
/usr/bin/grep -Fq 'environment: mac-release' "$package_workflow"
/usr/bin/grep -Fq 'prepare-public-release-assets.sh' "$package_workflow"
/usr/bin/grep -Fq 'mac-preview-payload-v' "$package_workflow"
/usr/bin/grep -Fq 'mac-preview-stage-v' "$package_workflow"
/usr/bin/grep -Fq 'Exclude ephemeral release inputs from source status' "$package_workflow"
/usr/bin/grep -Fq '/.private-dependencies/' "$package_workflow"
/usr/bin/grep -Fq '/.private-release/' "$package_workflow"
/usr/bin/grep -Fq 'test "$TRIGGER_REF_NAME" = main' "$package_workflow"
/usr/bin/grep -Fq 'verify-public-release-source.sh' "$package_workflow"
/usr/bin/grep -Fq 'RELEASE_SWIFT_BUILD_TIMEOUT_SECONDS="${RELEASE_SWIFT_BUILD_TIMEOUT_SECONDS:-750}"' "$notarize_release"
/usr/bin/grep -Fq 'RELEASE_APP_BUILD_TIMEOUT_SECONDS="${RELEASE_APP_BUILD_TIMEOUT_SECONDS:-900}"' "$notarize_release"
/usr/bin/grep -Fq 'export RELEASE_SWIFT_BUILD_TIMEOUT_SECONDS' "$notarize_release"
for release_dependency in \
  SAYALL_AI_PACKAGE_PATH \
  SAYALL_COMBINATION_ACTIONS_PATH \
  SAYALL_BUTTON_PROFILES_PACKAGE_PATH \
  SAYALL_MAC_REMOTE_PACKAGE_PATH \
  SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH \
  SAYALL_SIRI_REMOTE_PACKAGE_PATH \
  SAYALL_CHROMECAST_PACKAGE_PATH; do
  /usr/bin/grep -Fq "export $release_dependency" "$notarize_release"
done
if [[ "$(/usr/bin/grep -c -- 'REPOSITORY_ROOT: \${{ github.workspace }}' "$package_workflow")" -lt 1 ]]; then
  print -u2 "protected package verification must point the verifier at the checked-out repository"
  exit 1
fi
/usr/bin/grep -Fq "branches: [main, 'hotfix/**']" "$ci_workflow"
/usr/bin/grep -Fq 'swift test --disable-keychain --filter BuildSigningTests' "$ci_workflow"
/usr/bin/grep -Fq 'macOS private integration CI' "$private_ci_workflow"
/usr/bin/grep -Fq 'SAYALL_PRIVATE_RELEASE_READ_TOKEN' "$package_workflow"
/usr/bin/grep -Fq 'sayall_private_platform_version' "$ci_workflow" && {
  print -u2 "public macOS CI must not resolve private dependency outputs"
  exit 1
}
/usr/bin/grep -Fq 'sayall_private_platform_version' "$package_workflow"
/usr/bin/grep -Fq 'SAYALL_PRIVATE_PLATFORM_VERSION' "$package_workflow"
/usr/bin/grep -Fq 'update-private-dependency-versions.sh' "$ROOT/.github/workflows/update-private-dependency-versions.yml"
/usr/bin/grep -Fq '[0-9]+\\.[0-9]+\\.[0-9]+' "$ROOT/scripts/verify-release-dependency-pins.sh"
/usr/bin/grep -Fq 'RELEASE_VARIANT=apple-silicon ./scripts/build-apple-remote-opus.sh' "$package_workflow"
/usr/bin/grep -Fq 'RELEASE_VARIANT=intel ./scripts/build-apple-remote-opus.sh' "$package_workflow"
/usr/bin/grep -Fq 'CONFIGURE_HOST_ARGS=(--host "$CROSS_HOST")' "$opus_build"
/usr/bin/grep -Fq 'CC="$CLANG_PATH -target $RELEASE_TRIPLE -isysroot $SDK_PATH"' "$opus_build"
if /usr/bin/grep -Fq 'must be built on a $RELEASE_ARCH host' "$opus_build"; then
  print -u2 "Apple Remote Opus must support cross-compiling the Intel release on an Apple Silicon runner"
  exit 1
fi
/usr/bin/grep -Fq 'remoteMicTestSwiftSettings.append(.define("SAYALL_MAC_REMOTE_ENABLED"))' "$ROOT/Package.swift"
if /usr/bin/grep -Eq 'SAYALL_MACRO_PLATFORM_DEPLOY_KEY' "$ci_workflow" "$package_workflow"; then
  print -u2 "private platform checkout must not use the retired deploy secret name"
  exit 1
fi
/usr/bin/grep -Fq 'Build release configuration (Apple Silicon)' "$ci_workflow"
/usr/bin/grep -Fq 'Build release configuration (Intel Ventura)' "$ci_workflow"
/usr/bin/grep -Fq 'name: Public Swift tests and dual-architecture build' "$ci_workflow"
/usr/bin/grep -Fq 'needs: [classify_changes, public_test]' "$ci_workflow"
public_job="$(/usr/bin/awk '/^  public_test:/ { capture=1 } /^  test:/ { exit } capture { print }' "$ci_workflow")"
macos_tool_setup="$(print -r -- "$public_job" | /usr/bin/awk '
  /- name: Ensure macOS CI tools/ { capture=1 }
  capture && /- name: Check patch formatting/ { exit }
  capture { print }
')"
[[ -n "$macos_tool_setup" ]]
print -r -- "$macos_tool_setup" | /usr/bin/grep -Fq \
  "if: (needs.classify_changes.outputs.product_change == 'true' || (needs.classify_changes.outputs.release_checks == 'true' && needs.classify_changes.outputs.release_metadata_only != 'true')) && steps.reusable_proof.outputs.reuse != 'true'"
print -r -- "$macos_tool_setup" | /usr/bin/grep -Fq \
  'command -v rg >/dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install ripgrep'
/usr/bin/grep -Fq 'Resolve reusable exact-tree product proof' "$ci_workflow"
/usr/bin/grep -Fq 'Run release metadata checks for release bundles' "$ci_workflow"
/usr/bin/grep -Fq "steps.reusable_proof.outputs.reuse != 'true'" "$ci_workflow"
for package_path in SAYALL_AI_PACKAGE_PATH SAYALL_PRIVATE_PLATFORM_PACKAGE_PATH SAYALL_COMBINATION_ACTIONS_PATH SAYALL_BUTTON_PROFILES_PACKAGE_PATH SAYALL_MAC_REMOTE_PACKAGE_PATH; do
  print -r -- "$public_job" | /usr/bin/grep -Fq "$package_path: \"\""
done
/usr/bin/grep -Fq 'macos-host-integration.yml' "$private_ci_workflow"
if /usr/bin/grep -Eq 'swift (test|build)|secrets[.]|SAYALL_ENABLE_PRIVATE_SWIFTPM' "$private_ci_workflow"; then
  print -u2 "private source validation must execute in the private repository"
  exit 1
fi
if [[ "$(/usr/bin/grep -c -- 'swift test --disable-keychain' "$ci_workflow")" -lt 4 ]] || \
   [[ "$(/usr/bin/grep -c -- 'swift build --disable-keychain' "$ci_workflow")" -lt 1 ]]; then
  print -u2 "public and private CI SwiftPM entry points must disable macOS Keychain lookup"
  exit 1
fi
release_gate_log="$WORK_DIR/release-private-package-gate.log"
if env \
   -u SAYALL_AI_PACKAGE_PATH \
   -u SAYALL_SIRI_REMOTE_PACKAGE_PATH \
   -u SAYALL_ENABLE_SIRI_REMOTE \
   -u SAYALL_SIRI_REMOTE_UI_ONLY \
   -u SAYALL_COMBINATION_ACTIONS_PATH \
   -u SAYALL_BUTTON_PROFILES_PACKAGE_PATH \
   -u SAYALL_TEST_BUTTON_PROFILES_FREE \
   -u SAYALL_MEMBERSHIP_ADAPTER_PACKAGE_PATH \
   -u SAYALL_MEMBERSHIP_PACKAGE_PATH \
   -u SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH \
   REQUIRE_SAYALL_MAC_REMOTE_PACKAGE=1 SAYALL_MAC_REMOTE_PACKAGE_PATH= \
   "$ROOT/scripts/build-app.sh" >"$release_gate_log" 2>&1; then
  print -u2 "release build must fail when the required Mac remote package is missing"
  exit 1
fi
/usr/bin/grep -Fq 'A SayAll Mac remote package is required for this build' "$release_gate_log"
if /usr/bin/grep -Eq 'release_mode|expected_pipeline_digest|qualification|candidateBranch|requestId|gh release|git tag|contents:[[:space:]]*write' "$package_workflow"; then
  print -u2 "protected staging workflow still contains publication or legacy qualification state"
  exit 1
fi

/usr/bin/grep -Fq 'source_run_id:' "$publication_workflow"
/usr/bin/grep -Fq 'ui_attestation_b64:' "$publication_workflow"
/usr/bin/grep -Fq 'publish-preview-release.sh' "$publication_workflow"
/usr/bin/grep -Fq 'ref: ${{ github.sha }}' "$publication_workflow"
/usr/bin/grep -Fq 'TRIGGER_REPOSITORY' "$publication_workflow"
/usr/bin/grep -Fq "github.ref_name == 'main'" "$publication_workflow"
if /usr/bin/grep -Eq 'environment:[[:space:]]*mac-release|RELEASE_AGE_IDENTITY|MATCH|NOTARY|draft:' "$publication_workflow" ||
   /usr/bin/grep -oE 'secrets[.][A-Za-z0-9_]+' "$publication_workflow" | /usr/bin/grep -Fxv 'secrets.SAYALL_FEED_SYNC_TOKEN'; then
  print -u2 "Preview publication workflow contains protected Apple inputs"
  exit 1
fi

/usr/bin/grep -Fq 'tag:' "$stable_workflow"
/usr/bin/grep -Fq 'promote-preview-release.sh' "$stable_workflow"
/usr/bin/grep -Fq 'group: mac-stable-promotion' "$stable_workflow"
/usr/bin/grep -Fq 'ref: ${{ github.sha }}' "$stable_workflow"
/usr/bin/grep -Fq 'TRIGGER_REPOSITORY' "$stable_workflow"
/usr/bin/grep -Fq "github.ref_name == 'main'" "$stable_workflow"
if /usr/bin/grep -Eq 'package-macos|codesign|notary|xcrun stapler|upload-artifact|workflow_run' "$stable_workflow"; then
  print -u2 "Stable promotion workflow still rebuilds or uploads assets"
  exit 1
fi
preflight_line="$(/usr/bin/grep -n -m1 'sync-update-feeds.mjs --preflight' "$stable_workflow" | /usr/bin/cut -d: -f1)"
promote_line="$(/usr/bin/grep -n -m1 'promote-preview-release.sh' "$stable_workflow" | /usr/bin/cut -d: -f1)"
sync_line="$(/usr/bin/grep -n -m1 'sync-update-feeds.mjs "\${{ inputs.tag }}"' "$stable_workflow" | /usr/bin/cut -d: -f1)"
verify_line="$(/usr/bin/grep -n -m1 'verify-stable-update-feed.mjs' "$stable_workflow" | /usr/bin/cut -d: -f1)"
[[ -n "$preflight_line" && -n "$promote_line" && -n "$sync_line" && -n "$verify_line" &&
   "$preflight_line" -lt "$promote_line" && "$promote_line" -lt "$sync_line" && "$sync_line" -lt "$verify_line" ]] || {
  print -u2 "Stable promotion must run preflight, promote, sync, then verify the stable feed"
  exit 1
}
if /usr/bin/grep -Fq 'download.sayall.app/mac/channels/stable' "$ROOT/scripts/promote-preview-release.sh"; then
  print -u2 "Stable promotion must not wait for the channel sync before the workflow sync step"
  exit 1
fi
/usr/bin/grep -Fq 'releases/download/$TAG/$appcast' "$ROOT/scripts/promote-preview-release.sh"
/usr/bin/grep -Fq 'releases/latest/download/$appcast' "$ROOT/scripts/promote-preview-release.sh"
node --check "$ROOT/scripts/verify-stable-update-feed.mjs"

REPOSITORY_ROOT="$ROOT" "$ROOT/scripts/verify-release-dependency-pins.sh" tokens >/dev/null

publication_source="$ROOT/scripts/publish-preview-release.sh"
recovery_source="$ROOT/scripts/recover-preview-stage.sh"
/usr/bin/grep -Fq 'PUBLISH_PUBLIC_HOOK' "$publication_source"
/usr/bin/grep -Fq 'PUBLISH_PUBLIC_HOOK' "$publication_workflow"
/usr/bin/grep -Fq 'tag_name="$tag"' "$publication_workflow"
attestation_source="$ROOT/scripts/record-preview-ui-attestation.sh"
ui_prep_source="$ROOT/scripts/prepare-staged-preview-ui-test.sh"
/usr/bin/grep -Fq -- '--ref main' "$ROOT/scripts/stage-macos-preview.sh"
/usr/bin/grep -Fq -- 'source_branch=$source_branch' "$ROOT/scripts/stage-macos-preview.sh"
/usr/bin/grep -Fq 'verify-release-readiness.sh' "$ROOT/scripts/stage-macos-preview.sh"
readiness_source="$ROOT/scripts/verify-release-readiness.sh"
/usr/bin/grep -Fq 'mac-update-feed-preflight.yml' "$readiness_source"
/usr/bin/grep -Fq 'actions/runners' "$readiness_source"
/usr/bin/grep -Fq 'sayall-private-ci' "$readiness_source"
/usr/bin/grep -Fq 'releases/latest' "$readiness_source"
/usr/bin/grep -Fq 'baseline.zip' "$readiness_source"
/usr/bin/grep -Fq 'verify-preview-cdn-availability.sh' "$readiness_source"
/usr/bin/grep -Fq 'check_runner' "$readiness_source"
/usr/bin/grep -Fq 'check_feed_preflight' "$readiness_source"
/usr/bin/grep -Fq 'check_stable_and_baseline' "$readiness_source"
/usr/bin/grep -Fq 'gh_read' "$readiness_source"
if "$readiness_source" preview v9.9.9 999 main invalid >/dev/null 2>&1; then
  print -u2 "readiness gate accepted an invalid source commit"
  exit 1
fi
fake_readiness_bin="$WORK_DIR/fake-readiness-bin"
/bin/mkdir -p "$fake_readiness_bin"
print -r -- '#!/bin/zsh
exit 0' > "$fake_readiness_bin/gh"
/bin/chmod 755 "$fake_readiness_bin/gh"
if PATH="$fake_readiness_bin:$PATH" GH_BIN="$fake_readiness_bin/gh" \
    REPOSITORY_ROOT="$ROOT" GITHUB_REPOSITORY=HD838A/remote-mic-app \
    "$readiness_source" preview v9.9.9 999 main "$(/usr/bin/git -C "$ROOT" rev-parse HEAD)" \
    > "$WORK_DIR/readiness-offline.log" 2>&1; then
  print -u2 "readiness gate accepted an offline private runner"
  exit 1
fi
/usr/bin/grep -Fq 'no online sayall-private-ci runner' "$WORK_DIR/readiness-offline.log"
/usr/bin/grep -Fq -- '--ref main' "$ROOT/scripts/publish-staged-preview.sh"
/usr/bin/grep -Fq 'origin/main' "$ROOT/scripts/promote-preview-release.sh"
/usr/bin/grep -Fq 'provenance_schema' "$ROOT/scripts/promote-preview-release.sh"
/usr/bin/grep -Fq 'Unsupported candidate provenance schema' "$ROOT/scripts/promote-preview-release.sh"
/usr/bin/grep -Fq 'legacy-release-main' "$ROOT/scripts/promote-preview-release.sh"
/usr/bin/grep -Fq 'expected_asset_count' "$ROOT/scripts/promote-preview-release.sh"
/usr/bin/grep -Fq '.schemaVersion == 4' "$ROOT/scripts/promote-preview-release.sh"
/usr/bin/grep -Fq '.head_branch == "main"' "$recovery_source"
/usr/bin/grep -Fq '.head_branch == "main"' "$ui_prep_source"
/usr/bin/grep -Fq 'PREVIEW_UI_BASELINE_ZIP' "$ui_prep_source"
/usr/bin/grep -Fq 'hotfix/vX.Y.Z' "$ROOT/scripts/verify-public-release-source.sh"
/usr/bin/grep -Fq 'SOURCE_BASE_COMMIT' "$ROOT/scripts/verify-public-release-source.sh"
/usr/bin/grep -Fq 'record-preview-ui-attestation.sh" verify' "$publication_source"
/usr/bin/grep -Fq 'Preview publication must run from exact origin/main' "$publication_source"
/usr/bin/grep -Fq 'stage-record/preview-stage-record.json' "$publication_source"
/usr/bin/grep -Fq 'staging record artifact' "$recovery_source"
/usr/bin/grep -Fq '.stagedAt | fromdateiso8601' "$recovery_source"
/usr/bin/grep -Fq '.stagedAt == $stage[0].stagedAt' "$attestation_source"
/usr/bin/grep -Fq 'verify-preview-cdn-availability.sh' "$ROOT/scripts/prepare-preview-release.sh"
/usr/bin/grep -Fq 'verify-preview-cdn-availability.sh' "$ROOT/scripts/verify-release-readiness.sh"
/usr/bin/grep -Fq 'verify-installer-privacy-policy.py' "$ROOT/scripts/stage-macos-preview.sh"
/usr/bin/grep -Fq 'verify-preview-cdn-availability.sh' "$publication_source"
/usr/bin/grep -Fq 'refusing to overwrite Release Notes' "$publication_source"
/usr/bin/grep -Fq 'actions/runs/$source_run_id/attempts/$source_run_attempt' "$ROOT/scripts/promote-preview-release.sh"
/usr/bin/grep -Fq 'actions/artifacts/$signed_artifact_id' "$ROOT/scripts/promote-preview-release.sh"
/usr/bin/grep -Fq -- '--arg commit "$source_commit"' "$ROOT/scripts/promote-preview-release.sh"
/usr/bin/grep -Fq '.id == $run' "$recovery_source"
/usr/bin/grep -Fq '.id == $artifact' "$recovery_source"
/usr/bin/grep -Fq 'zipinfo -l' "$recovery_source"
/usr/bin/grep -Fq 'zipinfo -l' "$ROOT/scripts/promote-preview-release.sh"
/usr/bin/grep -Fq 'browser_download_url' "$ui_prep_source"
/usr/bin/grep -Fq 'mac-preview-ui-payload-' "$ui_prep_source"
/usr/bin/grep -Fq 'verify-preview-ui-assets.sh' "$recovery_source"
/usr/bin/grep -Fq 'MODE="${7:-full}"' "$recovery_source"
/usr/bin/grep -Fq 'Prepare immutable UI test payload' "$package_workflow"
/usr/bin/grep -Fq 'mac-preview-ui-payload-v' "$package_workflow"
if /usr/bin/grep -Fq 'application/octet-stream' "$ui_prep_source"; then
  print -u2 "Preview UI preparation still relies on an unsupported gh API media type"
  exit 1
fi
unsafe_ui_output="$WORK_DIR/unsafe-ui-output"
if REPOSITORY_ROOT="$ROOT" GITHUB_REPOSITORY=HD838A/remote-mic-app GH_BIN="$WORK_DIR/unavailable-gh" \
    "$ui_prep_source" 1 "$unsafe_ui_output" >"$WORK_DIR/unsafe-ui-output.log" 2>&1; then
  print -u2 "Preview UI preparation accepted a temporary output directory"
  exit 1
fi
/usr/bin/grep -Fq 'outside temporary directories' "$WORK_DIR/unsafe-ui-output.log"
unsafe_worktree_output="$ROOT/.preview-ui-test-output"
if REPOSITORY_ROOT="$ROOT" GITHUB_REPOSITORY=HD838A/remote-mic-app GH_BIN="$WORK_DIR/unavailable-gh" \
    "$ui_prep_source" 1 "$unsafe_worktree_output" >"$WORK_DIR/unsafe-worktree-output.log" 2>&1; then
  print -u2 "Preview UI preparation accepted a Git worktree output directory"
  exit 1
fi
/usr/bin/grep -Fq 'outside a Git worktree' "$WORK_DIR/unsafe-worktree-output.log"
if /usr/bin/grep -Eq '\$\(\)/bin/date|date -u' "$publication_source"; then
  print -u2 "publication provenance must not use the current clock"
  exit 1
fi

# Exercise the shared main/Hotfix source gate against a local remote.
source_remote="$WORK_DIR/source-remote.git"
source_repo="$WORK_DIR/source-repo"
old_main_repo="$WORK_DIR/old-main-repo"
other_repo="$WORK_DIR/unrelated-source-repo"
/usr/bin/git init -q --bare "$source_remote"
/usr/bin/git init -q "$source_repo"
/usr/bin/git -C "$source_repo" config user.name "Release Source Fixture"
/usr/bin/git -C "$source_repo" config user.email "release-source-fixture@example.invalid"
/bin/mkdir -p "$source_repo/Resources"
/bin/cp "$ROOT/Resources/Info.plist" "$source_repo/Resources/Info.plist"
/usr/bin/plutil -replace CFBundleShortVersionString -string 1.9.21 "$source_repo/Resources/Info.plist"
/usr/bin/git -C "$source_repo" add Resources/Info.plist
/usr/bin/git -C "$source_repo" commit -q -m "stable fixture"
/usr/bin/git -C "$source_repo" branch -M main
stable_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"
/usr/bin/git -C "$source_repo" tag v1.9.21
/usr/bin/git -C "$source_repo" remote add origin "$source_remote"
/usr/bin/git -C "$source_repo" push -q origin main v1.9.21

fake_gh="$WORK_DIR/fake-gh"
print -r -- '#!/bin/zsh
set -euo pipefail
if [[ "$1" == api && "$2" == "repos/HD838A/remote-mic-app/releases/latest" ]]; then
  print -r -- '\''{"tag_name":"v1.9.21","draft":false,"prerelease":false}'\''
  exit 0
fi
exit 1' > "$fake_gh"
/bin/chmod 755 "$fake_gh"

source_guard="$ROOT/scripts/verify-public-release-source.sh"
REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" \
  "$source_guard" main "$stable_commit" 1.9.21 >/dev/null

print -r -- main-advanced > "$source_repo/main-change.txt"
/usr/bin/git -C "$source_repo" add main-change.txt
/usr/bin/git -C "$source_repo" commit -q -m "advance main fixture"
main_head="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"
/usr/bin/git -C "$source_repo" push -q origin main
REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" \
  "$source_guard" main "$main_head" 1.9.21 >/dev/null

/usr/bin/git clone -q "$source_remote" "$old_main_repo"
/usr/bin/git -C "$old_main_repo" switch -q --detach "$stable_commit"
/usr/bin/git -C "$old_main_repo" branch -f main "$stable_commit"
/usr/bin/git -C "$old_main_repo" switch -q main
if REPOSITORY_ROOT="$old_main_repo" GH_BIN="$fake_gh" \
    "$source_guard" main "$stable_commit" 1.9.21 >/dev/null 2>&1; then
  print -u2 "release source gate accepted an old main SHA"
  exit 1
fi
RELEASE_SOURCE_CHECKOUT_MODE=none RELEASE_SOURCE_REMOTE_MODE=published \
  REPOSITORY_ROOT="$old_main_repo" GH_BIN="$fake_gh" \
  "$source_guard" main "$stable_commit" 1.9.21 >/dev/null

/usr/bin/git -C "$source_repo" switch -q -c release-main "$main_head"
if REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" \
    "$source_guard" release-main "$main_head" 1.9.21 >/dev/null 2>&1; then
  print -u2 "release source gate accepted frozen release-main"
  exit 1
fi
/usr/bin/git -C "$source_repo" switch -q -c feature/release-fixture "$main_head"
if REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" \
    "$source_guard" feature/release-fixture "$main_head" 1.9.21 >/dev/null 2>&1; then
  print -u2 "release source gate accepted a feature branch"
  exit 1
fi

/usr/bin/git -C "$source_repo" switch -q -c hotfix/v1.9.22 "$stable_commit"
/usr/bin/plutil -replace CFBundleShortVersionString -string 1.9.22 "$source_repo/Resources/Info.plist"
/usr/bin/git -C "$source_repo" add Resources/Info.plist
/usr/bin/git -C "$source_repo" commit -q -m "valid hotfix fixture"
hotfix_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"
/usr/bin/git -C "$source_repo" push -q origin hotfix/v1.9.22
REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" \
  "$source_guard" hotfix/v1.9.22 "$hotfix_commit" 1.9.22 >/dev/null

/usr/bin/git -C "$source_repo" switch -q --detach "$hotfix_commit"
RELEASE_SOURCE_CHECKOUT_MODE=detached REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" \
  "$source_guard" hotfix/v1.9.22 "$hotfix_commit" 1.9.22 >/dev/null
if REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" \
    "$source_guard" hotfix/v1.9.22 "$hotfix_commit" 1.9.22 >/dev/null 2>&1; then
  print -u2 "release source gate accepted a detached local checkout"
  exit 1
fi
/usr/bin/git -C "$source_repo" switch -q hotfix/v1.9.22
if RELEASE_SOURCE_EXPECTED_BASE_TAG=v1.9.20 \
    REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" \
    "$source_guard" hotfix/v1.9.22 "$hotfix_commit" 1.9.22 >/dev/null 2>&1; then
  print -u2 "release source gate accepted a changed Hotfix stable baseline"
  exit 1
fi

/usr/bin/git -C "$source_repo" switch -q -c hotfix/1.9.23 "$stable_commit"
if REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" \
    "$source_guard" hotfix/1.9.23 "$stable_commit" 1.9.23 >/dev/null 2>&1; then
  print -u2 "release source gate accepted a noncanonical Hotfix branch name"
  exit 1
fi
/usr/bin/git -C "$source_repo" switch -q -c hotfix/v1.9.23 "$hotfix_commit"
if REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" \
    "$source_guard" hotfix/v1.9.23 "$hotfix_commit" 1.9.22 >/dev/null 2>&1; then
  print -u2 "release source gate accepted a Hotfix version mismatch"
  exit 1
fi

/usr/bin/git init -q "$other_repo"
/usr/bin/git -C "$other_repo" config user.name "Unrelated Release Fixture"
/usr/bin/git -C "$other_repo" config user.email "unrelated-release-fixture@example.invalid"
/bin/mkdir -p "$other_repo/Resources"
/bin/cp "$ROOT/Resources/Info.plist" "$other_repo/Resources/Info.plist"
/usr/bin/plutil -replace CFBundleShortVersionString -string 1.9.24 "$other_repo/Resources/Info.plist"
/usr/bin/git -C "$other_repo" add Resources/Info.plist
/usr/bin/git -C "$other_repo" commit -q -m "unrelated hotfix fixture"
/usr/bin/git -C "$other_repo" remote add origin "$source_remote"
/usr/bin/git -C "$other_repo" push -q origin HEAD:hotfix/v1.9.24
/usr/bin/git -C "$source_repo" fetch -q origin hotfix/v1.9.24
/usr/bin/git -C "$source_repo" switch -q -C hotfix/v1.9.24 --track origin/hotfix/v1.9.24
unrelated_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"
if REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" \
    "$source_guard" hotfix/v1.9.24 "$unrelated_commit" 1.9.24 >/dev/null 2>&1; then
  print -u2 "release source gate accepted a Hotfix from the wrong baseline"
  exit 1
fi

/usr/bin/git -C "$source_repo" switch -q -c hotfix/v1.9.25 "$stable_commit"
/usr/bin/plutil -replace CFBundleShortVersionString -string 1.9.25 "$source_repo/Resources/Info.plist"
/usr/bin/git -C "$source_repo" add Resources/Info.plist
/usr/bin/git -C "$source_repo" commit -q -m "merge hotfix fixture"
/usr/bin/git -C "$source_repo" switch -q -c side-fixture "$stable_commit"
print -r -- side > "$source_repo/side.txt"
/usr/bin/git -C "$source_repo" add side.txt
/usr/bin/git -C "$source_repo" commit -q -m "side fixture"
/usr/bin/git -C "$source_repo" switch -q hotfix/v1.9.25
/usr/bin/git -C "$source_repo" merge -q --no-ff side-fixture -m "merge fixture"
merge_hotfix_commit="$(/usr/bin/git -C "$source_repo" rev-parse HEAD)"
/usr/bin/git -C "$source_repo" push -q origin hotfix/v1.9.25
if REPOSITORY_ROOT="$source_repo" GH_BIN="$fake_gh" \
    "$source_guard" hotfix/v1.9.25 "$merge_hotfix_commit" 1.9.25 >/dev/null 2>&1; then
  print -u2 "release source gate accepted a merged Hotfix history"
  exit 1
fi

# Exercise the immutable CDN occupancy gate without touching the network.
fake_bin="$WORK_DIR/bin"
/bin/mkdir -p "$fake_bin"
print -r -- '#!/bin/zsh
set -euo pipefail
mode="${CDN_FIXTURE_MODE:-404}"
if [[ "$*" == *release-contract.json* ]]; then
  case "$mode" in
    unsupported) print -r -- "{}" > "${@[-1]}" ;;
    unavailable) exit 22 ;;
    *) /bin/cp "$CDN_CONTRACT_FIXTURE" "${@[-1]}" ;;
  esac
  exit 0
fi
is_head=false
for arg in "$@"; do
  [[ "$arg" == --head ]] && is_head=true
done
if [[ "$mode" == fallback && "$is_head" == true ]]; then
  print -rn -- 405
  exit 0
fi
case "$mode" in
  404|200|302|503) print -rn -- "$mode" ;;
  fallback) print -rn -- 404 ;;
  *) print -rn -- 000; exit 1 ;;
esac' > "$fake_bin/curl"
/bin/chmod 755 "$fake_bin/curl"
export CDN_CONTRACT_FIXTURE="$ROOT/config/release-assets.json"
PATH="$fake_bin:$PATH" CDN_FIXTURE_MODE=404 \
  "$ROOT/scripts/verify-preview-cdn-availability.sh" v9.9.9 999 >/dev/null
if PATH="$fake_bin:$PATH" CDN_FIXTURE_MODE=200 \
  "$ROOT/scripts/verify-preview-cdn-availability.sh" v9.9.9 999 >/dev/null 2>&1; then
  print -u2 "CDN occupancy gate accepted an existing 200 path"
  exit 1
else
  test "$?" -eq 42
fi
if PATH="$fake_bin:$PATH" CDN_FIXTURE_MODE=503 \
  "$ROOT/scripts/verify-preview-cdn-availability.sh" v9.9.9 999 >/dev/null 2>&1; then
  print -u2 "CDN occupancy gate accepted an indeterminate 503 path"
  exit 1
fi
if PATH="$fake_bin:$PATH" CDN_FIXTURE_MODE=fallback \
  "$ROOT/scripts/verify-preview-cdn-availability.sh" v9.9.9 999 >/dev/null 2>&1; then
  :
else
  print -u2 "CDN occupancy gate did not use the GET fallback after HEAD 405"
  exit 1
fi

for mode in unsupported unavailable; do
  if PATH="$fake_bin:$PATH" CDN_FIXTURE_MODE="$mode" \
    "$ROOT/scripts/verify-preview-cdn-availability.sh" v9.9.9 999 > "$WORK_DIR/contract-$mode.log" 2>&1; then
    print -u2 "CDN occupancy gate accepted an incompatible deployed contract"
    exit 1
  fi
done
PATH="$fake_bin:$PATH" CDN_FIXTURE_MODE=200 \
  "$ROOT/scripts/verify-preview-cdn-availability.sh" v9.9.9 999 --contract-only >/dev/null

# Build a deterministic canonical payload fixture and exercise the manifest gate.
public_dir="$WORK_DIR/public"
/bin/mkdir -p "$public_dir"
version=9.9.9
build=999
published_prefix="SayAll-$version-$build"
for name in \
  "$published_prefix-Intel-uninstall.pkg" \
  "$published_prefix-Intel-install.pkg" \
  "$published_prefix-Intel.zip" \
  "$published_prefix-AppleSilicon-uninstall.pkg" \
  "$published_prefix-AppleSilicon-install.pkg" \
  "$published_prefix.en.txt" \
  "$published_prefix.zh.txt" \
  "$published_prefix.zip" \
  appcast-intel.xml appcast.xml; do
  print -rn -- "fixture:$name" > "$public_dir/$name"
done
python3 - "$public_dir" <<'PYTHON'
from pathlib import Path
import subprocess
import sys
import zipfile
public = Path(sys.argv[1])
payload = public.parent / "installer-payload"
payload.mkdir()
(payload / "PublicFixture.txt").write_text("public fixture")
for archive in public.glob("*.zip"):
    with zipfile.ZipFile(archive, "w") as bundle:
        bundle.writestr("SayAll.app/Contents/MacOS/RemoteMic", b"public runtime fixture")
for installer in public.glob("*.pkg"):
    subprocess.run(["pkgbuild", "--root", str(payload), "--identifier", "invalid.example.release-fixture", "--version", "1", str(installer)],
                   check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
for feed, suffix in [("appcast.xml", ""), ("appcast-intel.xml", "-Intel")]:
    archive = f"SayAll-9.9.9-999{suffix}.zip"
    length = (public / archive).stat().st_size
    (public / feed).write_text(f'''<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
<sparkle:version>999</sparkle:version><sparkle:shortVersionString>9.9.9</sparkle:shortVersionString>
<enclosure url="https://download.sayall.app/mac/releases/v9.9.9/{archive}" length="{length}" type="application/octet-stream" sparkle:edSignature="{'A' * 86}==" />
<sparkle:releaseNotesLink>https://download.sayall.app/mac/releases/v9.9.9/SayAll-9.9.9-999.en.txt</sparkle:releaseNotesLink>
<sparkle:releaseNotesLink>https://download.sayall.app/mac/releases/v9.9.9/SayAll-9.9.9-999.zh.txt</sparkle:releaseNotesLink>
</item></channel></rss>''')
PYTHON

manifest="$WORK_DIR/staged-assets.json"
write_fixture_manifest() {
{
  print -r -- '{"schemaVersion":2,"repository":"HD838A/remote-mic-app","tag":"v9.9.9","sourceCommit":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","version":"9.9.9","build":"999","assets":['
  first=true
  for file_path in "$public_dir"/*; do
    [[ "$first" == true ]] || print -rn -- ','
    first=false
    size="$(/usr/bin/stat -f '%z' "$file_path")"
    sha="$(/usr/bin/shasum -a 256 "$file_path" | /usr/bin/awk '{print $1}')"
    jq -cn --arg name "${file_path:t}" --argjson size "$size" --arg sha256 "$sha" \
      '{name:$name,size:$size,sha256:$sha256}'
  done
  print -r -- ']}'
} | jq -S . > "$manifest"
}
write_fixture_manifest

"$ROOT/scripts/verify-staged-release-assets.sh" "$manifest" "$public_dir" >/dev/null
"$ROOT/scripts/verify-preview-ui-assets.sh" "$manifest" "$public_dir" >/dev/null
ui_archive="$public_dir/SayAll-9.9.9-999.zip"
cp "$ui_archive" "$WORK_DIR/ui-archive.saved"
print -rn -- altered >> "$ui_archive"
if "$ROOT/scripts/verify-preview-ui-assets.sh" "$manifest" "$public_dir" >/dev/null 2>&1; then
  print -u2 "UI asset verifier accepted an altered archive"
  exit 1
fi
cp "$WORK_DIR/ui-archive.saved" "$ui_archive"
print "PREVIEW UI ASSET FIXTURE PASS"
# Update digests too, so each rejection proves URL/metadata validation.
cp "$public_dir/appcast.xml" "$WORK_DIR/canonical-appcast.xml"
for mutation in legacy architecture host length version signature malformed; do
  python3 - "$WORK_DIR/canonical-appcast.xml" "$public_dir/appcast.xml" "$mutation" <<'PYTHON'
from pathlib import Path
import sys
source, destination, mutation = sys.argv[1:]
text = Path(source).read_text()
changes = {
    "legacy": ("SayAll-", "Remote-Mic-"),
    "architecture": ("SayAll-9.9.9-999.zip", "SayAll-9.9.9-999-Intel.zip"),
    "host": ("https://download.sayall.app/", "https://example.com/"),
    "length": ('length="', 'length="0'),
    "version": (">999<", ">998<"),
    "signature": ("A" * 86 + "==", ""),
    "malformed": ("</rss>", ""),
}
old, new = changes[mutation]
Path(destination).write_text(text.replace(old, new))
PYTHON
  write_fixture_manifest
  if "$ROOT/scripts/verify-staged-release-assets.sh" "$manifest" "$public_dir" >"$WORK_DIR/invalid-appcast.log" 2>&1; then
    print -u2 "manifest accepted invalid Sparkle appcast: $mutation"
    exit 1
  fi
  grep -Fq 'Sparkle appcast validation failed:' "$WORK_DIR/invalid-appcast.log"
done
cp "$WORK_DIR/canonical-appcast.xml" "$public_dir/appcast.xml"
write_fixture_manifest
"$ROOT/scripts/verify-staged-release-assets.sh" "$manifest" "$public_dir" >/dev/null
print "SPARKLE SAYALL URL AND METADATA FIXTURE PASS"
cp "$public_dir/appcast-intel.xml" "$WORK_DIR/canonical-appcast-intel.xml"
write_phased_appcast_fixture() {
  python3 - "$WORK_DIR/canonical-appcast.xml" "$WORK_DIR/canonical-appcast-intel.xml" \
    "$public_dir/appcast.xml" "$public_dir/appcast-intel.xml" "$1" <<'PYTHON'
from pathlib import Path
import sys
apple_source, intel_source, apple_dest, intel_dest, mode = sys.argv[1:]
values = {
    "valid": ("86400", "86400", False),
    "mismatch": ("86400", "43200", False),
    "one-feed": ("86400", None, False),
    "zero": ("0", "0", False),
    "text": ("abc", "abc", False),
    "overflow": ("1234567890123456789", "1234567890123456789", False),
    "duplicate": ("86400", "86400", True),
}
apple_value, intel_value, duplicate = values[mode]
for source, destination, value in (
    (apple_source, apple_dest, apple_value),
    (intel_source, intel_dest, intel_value),
):
    element = "" if value is None else f"<sparkle:phasedRolloutInterval>{value}</sparkle:phasedRolloutInterval>"
    if duplicate:
        element += element
    Path(destination).write_text(Path(source).read_text().replace("</item>", element + "\n</item>"))
PYTHON
  write_fixture_manifest
}
write_phased_appcast_fixture valid
"$ROOT/scripts/verify-staged-release-assets.sh" "$manifest" "$public_dir" >/dev/null
for phased_mode in mismatch one-feed zero text overflow duplicate; do
  write_phased_appcast_fixture "$phased_mode"
  if "$ROOT/scripts/verify-staged-release-assets.sh" "$manifest" "$public_dir" >"$WORK_DIR/invalid-phased-$phased_mode.log" 2>&1; then
    print -u2 "manifest accepted invalid phased rollout appcast: $phased_mode"
    exit 1
  fi
  grep -Fq 'Sparkle appcast validation failed:' "$WORK_DIR/invalid-phased-$phased_mode.log"
done
cp "$WORK_DIR/canonical-appcast.xml" "$public_dir/appcast.xml"
cp "$WORK_DIR/canonical-appcast-intel.xml" "$public_dir/appcast-intel.xml"
write_fixture_manifest
print "SPARKLE PHASED ROLLOUT APPCAST FIXTURE PASS"
print -rn -- tampered >> "$public_dir/$published_prefix.zip"
if "$ROOT/scripts/verify-staged-release-assets.sh" "$manifest" "$public_dir" >/dev/null 2>&1; then
  print -u2 "manifest accepted tampered payload"
  exit 1
fi
print -rn -- fixture > "$public_dir/$published_prefix.zip"
if [[ ! -e "$public_dir/extra.txt" ]]; then
  print -rn -- extra > "$public_dir/extra.txt"
fi
if "$ROOT/scripts/verify-staged-release-assets.sh" "$manifest" "$public_dir" >/dev/null 2>&1; then
  print -u2 "manifest accepted an extra payload"
  exit 1
fi

print "MACOS RELEASE FLOW FIXTURE PASS"

)

test_ci_classification() (
ROOT="$SCRIPT_ROOT"
WORK_DIR="$(/usr/bin/mktemp -d /private/tmp/sayall-ci-classification-test.XXXXXX)"
cleanup() {
  local trash_target="$HOME/.Trash/sayall-ci-classification-test.$(/bin/date +%s).$$.$RANDOM"
  /bin/mkdir -p "$HOME/.Trash"
  /bin/mv "$WORK_DIR" "$trash_target"
}
trap cleanup EXIT

case_number=0
for test_case in \
  '.github/workflows/mac-ci.yml:true:true' \
  'scripts/notarize-release.sh:true:true' \
  'scripts/install-virtual-mic-driver.sh:true:true' \
  'scripts/verify-release-dependency-pins.sh:false:true' \
  'scripts/test-macos-release-flow.sh:false:true' \
  'scripts/test-verify-release-asset-source.sh:false:true' \
  'scripts/verify-release-asset-source.sh:false:true' \
  'scripts/verify-release-metadata.sh:false:true' \
  'scripts/verify-preview-ui-assets.sh:false:true' \
  'scripts/test-private-platform.py:false:true' \
  'scripts/run-release-stage.sh:false:true' \
  'scripts/verify-release-contents.py:false:true' \
  'scripts/release-assets.py:false:true' \
  'config/release-assets.json:false:true' \
  'config/release-dependencies.json:true:true' \
  'config/future.json:true:false' \
  'scripts/verify-release-control-plane-diff.sh:true:true' \
  'scripts/verify-repository-governance.sh:false:false:true' \
  '.github/workflows/repository-governance.yml:false:false:true' \
  'script/build_and_run.sh:false:false' \
  'Testing/LocalExperiment.command:true:false' \
  'Testing/LocalProbe.swift:true:false' \
  'scripts/local-log-collector.sh:true:true' \
  'Sources/RemoteMic/BridgeAppModel.swift:true:true' \
  'Sources/RemoteMic/FutureFeature.swift:true:false' \
  'scripts/unknown-future-tool.sh:true:true' \
  'Testing/Manual.md:false:false' \
  'updates.json:false:false'; do
  IFS=: read -r changed_path expected_product expected_release expected_repository <<< "$test_case"
  expected_repository="${expected_repository:-false}"
  (( case_number += 1 ))
  fixture_repo="$WORK_DIR/case-$case_number"
  /usr/bin/git init -q "$fixture_repo"
  /usr/bin/git -C "$fixture_repo" config user.name Fixture
  /usr/bin/git -C "$fixture_repo" config user.email fixture@example.invalid
  /usr/bin/git -C "$fixture_repo" commit -q --allow-empty -m baseline
  base_commit="$(/usr/bin/git -C "$fixture_repo" rev-parse HEAD)"
  /bin/mkdir -p "$fixture_repo/${changed_path:h}"
  print -r -- fixture > "$fixture_repo/$changed_path"
  /usr/bin/git -C "$fixture_repo" add .
  /usr/bin/git -C "$fixture_repo" commit -q -m change
  result="$(REPOSITORY_ROOT="$fixture_repo" \
    "$ROOT/scripts/verify-release-control-plane-diff.sh" --classify "$base_commit" HEAD)"
  print -r -- "$result" | /usr/bin/grep -Fxq "product_change=$expected_product"
  print -r -- "$result" | /usr/bin/grep -Fxq "release_checks=$expected_release"
  print -r -- "$result" | /usr/bin/grep -Fxq "repository_only=$expected_repository"
  if [[ "$expected_product" == false && "$expected_release" == true ]]; then
    REPOSITORY_ROOT="$fixture_repo" "$ROOT/scripts/verify-release-control-plane-diff.sh" "$base_commit" HEAD
    /bin/mkdir -p "$fixture_repo/Sources"
    print -r -- product > "$fixture_repo/Sources/Product.swift"
    /usr/bin/git -C "$fixture_repo" add .
    /usr/bin/git -C "$fixture_repo" commit -q -m 'mixed release and product'
    REPOSITORY_ROOT="$fixture_repo" "$ROOT/scripts/verify-release-control-plane-diff.sh" --classify "$base_commit" HEAD | /usr/bin/grep -Fx 'product_change=true' >/dev/null
  fi
  if [[ "$expected_repository" == true ]]; then
    print -r -- documentation > "$fixture_repo/AGENTS.md"
    /usr/bin/git -C "$fixture_repo" add .
    /usr/bin/git -C "$fixture_repo" commit -q -m 'mixed governance and docs'
    # Consume every classifier line so pipefail cannot turn an early match into SIGPIPE.
    REPOSITORY_ROOT="$fixture_repo" /bin/bash "$ROOT/scripts/verify-release-control-plane-diff.sh" --classify "$base_commit" HEAD | /usr/bin/grep -Fx 'repository_only=true' >/dev/null
    /bin/mkdir -p "$fixture_repo/Sources"
    print -r -- product > "$fixture_repo/Sources/Product.swift"
    /usr/bin/git -C "$fixture_repo" add .
    /usr/bin/git -C "$fixture_repo" commit -q -m 'mixed governance and product'
    REPOSITORY_ROOT="$fixture_repo" "$ROOT/scripts/verify-release-control-plane-diff.sh" --classify "$base_commit" HEAD | /usr/bin/grep -Fx 'product_change=true' >/dev/null
  fi
  if REPOSITORY_ROOT="$fixture_repo" "$ROOT/scripts/verify-release-control-plane-diff.sh" --classify 0000000000000000000000000000000000000000 HEAD > "$WORK_DIR/invalid-diff.log" 2>&1; then
    print -u2 "classifier accepted an invalid Git diff"
    exit 1
  fi
done

# A release metadata-only diff may change only the two Info.plist version keys
# and release history documentation. A second product key must fail closed.
metadata_repo="$WORK_DIR/metadata-classification"
/usr/bin/git init -q "$metadata_repo"
/usr/bin/git -C "$metadata_repo" config user.name Fixture
/usr/bin/git -C "$metadata_repo" config user.email fixture@example.invalid
/bin/mkdir -p "$metadata_repo/Resources/zh-Hans.lproj" "$metadata_repo/Resources/en.lproj"
cat > "$metadata_repo/Resources/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>com.example.metadata-fixture</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
</dict>
</plist>
PLIST
print -r -- '## 1.0.0（预发布）' > "$metadata_repo/Resources/zh-Hans.lproj/ReleaseHistory.md"
print -r -- '## 1.0.0 (Pre-release)' > "$metadata_repo/Resources/en.lproj/ReleaseHistory.md"
/usr/bin/git -C "$metadata_repo" add .
/usr/bin/git -C "$metadata_repo" commit -q -m 'metadata baseline'
metadata_base="$(/usr/bin/git -C "$metadata_repo" rev-parse HEAD)"
python3 - "$metadata_repo/Resources/Info.plist" 1.0.1 2 <<'PY'
from pathlib import Path
import re
import sys
path = Path(sys.argv[1])
data = path.read_text()
for key, value in (("CFBundleShortVersionString", sys.argv[2]), ("CFBundleVersion", sys.argv[3])):
    data = re.sub(
        rf"(<key>{key}</key>\s*<string>)[^<]*(</string>)",
        lambda match: match.group(1) + value + match.group(2),
        data,
        count=1,
    )
path.write_text(data)
PY
python3 - "$metadata_repo/Resources/zh-Hans.lproj/ReleaseHistory.md" '## 1.0.1（预发布）' <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
path.write_text(sys.argv[2] + "\n\n- fixture\n\n" + path.read_text())
PY
python3 - "$metadata_repo/Resources/en.lproj/ReleaseHistory.md" '## 1.0.1 (Pre-release)' <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
path.write_text(sys.argv[2] + "\n\n- fixture\n\n" + path.read_text())
PY
/usr/bin/git -C "$metadata_repo" add .
/usr/bin/git -C "$metadata_repo" commit -q -m 'release metadata'
metadata_commit="$(/usr/bin/git -C "$metadata_repo" rev-parse HEAD)"
metadata_result="$(REPOSITORY_ROOT="$metadata_repo" \
  "$ROOT/scripts/verify-release-control-plane-diff.sh" --classify "$metadata_base" HEAD)"
print -r -- "$metadata_result" | /usr/bin/grep -Fxq 'release_metadata_only=true'
print -r -- "$metadata_result" | /usr/bin/grep -Fxq 'product_change=false'
print -r -- "$metadata_result" | /usr/bin/grep -Fxq 'release_checks=true'
REPOSITORY_ROOT="$metadata_repo" "$ROOT/scripts/verify-release-control-plane-diff.sh" \
  --require-release-metadata-only "$metadata_base" HEAD
if REPOSITORY_ROOT="$metadata_repo" "$ROOT/scripts/verify-release-control-plane-diff.sh" \
    "$metadata_base" HEAD > "$WORK_DIR/metadata-control-rejected.log" 2>&1; then
  print -u2 "control-plane mode accepted a release metadata diff"
  exit 1
fi
REPOSITORY_ROOT="$metadata_repo" RELEASE_METADATA_BASE="$metadata_base" \
  "$ROOT/scripts/verify-release-metadata.sh" >/dev/null
python3 - "$metadata_repo/Resources/Info.plist" <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
path.write_text(path.read_text().replace("com.example.metadata-fixture", "com.example.metadata-changed", 1))
PY
/usr/bin/git -C "$metadata_repo" add .
/usr/bin/git -C "$metadata_repo" commit -q -m 'non-version plist change'
metadata_result="$(REPOSITORY_ROOT="$metadata_repo" \
  "$ROOT/scripts/verify-release-control-plane-diff.sh" --classify "$metadata_base" HEAD)"
print -r -- "$metadata_result" | /usr/bin/grep -Fxq 'release_metadata_only=false'
print -r -- "$metadata_result" | /usr/bin/grep -Fxq 'product_change=true'
if REPOSITORY_ROOT="$metadata_repo" "$ROOT/scripts/verify-release-control-plane-diff.sh" \
    --require-release-metadata-only "$metadata_base" HEAD > "$WORK_DIR/metadata-require-rejected.log" 2>&1; then
  print -u2 "release metadata check accepted a non-version plist change"
  exit 1
fi
print "RELEASE METADATA CLASSIFICATION FIXTURE PASS"

# Pin scheduling boundaries and execute the actual required-context shell gate.
ci_workflow="$ROOT/.github/workflows/mac-ci.yml"
classifier_job="$(/usr/bin/awk '/^  classify_changes:/ { capture=1 } /^  public_test:/ { exit } capture { print }' "$ci_workflow")"
print -r -- "$classifier_job" | /usr/bin/grep -Fq 'runs-on: ubuntu-latest'
/usr/bin/grep -Fq 'runs-on: ${{ (needs.classify_changes.outputs.product_change == '\''true'\'' || (needs.classify_changes.outputs.release_checks == '\''true'\'' && needs.classify_changes.outputs.release_metadata_only != '\''true'\'')) && '\''xcode-27'\'' || '\''ubuntu-latest'\'' }}' "$ci_workflow"
if print -r -- "$classifier_job" | /usr/bin/grep -Eq 'private dependency|SAYALL_PRIVATE_PLATFORM_DEPLOY_KEY|verify-release-dependency-pins.sh resolve'; then
  print -u2 "public macOS CI classifier must not inspect private dependencies"
  exit 1
fi
[[ "$(/usr/bin/awk '/^jobs:/ { capture=1; next } capture && /^  [a-z_]+:$/ { count++ } END { print count }' "$ci_workflow")" == 3 ]]
/usr/bin/grep -Fq 'group: mac-ci-${{ github.workflow }}-${{ github.ref }}-${{ github.event_name == '\''pull_request'\'' && '\''pr'\'' || github.sha }}' "$ci_workflow"
/usr/bin/grep -Fq 'cancel-in-progress: ${{ github.event_name == '\''pull_request'\'' }}' "$ci_workflow"
summary_gate="$(/usr/bin/awk '
  /- name: Require every applicable macOS CI lane/ { found=1 }
  found && /run: \|/ { capture=1; next }
  capture { print }
' "$ci_workflow")"
[[ -n "$summary_gate" ]]
for gate_case in \
  'true:true:success:success:0' \
  'true:false:success:success:0' \
  'false:false:success:success:0' \
  'true:true:failure:success:1' \
  'true:true:success:failure:1' \
  'true:unknown:success:success:1' \
  'unknown:false:success:success:1'; do
  IFS=: read -r product release classify public expected_status <<< "$gate_case"
  gate_status=0
  CLASSIFY_RESULT="$classify" PRODUCT_CHANGE="$product" RELEASE_CHECKS_REQUIRED="$release" \
    PUBLIC_RESULT="$public" \
    /bin/bash -e -c "$summary_gate" || gate_status=1
  [[ "$gate_status" == "$expected_status" ]]
done

# Exercise the consolidated architecture entry without signatures or Apple services.
fake_runner="$WORK_DIR/fake-variant-runner"
print -r -- '#!/bin/zsh
set -euo pipefail
print -r -- "$RELEASE_VARIANT" >> "$VARIANT_LOG"
print -r -- "lane $RELEASE_VARIANT running"
' > "$fake_runner"
/bin/chmod 755 "$fake_runner"
for parallel_mode in 0 1; do
  variant_log="$WORK_DIR/variants-$parallel_mode.log"
  lane_log_dir="$WORK_DIR/variants-$parallel_mode-lanes"
  # 这里用假 runner 验证并行调度，构建树本身不是发布候选：显式关闭基线门禁。
  RELEASE_BASELINE_CHECK=0 \
  RELEASE_VARIANT_LOG_DIR="$lane_log_dir" \
    PARALLEL_RELEASE_VARIANTS="$parallel_mode" GENERATE_SPARKLE_UPDATE=0 \
    RELEASE_VARIANT_RUNNER="$fake_runner" VARIANT_LOG="$variant_log" \
    "$ROOT/scripts/notarize-release.sh" --all > "$WORK_DIR/variants-$parallel_mode.output"
  [[ "$(LC_ALL=C sort "$variant_log")" == $'apple-silicon\nintel' ]]
  if [[ "$parallel_mode" == "1" ]]; then
    # 并行 lane 必须各自留一份独立日志，失败时才能定位到具体架构。
    [[ -f "$lane_log_dir/apple-silicon.log" ]]
    [[ -f "$lane_log_dir/intel.log" ]]
    /usr/bin/grep -Fq 'lane apple-silicon running' "$lane_log_dir/apple-silicon.log"
    /usr/bin/grep -Fq 'lane intel running' "$lane_log_dir/intel.log"
    ! /usr/bin/grep -Fq 'lane intel running' "$lane_log_dir/apple-silicon.log"
    ! /usr/bin/grep -Fq 'lane apple-silicon running' "$lane_log_dir/intel.log"
    # 实时输出仍然保留在终端上。
    /usr/bin/grep -Fq 'lane apple-silicon running' "$WORK_DIR/variants-1.output"
    /usr/bin/grep -Fq 'lane intel running' "$WORK_DIR/variants-1.output"
  else
    # 串行模式沿用单进程输出，不产生 lane 日志目录。
    [[ ! -d "$lane_log_dir" ]]
  fi
done

# The parent must pass the phased rollout interval to both architecture lanes.
phased_env_runner="$WORK_DIR/phased-env-runner"
print -r -- '#!/bin/zsh
set -euo pipefail
print -r -- "${RELEASE_VARIANT}:${SPARKLE_PHASED_ROLLOUT_INTERVAL:-unset}" >> "$VARIANT_LOG"
' > "$phased_env_runner"
/bin/chmod 755 "$phased_env_runner"
phased_env_log="$WORK_DIR/phased-env.log"
SPARKLE_PHASED_ROLLOUT_INTERVAL=43200 \
RELEASE_BASELINE_CHECK=0 GENERATE_SPARKLE_UPDATE=0 \
RELEASE_VARIANT_RUNNER="$phased_env_runner" VARIANT_LOG="$phased_env_log" \
  "$ROOT/scripts/notarize-release.sh" --all > "$WORK_DIR/phased-env.output"
/usr/bin/grep -Fxq 'apple-silicon:43200' "$phased_env_log"
/usr/bin/grep -Fxq 'intel:43200' "$phased_env_log"
[[ "$(/usr/bin/wc -l < "$phased_env_log" | /usr/bin/tr -d ' ')" == "2" ]]
if SPARKLE_PHASED_ROLLOUT_INTERVAL=invalid \
    RELEASE_BASELINE_CHECK=0 GENERATE_SPARKLE_UPDATE=0 \
    RELEASE_VARIANT_RUNNER="$phased_env_runner" VARIANT_LOG="$WORK_DIR/phased-all-invalid.log" \
    "$ROOT/scripts/notarize-release.sh" --all > "$WORK_DIR/phased-all-invalid.output" 2>&1; then
  print -u2 "notarize-release --all accepted an invalid Sparkle phased rollout interval"
  exit 1
fi
/usr/bin/grep -Fq 'SPARKLE_PHASED_ROLLOUT_INTERVAL must be a non-negative integer number of seconds that fits in a 64-bit integer' "$WORK_DIR/phased-all-invalid.output"
[[ ! -e "$WORK_DIR/phased-all-invalid.log" ]]

# Private Draft fast path: both architectures are built by default; the old
# --include-intel flag remains accepted for compatibility.
for private_mode in default legacy-include-intel; do
  private_log="$WORK_DIR/private-$private_mode.log"
  private_lane_dir="$WORK_DIR/private-$private_mode-lanes"
  private_args=(--private-draft)
  if [[ "$private_mode" == "legacy-include-intel" ]]; then
    private_args+=(--include-intel)
  fi
  RELEASE_BASELINE_CHECK=0 \
  RELEASE_VARIANT_LOG_DIR="$private_lane_dir" \
    GENERATE_SPARKLE_UPDATE=0 \
    RELEASE_VARIANT_RUNNER="$fake_runner" VARIANT_LOG="$private_log" \
    "$ROOT/scripts/notarize-release.sh" "${private_args[@]}" \
    > "$WORK_DIR/private-$private_mode.output"
  /usr/bin/grep -Fxq 'apple-silicon' "$private_log"
  /usr/bin/grep -Fxq 'intel' "$private_log"
  [[ "$(/usr/bin/wc -l < "$private_log" | /usr/bin/tr -d ' ')" == "2" ]]
done
/usr/bin/grep -Fq 'PRIVATE_DRAFT_SKIP_DMG="${PRIVATE_DRAFT_SKIP_DMG:-1}"' "$ROOT/scripts/notarize-release.sh"
/usr/bin/grep -Fq 'PRIVATE DRAFT: skipped DMG build' "$ROOT/scripts/notarize-release.sh"
if RELEASE_BASELINE_CHECK=0 GENERATE_SPARKLE_UPDATE=0 \
    RELEASE_VARIANT_RUNNER="$fake_runner" VARIANT_LOG="$WORK_DIR/private-invalid.log" \
    "$ROOT/scripts/notarize-release.sh" --include-intel \
    > "$WORK_DIR/private-invalid.output" 2>&1; then
  print -u2 "notarize-release accepted --include-intel without --private-draft"
  exit 1
fi
/usr/bin/grep -Fq -- '--include-intel requires --private-draft' "$WORK_DIR/private-invalid.output"
for invalid_interval in invalid 01 -1 1234567890123456789; do
  if RELEASE_BASELINE_CHECK=0 GENERATE_SPARKLE_UPDATE=0 \
      SPARKLE_PHASED_ROLLOUT_INTERVAL="$invalid_interval" \
      CODE_SIGN_IDENTITY="Developer ID Application: Fixture (L3QHLDRPAY)" \
      INSTALLER_SIGNING_IDENTITY="Developer ID Installer: Fixture (L3QHLDRPAY)" \
      REMOTE_WEB_RELAY_URL="wss://fixture.invalid/ws" \
      EARLY_ACCESS_SERVICE_URL="https://fixture.invalid" \
      "$ROOT/scripts/notarize-release.sh" \
      > "$WORK_DIR/phased-invalid-$invalid_interval.output" 2>&1; then
    print -u2 "notarize-release accepted an invalid Sparkle phased rollout interval: $invalid_interval"
    exit 1
  fi
  /usr/bin/grep -Fq 'SPARKLE_PHASED_ROLLOUT_INTERVAL must be a non-negative integer number of seconds that fits in a 64-bit integer' "$WORK_DIR/phased-invalid-$invalid_interval.output"
done
for valid_interval in 0 86400 123456789012345678; do
  if RELEASE_BASELINE_CHECK=0 GENERATE_SPARKLE_UPDATE=0 \
      SPARKLE_PHASED_ROLLOUT_INTERVAL="$valid_interval" \
      CODE_SIGN_IDENTITY="Developer ID Application: Fixture (L3QHLDRPAY)" \
      INSTALLER_SIGNING_IDENTITY="Developer ID Installer: Fixture (L3QHLDRPAY)" \
      REMOTE_WEB_RELAY_URL="wss://fixture.invalid/ws" \
      EARLY_ACCESS_SERVICE_URL="https://fixture.invalid" \
      "$ROOT/scripts/notarize-release.sh" \
      > "$WORK_DIR/phased-valid-$valid_interval.output" 2>&1; then
    print -u2 "notarize-release unexpectedly succeeded without signing identities for interval $valid_interval"
    exit 1
  fi
  /usr/bin/grep -Fq 'Developer ID Application identity is unavailable in the local keychain' "$WORK_DIR/phased-valid-$valid_interval.output"
done
print "CI CLASSIFICATION AND VARIANT ENTRY FIXTURE PASS"
)

test_localizations() (
ROOT="$SCRIPT_ROOT"
WORK_DIR="$(/usr/bin/mktemp -d /private/tmp/sayall-localization-gate-test.XXXXXX)"

cleanup() {
  local trash_root="$HOME/.Trash"
  local trash_target="$trash_root/sayall-localization-gate-test.$(/bin/date +%s).$$.$RANDOM"
  /bin/mkdir -p "$trash_root"
  [[ -d "$WORK_DIR" ]] && /bin/mv "$WORK_DIR" "$trash_target"
}
trap cleanup EXIT

fixture="$WORK_DIR/fixture"
/bin/mkdir -p "$fixture/en.lproj" "$fixture/zh-Hans.lproj"
print -r -- '"app.name" = "SayAll";
"statistics.metric.count_unit" = "";
"k.sample" = "Sample";' > "$fixture/en.lproj/Localizable.strings"
print -r -- '"app.name" = "无线麦 SayAll";
"statistics.metric.count_unit" = "次";
"k.sample" = "示例";' > "$fixture/zh-Hans.lproj/Localizable.strings"
print -r -- '"CFBundleDisplayName" = "SayAll";' > "$fixture/en.lproj/InfoPlist.strings"
print -r -- '"CFBundleDisplayName" = "无线麦 SayAll";' > "$fixture/zh-Hans.lproj/InfoPlist.strings"

# The allowlisted empty copy must pass; every other empty value and a missing
# key must fail, exactly as the packaged App verifier requires.
"$ROOT/scripts/verify-localizations.sh" \
  "$fixture/en.lproj" "$fixture/zh-Hans.lproj" > "$WORK_DIR/pass.log" 2>&1
/usr/bin/grep -Fq 'LOCALIZATION VERIFY PASS' "$WORK_DIR/pass.log"

print -r -- '"app.name" = "SayAll";
"statistics.metric.count_unit" = "";
"k.sample" = "";' > "$fixture/en.lproj/Localizable.strings"
if "$ROOT/scripts/verify-localizations.sh" \
    "$fixture/en.lproj" "$fixture/zh-Hans.lproj" > "$WORK_DIR/empty.log" 2>&1; then
  print -u2 "an unexpected empty localization must fail the gate"
  exit 1
fi
/usr/bin/grep -Fq 'has an empty value for k.sample' "$WORK_DIR/empty.log"

print -r -- '"app.name" = "SayAll";
"statistics.metric.count_unit" = "";
"k.sample" = "Sample";' > "$fixture/en.lproj/Localizable.strings"
print -r -- '"app.name" = "无线麦 SayAll";
"statistics.metric.count_unit" = "次";' > "$fixture/zh-Hans.lproj/Localizable.strings"
if "$ROOT/scripts/verify-localizations.sh" \
    "$fixture/en.lproj" "$fixture/zh-Hans.lproj" > "$WORK_DIR/missing.log" 2>&1; then
  print -u2 "a missing localization key must fail the gate"
  exit 1
fi
/usr/bin/grep -Fq 'has missing keys: k.sample' "$WORK_DIR/missing.log"

# One implementation only: the packaged verifier must delegate to this script,
# and macOS CI must run it against the source tree.
if /usr/bin/grep -Fq '/usr/bin/ruby' "$ROOT/scripts/verify-app.sh"; then
  print -u2 "verify-app.sh must delegate localization checks instead of embedding a second copy"
  exit 1
fi
/usr/bin/grep -Fq '"$ROOT/scripts/verify-localizations.sh" "${LOCALIZATION_DIRS[@]}"' \
  "$ROOT/scripts/verify-app.sh"
/usr/bin/grep -Fq './scripts/verify-localizations.sh' "$ROOT/.github/workflows/mac-ci.yml"
print "LOCALIZATION GATE FIXTURE PASS"
)

case "${1:-all}" in
  all) test_ci_classification; test_flow; test_localizations; test_metadata; zsh "$SCRIPT_ROOT/scripts/test-release-proof-reuse.sh"; node --test "$SCRIPT_ROOT/scripts/test-update-feed-sync.mjs" "$SCRIPT_ROOT/scripts/test-stable-update-feed.mjs" ;;
  flow) test_ci_classification; test_flow; test_localizations; node --test "$SCRIPT_ROOT/scripts/test-update-feed-sync.mjs" "$SCRIPT_ROOT/scripts/test-stable-update-feed.mjs" ;;
  metadata) test_metadata ;;
  ready-ci) test_ready_ci; test_metadata_ready_ci; zsh "$SCRIPT_ROOT/scripts/test-release-proof-reuse.sh" ;;
  *) print -u2 "usage: $0 [all|flow|metadata|ready-ci]"; exit 2 ;;
esac

#!/bin/zsh
set -euo pipefail
umask 077

ROOT="${REPOSITORY_ROOT_TEST:-${0:A:h:h}}"
WORK_DIR="$(/usr/bin/mktemp -d /private/tmp/sayall-release-proof-reuse.XXXXXX)"

cleanup() {
  if [[ "${KEEP_WORK_DIR:-0}" == "1" ]]; then
    print -r -- "KEEP_WORK_DIR=$WORK_DIR"
    return 0
  fi
  local trash_root="$HOME/.Trash"
  local trash_target="$trash_root/sayall-release-proof-reuse.$(/bin/date +%s).$$.$RANDOM"
  /bin/mkdir -p "$trash_root"
  [[ -d "$WORK_DIR" ]] && /bin/mv "$WORK_DIR" "$trash_target"
}
trap cleanup EXIT

repo="$WORK_DIR/repo"
remote="$WORK_DIR/remote.git"
fixtures="$WORK_DIR/fixtures"
/bin/mkdir -p "$fixtures"
/usr/bin/git init -q --bare "$remote"
/usr/bin/git init -q "$repo"
/usr/bin/git -C "$repo" config user.name Fixture
/usr/bin/git -C "$repo" config user.email fixture@example.invalid

print -r -- 'product' > "$repo/Product.swift"
/usr/bin/git -C "$repo" add Product.swift
/usr/bin/git -C "$repo" commit -q -m 'product baseline'
/usr/bin/git -C "$repo" branch -M main
/usr/bin/git -C "$repo" remote add origin "$remote"
/usr/bin/git -C "$repo" push -q origin main

/usr/bin/git -C "$repo" switch -q -c feature
print -r -- 'product v2' > "$repo/Product.swift"
/usr/bin/git -C "$repo" add Product.swift
/usr/bin/git -C "$repo" commit -q -m 'feature'
head_sha="$(/usr/bin/git -C "$repo" rev-parse HEAD)"
head_tree="$(/usr/bin/git -C "$repo" rev-parse 'HEAD^{tree}')"

/usr/bin/git -C "$repo" switch -q main
/usr/bin/git -C "$repo" merge -q --no-ff feature -m 'merge feature'
main_sha="$(/usr/bin/git -C "$repo" rev-parse HEAD)"
main_tree="$(/usr/bin/git -C "$repo" rev-parse 'HEAD^{tree}')"
[[ "$main_tree" == "$head_tree" ]]
/usr/bin/git -C "$repo" push -q origin main

jq -n \
  --arg main "$main_sha" --arg head "$head_sha" \
  --arg headTree "$head_tree" \
  '[{
    number: 77,
    state: "closed",
    merged: true,
    merged_at: "2026-01-01T00:00:00Z",
    merge_commit_sha: $main,
    base: {ref: "main"},
    head: {
      ref: "feature",
      sha: $head,
      repo: {full_name: "HD838A/remote-mic-app"}
    }
  }]' > "$fixtures/pulls.json"
jq -n --arg tree "$main_tree" '{tree:{sha:$tree}}' > "$fixtures/main-tree.json"
jq -n --arg tree "$head_tree" '{tree:{sha:$tree}}' > "$fixtures/head-tree.json"

jq -n \
  --arg head "$head_sha" \
  '{
    databaseId: 901,
    workflowName: "macOS CI",
    event: "pull_request",
    status: "completed",
    conclusion: "success",
    headBranch: "feature",
    headSha: $head,
    url: "https://example.invalid/runs/901",
    updatedAt: "2026-01-01T00:00:00Z",
    jobs: [
      {name:"Classify changed files",status:"completed",conclusion:"success",steps:[]},
      {name:"Public Swift tests and dual-architecture build",status:"completed",conclusion:"success",
       steps:[
         {name:"Run Swift tests",conclusion:"success"},
         {name:"Run project self-test",conclusion:"success"},
         {name:"Run core first-voice journey gate",conclusion:"success"},
         {name:"Build release configuration (Apple Silicon)",conclusion:"success"},
         {name:"Build release configuration (Intel Ventura)",conclusion:"success"}
       ]},
      {name:"Swift tests and build (Apple Silicon)",status:"completed",conclusion:"success",
       steps:[{name:"Require every applicable macOS CI lane",conclusion:"success"}]},
      {name:"Swift tests and build (Intel Ventura)",status:"completed",conclusion:"success",
       steps:[{name:"Require every applicable macOS CI lane",conclusion:"success"}]}
    ]
  }' > "$fixtures/pr-run.json"
jq -n \
  --arg main "$main_sha" \
  '{
    workflowName: "macOS CI",
    event: "push",
    status: "completed",
    conclusion: "success",
    headBranch: "main",
    headSha: $main,
    url: "https://example.invalid/runs/900",
    updatedAt: "2026-01-01T00:00:00Z",
    jobs: [
      {name:"Classify changed files",status:"completed",conclusion:"success",steps:[]},
      {name:"Public Swift tests and dual-architecture build",status:"completed",conclusion:"success",steps:[]}
    ]
  }' > "$fixtures/main-run.json"
jq -n \
  --arg head "$head_sha" \
  '[{
    databaseId: 901,
    workflowName: "macOS CI",
    headSha: $head,
    headBranch: "feature",
    event: "pull_request",
    status: "completed",
    conclusion: "success",
    url: "https://example.invalid/runs/901",
    updatedAt: "2026-01-01T00:00:00Z"
  }]' > "$fixtures/pr-runs.json"

fake_gh="$WORK_DIR/fake-gh"
cat > "$fake_gh" <<'EOF'
#!/bin/zsh
set -euo pipefail
fixtures="${FIXTURES:?}"
if [[ "$1" == api ]]; then
  path=""
  for argument in "$@"; do
    [[ "$argument" == repos/* ]] && path="$argument"
  done
  case "$path" in
    */commits/*/pulls) /bin/cat "$fixtures/pulls.json";;
    */pulls/*/files*) exit 0;;
    */git/commits/*)
      if [[ "$path" == *"$MAIN_SHA" ]]; then /bin/cat "$fixtures/main-tree.json"
      elif [[ "$path" == *"$HEAD_SHA" ]]; then /bin/cat "$fixtures/head-tree.json"
      else exit 1
      fi
      ;;
    *) exit 1;;
  esac
  exit 0
fi
if [[ "$1" == run && "$2" == list ]]; then
  if [[ "$*" == *"--branch main"* ]]; then
    print 900
  else
    /bin/cat "$fixtures/pr-runs.json"
  fi
  exit 0
fi
if [[ "$1" == run && "$2" == view ]]; then
  case "$3" in
    900) /bin/cat "$fixtures/main-run.json";;
    901) /bin/cat "$fixtures/pr-run.json";;
    *) exit 1;;
  esac
  exit 0
fi
exit 1
EOF
/bin/chmod 755 "$fake_gh"

proof="$WORK_DIR/proof.json"
REPOSITORY_ROOT_TEST="$ROOT" REPOSITORY_ROOT="$repo" \
GH_BIN="$fake_gh" GITHUB_REPOSITORY=HD838A/remote-mic-app \
FIXTURES="$fixtures" MAIN_SHA="$main_sha" HEAD_SHA="$head_sha" \
RELEASE_READY_PROOF_OUTPUT="$proof" \
RELEASE_PRODUCT_PROOF_RESOLVER="$ROOT/scripts/resolve-release-product-proof.py" \
  "$ROOT/scripts/verify-release-ready-main-ci.sh" "$main_sha" main \
  > "$WORK_DIR/verifier.log" 2>&1
jq -e --arg head "$head_sha" --arg main "$main_sha" \
  '.proofKind == "pull-request-exact-tree" and
   .productProofCommit == $head and
   .candidateCommit == $main and
   .pullRequest == 77' "$proof" >/dev/null

# A different merge tree must fail closed; no proof may be reused.
print -r -- 'merge-only change' >> "$repo/Product.swift"
/usr/bin/git -C "$repo" add Product.swift
/usr/bin/git -C "$repo" commit -q -m 'merge-only change'
different_main="$(/usr/bin/git -C "$repo" rev-parse HEAD)"
/usr/bin/git -C "$repo" push -q origin main
jq -n --arg main "$different_main" --arg head "$head_sha" \
  '.[0].merge_commit_sha=$main | .[0].head.sha=$head' "$fixtures/pulls.json" > "$fixtures/pulls-different.json"
/bin/mv "$fixtures/pulls-different.json" "$fixtures/pulls.json"
if REPOSITORY_ROOT="$repo" GH_BIN="$fake_gh" GITHUB_REPOSITORY=HD838A/remote-mic-app \
    FIXTURES="$fixtures" MAIN_SHA="$different_main" HEAD_SHA="$head_sha" \
    RELEASE_PRODUCT_PROOF_RESOLVER="$ROOT/scripts/resolve-release-product-proof.py" \
    "$ROOT/scripts/verify-release-ready-main-ci.sh" "$different_main" main \
    > "$WORK_DIR/different.log" 2>&1; then
  print -u2 "release proof reuse accepted a different merge tree"
  exit 1
fi

print "RELEASE PRODUCT PROOF REUSE FIXTURE PASS"

#!/usr/bin/env bash
set -euo pipefail
umask 077

ROOT="${REPOSITORY_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
REPOSITORY="${GITHUB_REPOSITORY:-HD838A/remote-mic-app}"
GH_BIN="${GH_BIN:-gh}"
CURL_BIN="${CURL_BIN:-curl}"
ATTESTATION="${1:-}"
PUBLICATION_DEADLINE_SECONDS="${PREVIEW_PUBLICATION_DEADLINE_SECONDS:-1200}"
[[ "$PUBLICATION_DEADLINE_SECONDS" =~ ^[1-9][0-9]*$ ]] || {
  echo "PREVIEW_PUBLICATION_DEADLINE_SECONDS must be a positive integer" >&2
  exit 2
}
publication_deadline=$(( SECONDS + PUBLICATION_DEADLINE_SECONDS ))

[[ "$REPOSITORY" == "HD838A/remote-mic-app" ]] || {
  echo "Preview publication is restricted to HD838A/remote-mic-app" >&2
  exit 1
}
CDN_PROBE_BIN="$ROOT/scripts/verify-preview-cdn-availability.sh"
[[ -x "$CDN_PROBE_BIN" ]] || {
  echo "Missing executable CDN occupancy checker: $CDN_PROBE_BIN" >&2
  exit 1
}

if [[ "$#" -ne 1 || ! -r "$ATTESTATION" ]]; then
  echo "usage: $0 <preview-ui-attestation.json>" >&2
  exit 2
fi
for command_name in git jq shasum "$CURL_BIN" "$GH_BIN"; do
  command -v "$command_name" >/dev/null 2>&1 || {
    echo "Missing required command: $command_name" >&2
    exit 1
  }
done

cd "$ROOT"
[[ -z "$(git status --porcelain)" ]] || {
  echo "Preview publication requires a clean worktree" >&2
  exit 1
}
git fetch --no-tags origin main
current_branch="$(git branch --show-current)"
[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" &&
   ( "$current_branch" == main || ( "${GITHUB_ACTIONS:-}" == true && -z "$current_branch" ) ) ]] || {
  echo "Preview publication must run from exact origin/main" >&2
  exit 1
}

if [[ "${RELEASE_ALLOW_LOCAL_FIXTURE:-0}" != 1 ]]; then
  current_commit="$(git -C "$ROOT" rev-parse HEAD)"
  [[ "${GITHUB_ACTIONS:-}" == true &&
      "${GITHUB_REPOSITORY:-}" == "$REPOSITORY" &&
      "${GITHUB_EVENT_NAME:-}" == workflow_dispatch &&
      "${GITHUB_REF_NAME:-}" == main &&
      "${GITHUB_SHA:-}" == "$current_commit" &&
      "${GITHUB_WORKFLOW_REF:-}" == "$REPOSITORY/.github/workflows/mac-preview-publication.yml@"* ]] || {
    echo "Preview publication is restricted to the reviewed main workflow" >&2
    exit 1
  }
fi

jq -e '
  .schemaVersion == 4 and .result == "passed" and .mode == "preview" and
  (.tag | test("^v[0-9]+[.][0-9]+[.][0-9]+$")) and
  (.sourceBranch == "main" or (.sourceBranch | test("^hotfix/v[0-9]+[.][0-9]+[.][0-9]+$"))) and
  (.sourceKind == "main" or .sourceKind == "hotfix") and
  (.sourceCommit | test("^[0-9a-f]{40}$")) and
  (.sourceWorkflowCommit | test("^[0-9a-f]{40}$")) and
  ((.sourceKind == "main" and .sourceBranch == "main" and .sourceBaseTag == "" and .sourceBaseCommit == "") or
   (.sourceKind == "hotfix" and .sourceBranch == ("hotfix/" + .tag) and
    (.sourceBaseTag | test("^v[0-9]+[.][0-9]+[.][0-9]+$")) and
    (.sourceBaseCommit | test("^[0-9a-f]{40}$")))) and
  (.sourceRunId | type == "number" and . > 0) and
  (.sourceRunAttempt | type == "number" and . > 0) and
  (.signedArtifactId | type == "number" and . > 0) and
  (.signedArtifactDigest | test("^sha256:[0-9a-f]{64}$")) and
  (.assetManifestSHA256 | test("^[0-9a-f]{64}$")) and
  (.stagedAt | fromdateiso8601 > 0) and
  (.target.version | test("^[0-9]+[.][0-9]+[.][0-9]+$")) and
  .tag == ("v" + .target.version) and
  (.target.build | test("^[1-9][0-9]*$"))
' "$ATTESTATION" >/dev/null || {
  echo "Preview UI attestation is invalid" >&2
  exit 1
}

tag="$(jq -r '.tag' "$ATTESTATION")"
source_branch="$(jq -r '.sourceBranch' "$ATTESTATION")"
source_kind="$(jq -r '.sourceKind' "$ATTESTATION")"
source_base_tag="$(jq -r '.sourceBaseTag' "$ATTESTATION")"
source_base_commit="$(jq -r '.sourceBaseCommit' "$ATTESTATION")"
source_commit="$(jq -r '.sourceCommit' "$ATTESTATION")"
source_workflow_commit="$(jq -r '.sourceWorkflowCommit' "$ATTESTATION")"
run_id="$(jq -r '.sourceRunId' "$ATTESTATION")"
run_attempt="$(jq -r '.sourceRunAttempt' "$ATTESTATION")"
artifact_id="$(jq -r '.signedArtifactId' "$ATTESTATION")"
artifact_digest="$(jq -r '.signedArtifactDigest' "$ATTESTATION")"
expected_manifest_sha="$(jq -r '.assetManifestSHA256' "$ATTESTATION")"
staged_at="$(jq -r '.stagedAt' "$ATTESTATION")"
version="${tag#v}"

"$CDN_PROBE_BIN" "$tag" "$(jq -r '.target.build' "$ATTESTATION")" --contract-only >/dev/null

stable_release_before="$($GH_BIN api "repos/$REPOSITORY/releases/latest")" || {
  echo "unable to resolve the current stable latest Release" >&2
  exit 1
}
stable_latest_before="$(printf '%s\n' "$stable_release_before" | jq -r '.tag_name')"
printf '%s\n' "$stable_release_before" | jq -e \
  --arg tag "$stable_latest_before" \
  '.tag_name == $tag and ($tag | test("^v[0-9]+[.][0-9]+[.][0-9]+$")) and .draft == false and .prerelease == false' >/dev/null || {
  echo "releases/latest is not a formal stable Release: $stable_latest_before" >&2
  exit 1
}

work_dir="$(/usr/bin/mktemp -d /private/tmp/sayall-preview-publication.XXXXXX)"
recovered="$work_dir/recovered"
"$ROOT/scripts/recover-preview-stage.sh" \
  "$run_id" "$run_attempt" "$artifact_id" "$artifact_digest" \
  "$source_commit" "$recovered" > "$work_dir/recovery.txt"
manifest="$recovered/bundle/staged-assets.json"
public_dir="$recovered/bundle/public"
[[ -r "$manifest" && -d "$public_dir" ]] || {
  echo "Recovered stage has an unexpected layout" >&2
  exit 1
}
manifest_sha="$(/usr/bin/shasum -a 256 "$manifest" | /usr/bin/awk '{print $1}')"
[[ "$manifest_sha" == "$expected_manifest_sha" ]] || {
  echo "UI attestation is bound to a different staged asset manifest" >&2
  exit 1
  }

stage_record="$recovered/stage-record/preview-stage-record.json"
[[ -r "$stage_record" ]] || {
  echo "Recovered stage is missing its authenticated staging record" >&2
  exit 1
}
"$ROOT/scripts/record-preview-ui-attestation.sh" verify "$ATTESTATION" "$stage_record" "$public_dir" >/dev/null || {
  echo "Preview UI attestation failed final publication verification" >&2
  exit 1
}
RELEASE_SOURCE_CHECKOUT_MODE=none \
RELEASE_SOURCE_REMOTE_MODE=published \
RELEASE_SOURCE_EXPECTED_BASE_TAG="$source_base_tag" \
RELEASE_SOURCE_EXPECTED_BASE_COMMIT="$source_base_commit" \
GITHUB_REPOSITORY="$REPOSITORY" GH_BIN="$GH_BIN" \
  "$ROOT/scripts/verify-public-release-source.sh" \
  "$source_branch" "$source_commit" "$version" >/dev/null
jq -e \
  --arg tag "$tag" --arg commit "$source_commit" --arg version "$version" \
  --arg build "$(jq -r '.target.build' "$ATTESTATION")" '
    .tag == $tag and .sourceCommit == $commit and
    .version == $version and .build == $build
  ' "$manifest" >/dev/null || {
  echo "Recovered manifest does not match the UI-tested target" >&2
  exit 1
}

provenance="$work_dir/candidate-provenance.json"
jq -S \
  --arg repository "$REPOSITORY" \
  --arg tag "$tag" \
  --arg sourceBranch "$source_branch" \
  --arg sourceKind "$source_kind" \
  --arg sourceBaseTag "$source_base_tag" \
  --arg sourceBaseCommit "$source_base_commit" \
  --arg sourceCommit "$source_commit" \
  --arg sourceWorkflowCommit "$source_workflow_commit" \
  --argjson sourceRunId "$run_id" \
  --argjson sourceRunAttempt "$run_attempt" \
  --argjson signedArtifactId "$artifact_id" \
  --arg signedArtifactDigest "$artifact_digest" \
  --arg assetManifestSHA256 "$manifest_sha" \
  --arg uiAttestationSHA256 "$(/usr/bin/shasum -a 256 "$ATTESTATION" | /usr/bin/awk '{print $1}')" \
  --arg stagedAt "$staged_at" \
  --slurpfile manifest "$manifest" '
    {
      schemaVersion:(if $manifest[0].schemaVersion == 2 then 6 else 5 end),
      repository:$repository,
      tag:$tag,
      tagCommit:$sourceCommit,
      sourceBranch:$sourceBranch,
      sourceKind:$sourceKind,
      sourceBaseTag:$sourceBaseTag,
      sourceBaseCommit:$sourceBaseCommit,
      sourceCommit:$sourceCommit,
      sourceWorkflowCommit:$sourceWorkflowCommit,
      version:$manifest[0].version,
      build:$manifest[0].build,
      sourceRunId:$sourceRunId,
      sourceRunAttempt:$sourceRunAttempt,
      signedArtifactId:$signedArtifactId,
      signedArtifactDigest:$signedArtifactDigest,
      assetManifestSHA256:$assetManifestSHA256,
      uiAttestationSHA256:$uiAttestationSHA256,
      stagedAt:$stagedAt,
      publishedAt:$stagedAt,
      payloadAssets:$manifest[0].assets
    }
  ' "$manifest" > "$provenance"

release_preflight_response=""
if release_preflight_response="$($GH_BIN api --include "repos/$REPOSITORY/releases/tags/$tag" 2>/dev/null)"; then
  release_preflight_state=exists
else
  release_preflight_status=$?
  release_preflight_http_code="$(printf '%s\n' "$release_preflight_response" | /usr/bin/awk '$1 ~ /^HTTP\/[0-9.]+$/ {code=$2} END {print code}')"
  if [[ "$release_preflight_http_code" != 404 ]]; then
    if [[ -n "$release_preflight_http_code" ]]; then
      echo "unable to check GitHub Release $tag (HTTP $release_preflight_http_code, gh exit $release_preflight_status)" >&2
    else
      echo "unable to check GitHub Release $tag (no HTTP response, gh exit $release_preflight_status)" >&2
    fi
    exit 1
  fi
  release_preflight_state=missing
fi

remote_tag_refs="$(git -C "$ROOT" ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}")" || {
  echo "unable to check remote Tag $tag" >&2
  exit 1
}
remote_tag_commit="$(printf '%s\n' "$remote_tag_refs" | /usr/bin/awk '$2 ~ /\^\{\}$/ {print $1; found=1; exit} $2 !~ /\^\{\}$/ {fallback=$1} END {if (!found && fallback != "") print fallback}')"
if [[ "$release_preflight_state" == exists && -z "$remote_tag_commit" ]]; then
  echo "GitHub Release $tag exists but its remote Tag is missing" >&2
  exit 1
fi
if [[ -z "$remote_tag_commit" ]]; then
  cdn_status=0
  "$CDN_PROBE_BIN" "$tag" "$(jq -r '.target.build' "$ATTESTATION")" >/dev/null || cdn_status=$?
  case "$cdn_status" in
    0)
      ;;
    42)
      echo "CDN fixed paths are already occupied for $tag; refusing to create a new public identity" >&2
      exit 1
      ;;
    *)
      echo "unable to establish CDN availability before creating $tag" >&2
      exit 1
      ;;
  esac
  $GH_BIN api --method POST "repos/$REPOSITORY/git/refs" \
    -f "ref=refs/tags/$tag" -f "sha=$source_commit" >/dev/null
  remote_tag_refs="$(git -C "$ROOT" ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}")" || {
    echo "unable to verify newly created remote Tag $tag" >&2
    exit 1
  }
  remote_tag_commit="$(printf '%s\n' "$remote_tag_refs" | /usr/bin/awk '$2 ~ /\^\{\}$/ {print $1; found=1; exit} $2 !~ /\^\{\}$/ {fallback=$1} END {if (!found && fallback != "") print fallback}')"
fi
[[ "$remote_tag_commit" == "$source_commit" ]] || {
  echo "$tag points to a different Commit" >&2
  exit 1
}

release_json=""
if release_json="$($GH_BIN release view "$tag" --repo "$REPOSITORY" --json databaseId,isDraft,isPrerelease,tagName,name,body,assets 2>/dev/null)"; then
  printf '%s\n' "$release_json" | jq -e \
    --arg tag "$tag" '.tagName == $tag and (.isDraft == true or .isPrerelease == true)' >/dev/null || {
    echo "Existing Release is neither a resumable Draft nor a Pre-release" >&2
    exit 1
  }
else
  release_view_status=$?
  if [[ "$release_preflight_state" == exists ]]; then
    echo "GitHub Release $tag was found by API but could not be read by gh release view (exit $release_view_status)" >&2
    exit 1
  fi
  release_probe_response=""
  if release_probe_response="$($GH_BIN api --include "repos/$REPOSITORY/releases/tags/$tag" 2>/dev/null)"; then
    echo "Release lookup returned inconsistent results for $tag" >&2
    exit 1
  else
    release_probe_status=$?
  fi
  release_http_code="$(printf '%s\n' "$release_probe_response" | /usr/bin/awk '$1 ~ /^HTTP\/[0-9.]+$/ {code=$2} END {print code}')"
  if [[ "$release_http_code" != 404 ]]; then
    if [[ -n "$release_http_code" ]]; then
      echo "unable to check GitHub Release $tag (HTTP $release_http_code, gh exit $release_probe_status; release view exit $release_view_status)" >&2
    else
      echo "unable to check GitHub Release $tag (no HTTP response, gh exit $release_probe_status; release view exit $release_view_status)" >&2
    fi
    exit 1
  fi
  $GH_BIN release create "$tag" --repo "$REPOSITORY" --verify-tag \
    --draft --prerelease --latest=false \
    --title "无线麦SayAll.app $version" \
    --notes-file "$recovered/bundle/release-notes.md"
fi

expected_assets="$work_dir/expected-assets.tsv"
jq -r '.assets[] | [.name, (.size | tostring), .sha256] | @tsv' "$manifest" > "$expected_assets"
provenance_size="$(if [[ "$(uname -s)" == Darwin ]]; then /usr/bin/stat -f '%z' "$provenance"; else /usr/bin/stat -c '%s' "$provenance"; fi)"
provenance_sha="$(/usr/bin/shasum -a 256 "$provenance" | /usr/bin/awk '{print $1}')"
printf 'candidate-provenance.json\t%s\t%s\n' "$provenance_size" "$provenance_sha" >> "$expected_assets"

release_json="$($GH_BIN release view "$tag" --repo "$REPOSITORY" --json databaseId,isDraft,isPrerelease,tagName,name,body,assets)"
release_id="$(printf '%s\n' "$release_json" | jq -er '.databaseId | select(type == "number" and . > 0)')"
bind_release_tag() {
  local candidate_id="$1" bound_tag
  "$GH_BIN" api --method PATCH "repos/$REPOSITORY/releases/$candidate_id" \
    -f tag_name="$tag" -f target_commitish="$source_commit" >/dev/null
  bound_tag="$("$GH_BIN" api "repos/$REPOSITORY/releases/$candidate_id" | jq -r '.tag_name // empty')"
  [[ "$bound_tag" == "$tag" ]] || {
    echo "Unable to bind GitHub Release $candidate_id to Tag $tag" >&2
    return 1
  }
}
retraction_required=1
retract_failed_publication() {
  local exit_status=$?
  trap - EXIT
  if (( exit_status != 0 && retraction_required == 1 )); then
    echo "Preview verification failed; retaining the candidate as Draft" >&2
    if ! "$GH_BIN" api --method PATCH "repos/$REPOSITORY/releases/$release_id" \
        -F draft=true -f make_latest=false >/dev/null || \
       ! "$GH_BIN" api "repos/$REPOSITORY/releases/$release_id" | \
        jq -e --argjson id "$release_id" '.id == $id and .draft == true' >/dev/null; then
      echo "DRAFT RETRACTION FAILED; check this Release immediately: $release_id" >&2
    elif ! bind_release_tag "$release_id"; then
      echo "DRAFT TAG REBIND FAILED; check this Release immediately: $release_id" >&2
    fi
  fi
  exit "$exit_status"
}
trap retract_failed_publication EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# Resume public candidates under Draft protection too. Keep their metadata and
# immutable asset IDs intact while the complete authenticated readback runs.
if [[ "$(printf '%s\n' "$release_json" | jq -r '.isDraft')" == false ]]; then
  "$GH_BIN" api --method PATCH "repos/$REPOSITORY/releases/$release_id" \
    -F draft=true -f make_latest=false >/dev/null
fi
# GitHub may expose a new/retracted Draft under an untagged placeholder even
# when the lightweight tag already exists. Bind the exact tag before upload and
# readback so the fixed-tag URL and publication identity are stable.
bind_release_tag "$release_id"
release_name="$(printf '%s\n' "$release_json" | jq -r '.name // ""')"
expected_release_body="$(<"$recovered/bundle/release-notes.md")"
actual_release_body="$(printf '%s\n' "$release_json" | jq -r '.body // ""')"
[[ "$release_name" == "无线麦SayAll.app $version" && "$actual_release_body" == "$expected_release_body" ]] || {
  echo "Existing candidate metadata differs; refusing to overwrite Release Notes" >&2
  exit 1
}

remote_assets="$(printf '%s\n' "$release_json" | jq -r '.assets[] | [.name, (.size | tostring), (.digest // "")] | @tsv')"
while IFS=$'\t' read -r remote_name _ _; do
  [[ -n "$remote_name" ]] || continue
  /usr/bin/awk -F '\t' -v name="$remote_name" '$1 == name {found=1} END {exit !found}' "$expected_assets" || {
    echo "Existing Release contains an unexpected asset: $remote_name" >&2
    exit 1
  }
done <<< "$remote_assets"

while IFS=$'\t' read -r name expected_size expected_sha; do
  [[ -n "$name" ]] || continue
  remote_record="$(printf '%s\n' "$remote_assets" | /usr/bin/awk -F '\t' -v name="$name" '$1 == name {print; exit}')"
  if [[ -n "$remote_record" ]]; then
    IFS=$'\t' read -r _ remote_size remote_digest <<< "$remote_record"
    [[ "$remote_size" == "$expected_size" && "$remote_digest" == "sha256:$expected_sha" ]] || {
      echo "Existing Release asset differs from the staged bytes: $name" >&2
      exit 1
    }
    continue
  fi
  source_file="$public_dir/$name"
  [[ "$name" == candidate-provenance.json ]] && source_file="$provenance"
  $GH_BIN release upload "$tag" "$source_file" --repo "$REPOSITORY"
done < "$expected_assets"

release_json="$($GH_BIN release view "$tag" --repo "$REPOSITORY" --json databaseId,isDraft,isPrerelease,assets)"
printf '%s\n' "$release_json" | jq -e --argjson id "$release_id" \
  '.databaseId == $id and .isDraft == true' >/dev/null
remote_assets="$(printf '%s\n' "$release_json" | jq -r '.assets[] | [.name, (.size | tostring), (.digest // "")] | @tsv')"
[[ "$(printf '%s\n' "$remote_assets" | /usr/bin/awk 'NF {count++} END {print count+0}')" -eq \
   "$(/usr/bin/awk 'NF {count++} END {print count+0}' "$expected_assets")" ]] || {
  echo "Draft does not contain the exact staged asset count" >&2
  exit 1
}

authenticated_dir="$work_dir/authenticated"
/bin/mkdir -p "$authenticated_dir"
while IFS=$'\t' read -r name expected_size expected_sha; do
  asset_endpoint="$(printf '%s\n' "$release_json" | jq -er --arg name "$name" \
    '[.assets[] | select(.name == $name)] | select(length == 1) | .[0].apiUrl | ltrimstr("https://api.github.com/")')"
  [[ "$asset_endpoint" =~ ^repos/HD838A/remote-mic-app/releases/assets/[1-9][0-9]*$ ]] || {
    echo "Draft asset API identity is invalid: $name" >&2
    exit 1
  }
  printf '%s\n' "$release_json" | jq -e --arg name "$name" \
    --argjson size "$expected_size" --arg digest "sha256:$expected_sha" \
    '.assets[] | select(.name == $name) | .size == $size and .digest == $digest' >/dev/null
  "$GH_BIN" api "$asset_endpoint" \
    -H 'Accept: application/octet-stream' > "$authenticated_dir/$name"
  source_file="$public_dir/$name"
  [[ "$name" == candidate-provenance.json ]] && source_file="$provenance"
  /usr/bin/cmp -s "$source_file" "$authenticated_dir/$name" || {
    echo "Authenticated Draft download differs from staged bytes: $name" >&2
    exit 1
  }
done < "$expected_assets"
echo "DRAFT ASSETS VERIFIED BEFORE PUBLICATION"
if (( publication_deadline - SECONDS < 60 )); then
  echo "Publication verification budget exhausted before becoming public" >&2
  exit 1
fi
fetch_public_asset() {
  local url="$1" destination="$2" attempt remaining request_timeout
  for attempt in {1..20}; do
    remaining=$(( public_verification_deadline - SECONDS ))
    if (( remaining <= 0 )); then
      echo "Public verification deadline exceeded; retracting candidate" >&2
      return 1
    fi
    request_timeout="$remaining"
    (( request_timeout <= 120 )) || request_timeout=120
    if "$CURL_BIN" --fail --silent --show-error --location \
        --connect-timeout 10 --max-time "$request_timeout" \
        "$url" --output "$destination"; then
      return 0
    fi
    (( attempt == 20 )) || /bin/sleep 6
  done
  echo "Public asset download failed after bounded retries" >&2
  return 1
}

"$GH_BIN" api --method PATCH "repos/$REPOSITORY/releases/$release_id" \
  -F draft=false -F prerelease=true -f make_latest=false >/dev/null
"$GH_BIN" api "repos/$REPOSITORY/releases/$release_id" | jq -e --argjson id "$release_id" \
  '.id == $id and .draft == false and .prerelease == true' >/dev/null

# The public Release must exist before the private mirror/feed workflow can run.
# Keep that workflow inside the same protected publication step so CDN
# verification observes the mirrored bytes instead of racing a separate job.
if [[ -n "${PUBLISH_PUBLIC_HOOK:-}" ]]; then
  echo "PUBLIC RELEASE HOOK STARTED"
  if ! /bin/bash -c "$PUBLISH_PUBLIC_HOOK"; then
    echo "PUBLIC RELEASE HOOK FAILED" >&2
    exit 1
  fi
  echo "PUBLIC RELEASE HOOK PASS"
fi

# Start the public-verification clock only after the feed hook completes. The
# hook can legitimately take several minutes; charging that time against the
# bounded download window leaves no time to verify a just-published Release.
public_verification_timeout=300
if [[ "${RELEASE_ALLOW_LOCAL_FIXTURE:-0}" == 1 ]]; then
  public_verification_timeout="${RELEASE_FIXTURE_PUBLIC_TIMEOUT_SECONDS:-300}"
fi
[[ "$public_verification_timeout" =~ ^[1-9][0-9]*$ ]] || exit 2
public_verification_deadline=$(( SECONDS + public_verification_timeout ))
if (( public_verification_deadline > publication_deadline )); then
  public_verification_deadline="$publication_deadline"
fi
if (( SECONDS >= public_verification_deadline )); then
  echo "Publication verification budget exhausted after public release preparation" >&2
  exit 1
fi

github_dir="$work_dir/github"
cdn_dir="$work_dir/cdn"
/bin/mkdir -p "$github_dir" "$cdn_dir"
while IFS=$'\t' read -r name _ expected_sha; do
  [[ -n "$name" ]] || continue
  fetch_public_asset \
    "https://github.com/$REPOSITORY/releases/download/$tag/$name" "$github_dir/$name"
  [[ "$(/usr/bin/shasum -a 256 "$github_dir/$name" | /usr/bin/awk '{print $1}')" == "$expected_sha" ]] || {
    echo "GitHub fixed-tag download differs from staged bytes: $name" >&2
    exit 1
  }
  if [[ "$name" != candidate-provenance.json ]]; then
    fetch_public_asset \
      "https://download.sayall.app/mac/releases/$tag/$name" "$cdn_dir/$name"
    /usr/bin/cmp -s "$github_dir/$name" "$cdn_dir/$name" || {
      echo "CDN fixed-tag download differs from GitHub: $name" >&2
      exit 1
    }
  fi
done < "$expected_assets"

verify_channel_appcast() {
  local channel="$1"
  local appcast="$2"
  local expected_file="$3"
  local downloaded_file="$4"
  local attempt
  for attempt in {1..20}; do
    if fetch_public_asset \
        "https://download.sayall.app/mac/channels/$channel/$appcast" "$downloaded_file" && \
       /usr/bin/cmp -s "$expected_file" "$downloaded_file"; then
      return 0
    fi
    (( SECONDS < public_verification_deadline )) || return 1
    (( attempt < 20 )) && /bin/sleep 6
  done
  echo "Cloudflare $channel channel did not resolve to the expected appcast: $appcast" >&2
  return 1
}

stable_release_after="$($GH_BIN api "repos/$REPOSITORY/releases/latest")" || {
  echo "unable to verify releases/latest after publication" >&2
  exit 1
}
stable_latest_after="$(printf '%s\n' "$stable_release_after" | jq -r '.tag_name')"
printf '%s\n' "$stable_release_after" | jq -e \
  --arg tag "$stable_latest_after" \
  '.tag_name == $tag and ($tag | test("^v[0-9]+[.][0-9]+[.][0-9]+$")) and .draft == false and .prerelease == false' >/dev/null || {
  echo "releases/latest is no longer a formal stable Release" >&2
  exit 1
}
[[ "$stable_latest_after" == "$stable_latest_before" ]] || {
  echo "Preview publication changed releases/latest from $stable_latest_before to $stable_latest_after" >&2
  exit 1
}

# The Preview channel is synchronized and verified by the workflow's feed-sync
# step after this script returns. Checking it here would require a feed mutation
# that has not happened yet.
for appcast in appcast.xml appcast-intel.xml; do
  fetch_public_asset \
    "https://github.com/$REPOSITORY/releases/download/$stable_latest_after/$appcast" "$work_dir/stable-fixed-$appcast"
  verify_channel_appcast \
    stable "$appcast" "$work_dir/stable-fixed-$appcast" "$work_dir/stable-channel-$appcast"
done

retraction_required=0
echo "PREVIEW RELEASE PUBLISHED AND VERIFIED"
echo "TAG: $tag"
echo "SOURCE_COMMIT: $source_commit"
echo "ASSET_MANIFEST_SHA256: $manifest_sha"

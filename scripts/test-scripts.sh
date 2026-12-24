#!/usr/bin/env bash
# Tests for assemble-site.sh and check-site.sh, run against small fake folders.
#
# Usage:
#   scripts/test-scripts.sh [SCRIPTS_DIR]
#
# SCRIPTS_DIR defaults to this script's folder; pass another folder to run the
# same cases against a different copy of the two scripts. Every case builds
# its own fixture under a fresh temporary folder, so a script that deletes the
# wrong thing can only delete fake files. Exits non-zero if any case fails.

set -uo pipefail

scripts="${1:-$(cd "$(dirname "$0")" && pwd)}"
tmp_root="$(mktemp -d)"
trap 'rm -rf "$tmp_root"' EXIT

passed=0
failed=0
case_no=0

# fixture DIR: a minimal spec build, landing source, docs build, harness build.
fixture() {
  local d="$1"
  mkdir -p "$d/spec/specification/overview" "$d/spec/ns" "$d/spec/schema/1.0.0" \
    "$d/spec/schema/latest" "$d/spec/schema/v1" "$d/landing" "$d/docs" "$d/harness"
  echo '<title>Spec introduction</title>' > "$d/spec/index.html"
  echo '<svg/>' > "$d/spec/favicon.svg"
  echo 'overview' > "$d/spec/specification/overview/index.html"
  echo 'ns' > "$d/spec/ns/index.html"
  echo '{}' > "$d/spec/ns/vocabulary.jsonld"
  for v in . 1.0.0 latest v1; do echo '{}' > "$d/spec/schema/$v/mif.schema.json"; done
  cat > "$d/spec/schema/index.json" <<'JSON'
{
  "canonicalBase": "https://example.test/schema/",
  "aliases": {"latest": "1.0.0", "v1": "1.0.0"},
  "versions": ["1.0.0"],
  "schemas": [
    {
      "id": "mif",
      "canonical": "https://example.test/schema/mif.schema.json",
      "versioned": {
        "1.0.0": "https://example.test/schema/1.0.0/mif.schema.json",
        "latest": "https://example.test/schema/latest/mif.schema.json",
        "v1": "https://example.test/schema/v1/mif.schema.json"
      }
    }
  ]
}
JSON
  echo '<title>Landing page</title>' > "$d/landing/index.html"
  echo '<svg/>' > "$d/landing/favicon.svg"
  echo 'docs' > "$d/docs/index.html"
  echo 'harness' > "$d/harness/index.html"
}

# assembled DIR: fixture plus a site assembled from it by plain copies, so the
# check-site cases do not depend on assemble-site.sh.
assembled() {
  local d="$1"
  fixture "$d"
  mkdir -p "$d/site/docs" "$d/site/research-harness-template"
  cp -R "$d/spec/." "$d/site/"
  cp "$d/landing/index.html" "$d/landing/favicon.svg" "$d/site/"
  cp -R "$d/docs/." "$d/site/docs/"
  cp -R "$d/harness/." "$d/site/research-harness-template/"
  touch "$d/site/.nojekyll"
}

# expect NAME WANT PATTERN FORBID -- COMMAND...
#   WANT     pass | fail  (the command's exit status)
#   PATTERN  text the output must contain ('' for none)
#   FORBID   text the output must not contain ('' for none)
expect() {
  local name="$1" want="$2" pattern="$3" forbid="$4"
  shift 5
  local out status got ok=1
  out="$("$@" 2>&1)"
  status=$?
  if [ "$status" -eq 0 ]; then got=pass; else got=fail; fi
  [ "$got" = "$want" ] || ok=0
  if [ -n "$pattern" ] && ! grep -qF -- "$pattern" <<< "$out"; then ok=0; fi
  if [ -n "$forbid" ] && grep -qF -- "$forbid" <<< "$out"; then ok=0; fi
  if [ "$ok" -eq 1 ]; then
    passed=$((passed + 1))
    echo "ok    $name (exit $status)"
  else
    failed=$((failed + 1))
    echo "NOT OK $name: wanted $want with '$pattern', without '$forbid'; got exit $status"
    echo "$out" | tail -n 4 | cut -c1-200 | sed 's/^/        | /'
  fi
}

new_case() {
  case_no=$((case_no + 1))
  d="$tmp_root/case$case_no"
  mkdir "$d"
}

assemble="$scripts/assemble-site.sh"
check="$scripts/check-site.sh"

echo "== check-site.sh =="

new_case; assembled "$d"
expect "C0 valid site passes" pass "all checks passed" "" -- \
  "$check" --site "$d/site" --spec "$d/spec" --landing "$d/landing" --research-harness

new_case; assembled "$d"
expect "C1 --spec is not a folder" fail "is not a folder" "all checks passed" -- \
  "$check" --site "$d/site" --spec "$d/no-such-folder" --landing "$d/landing"

new_case; assembled "$d"; mkdir "$d/empty"
expect "C2 --spec is an empty folder" fail "no spec files" "all checks passed" -- \
  "$check" --site "$d/site" --spec "$d/empty" --landing "$d/landing"

new_case; assembled "$d"
jq '.schemas = []' "$d/spec/schema/index.json" > "$d/site/schema/index.json"
cp "$d/site/schema/index.json" "$d/spec/schema/index.json"
expect "C3 catalog names zero files" fail "check-site: FAIL" "all checks passed" -- \
  "$check" --site "$d/site" --spec "$d/spec" --landing "$d/landing"

for key in versions aliases schemas; do
  new_case; assembled "$d"
  jq "del(.$key)" "$d/spec/schema/index.json" > "$d/site/schema/index.json"
  cp "$d/site/schema/index.json" "$d/spec/schema/index.json"
  expect "C4 catalog without .$key fails cleanly" fail "check-site: FAIL" "jq: error" -- \
    "$check" --site "$d/site" --spec "$d/spec" --landing "$d/landing"
  new_case; assembled "$d"
  jq "del(.$key)" "$d/spec/schema/index.json" > "$d/site/schema/index.json"
  cp "$d/site/schema/index.json" "$d/spec/schema/index.json"
  expect "C4 catalog without .$key writes ::error::" fail "::error::check-site" "jq: error" -- \
    env GITHUB_ACTIONS=true "$check" --site "$d/site" --spec "$d/spec" --landing "$d/landing"
done

new_case; assembled "$d"
expect "C5 trailing slashes on folder arguments" pass "all checks passed" "" -- \
  "$check" --site "$d/site/" --spec "$d/spec//" --landing "$d/landing/" --research-harness

new_case; assembled "$d"; ln -s /etc/hosts "$d/spec/schema/linked.json"
expect "C6 symlink in the spec build" fail "symlink" "all checks passed" -- \
  "$check" --site "$d/site" --spec "$d/spec" --landing "$d/landing"

new_case; assembled "$d"; ln -s /etc/hosts "$d/site/schema/linked.json"
expect "C7 symlink in the site" fail "symlink" "all checks passed" -- \
  "$check" --site "$d/site" --spec "$d/spec" --landing "$d/landing"

new_case; assembled "$d"
mv "$d/landing/index.html" "$d/landing/real.html"; ln -s real.html "$d/landing/index.html"
expect "C8 landing index.html is a symlink" fail "symlink" "all checks passed" -- \
  "$check" --site "$d/site" --spec "$d/spec" --landing "$d/landing"

echo "== assemble-site.sh =="

new_case; fixture "$d"
expect "A0 valid sources assemble" pass "root of" "" -- \
  "$assemble" --spec "$d/spec" --landing "$d/landing" --docs "$d/docs" \
  --research-harness "$d/harness" --out "$d/out"

new_case; fixture "$d"
expect "A1 trailing slashes on folder arguments" pass "root of" "" -- \
  "$assemble" --spec "$d/spec/" --landing "$d/landing//" --docs "$d/docs/" \
  --research-harness "$d/harness/" --out "$d/out/"
expect "A1 ... and the result passes check-site" pass "all checks passed" "" -- \
  "$check" --site "$d/out/" --spec "$d/spec/" --landing "$d/landing/" --research-harness

for src in spec docs harness; do
  new_case; fixture "$d"; ln -s /etc/hosts "$d/$src/linked.txt"
  expect "A2 symlink in the $src build" fail "symlink" "root of" -- \
    "$assemble" --spec "$d/spec" --landing "$d/landing" --docs "$d/docs" \
    --research-harness "$d/harness" --out "$d/out"
done

new_case; fixture "$d"
mv "$d/landing/favicon.svg" "$d/landing/real.svg"; ln -s real.svg "$d/landing/favicon.svg"
expect "A3 landing favicon.svg is a symlink" fail "symlink" "root of" -- \
  "$assemble" --spec "$d/spec" --landing "$d/landing" --docs "$d/docs" --out "$d/out"

new_case; fixture "$d"
expect "A4 --out equals a source" fail "--out" "root of" -- \
  "$assemble" --spec "$d/spec" --landing "$d/landing" --docs "$d/docs" --out "$d/spec"
expect "A4 ... and the source survives" pass "" "" -- test -f "$d/spec/schema/mif.schema.json"

new_case; fixture "$d"
expect "A5 --out sits inside a source" fail "--out" "root of" -- \
  "$assemble" --spec "$d/spec" --landing "$d/landing" --docs "$d/docs" --out "$d/docs/out"
expect "A5 ... and no folder was made there" fail "" "" -- test -e "$d/docs/out"

new_case; fixture "$d"
expect "A6 --out contains the sources" fail "--out" "root of" -- \
  "$assemble" --spec "$d/spec" --landing "$d/landing" --docs "$d/docs" --out "$d"
expect "A6 ... and the sources survive" pass "" "" -- test -f "$d/docs/index.html"

new_case; fixture "$d"
expect "A7 --out reaches a source through .." fail "--out" "root of" -- \
  "$assemble" --spec "$d/spec" --landing "$d/landing" --docs "$d/docs" --out "$d/landing/../spec"
expect "A7 ... and the source survives" pass "" "" -- test -f "$d/spec/index.html"

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]

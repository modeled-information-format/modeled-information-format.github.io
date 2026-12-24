#!/usr/bin/env bash
# Fail the deploy if the assembled site is missing anything the MIF
# specification's own site serves today, or if the landing page is not at "/".
#
# Nothing here hard-codes a schema version: versions and aliases are read from
# the built schema/index.json.
#
# Usage:
#   scripts/check-site.sh --site DIR --spec DIR --landing DIR [--research-harness]
#
#   --site     the assembled site (output of assemble-site.sh)
#   --spec     the specification's dist/ that was assembled
#   --landing  the landing source (index.html, favicon.svg)
#   --research-harness  also require /research-harness-template/

set -euo pipefail

site="" spec="" landing="" want_harness=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --site) site="${2:?--site needs a directory}"; shift 2 ;;
    --spec) spec="${2:?--spec needs a directory}"; shift 2 ;;
    --landing) landing="${2:?--landing needs a directory}"; shift 2 ;;
    --research-harness) want_harness=1; shift ;;
    *) echo "check-site: unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ -z "$site" ] || [ -z "$spec" ] || [ -z "$landing" ]; then
  echo "check-site: --site, --spec and --landing are all required" >&2
  exit 2
fi

# A trailing slash on a folder argument must not change any path below.
strip_slashes() {
  local p="$1"
  while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do p="${p%/}"; done
  printf '%s' "$p"
}
site="$(strip_slashes "$site")"
spec="$(strip_slashes "$spec")"
landing="$(strip_slashes "$landing")"

failures=0
miss() {
  echo "check-site: FAIL: $*" >&2
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error::check-site: $*"; fi
  failures=$((failures + 1))
}
finish() {
  if [ "$failures" -gt 0 ]; then
    echo "check-site: $failures check(s) failed" >&2
    exit 1
  fi
  echo "check-site: all checks passed"
}

# Without all three folders nothing below can be trusted, so stop here.
[ -d "$site" ] || miss "--site is not a folder: $site"
[ -d "$spec" ] || miss "--spec is not a folder: $spec"
[ -d "$landing" ] || miss "--landing is not a folder: $landing"
[ "$failures" -eq 0 ] || finish

# --- No symlinks ---------------------------------------------------------------
# The comparisons below use `find -type f`, which does not see symlinks, and
# the Pages upload would publish a symlink's target unchecked.
for dir in "$spec" "$site"; do
  while IFS= read -r link; do
    miss "symlink where a file is expected: $link"
  done < <(find "$dir/." -type l)
done
for f in index.html favicon.svg; do
  [ ! -L "$landing/$f" ] || miss "landing file is a symlink: $landing/$f"
done

need_file() { [ -f "$site/$1" ] || miss "missing file: /$1"; }
need_dir() { [ -d "$site/$1" ] || miss "missing folder: /$1/"; }

# --- The landing page is at "/" ----------------------------------------------
need_file index.html
title="$(sed -n 's:.*<title>\(.*\)</title>.*:\1:p' "$landing/index.html" | head -n 1)"
if [ -z "$title" ]; then
  miss "could not read a <title> from the landing source"
elif ! grep -qF "<title>$title</title>" "$site/index.html"; then
  miss "/index.html does not carry the landing title: $title"
fi
cmp -s "$landing/index.html" "$site/index.html" \
  || miss "/index.html is not the landing page byte for byte"
cmp -s "$landing/favicon.svg" "$site/favicon.svg" \
  || miss "/favicon.svg is not the landing favicon byte for byte"

# --- Specification pages -----------------------------------------------------
need_file specification/overview/index.html

# --- Namespace documents -----------------------------------------------------
need_file ns/index.html
ns_docs=0
for f in "$site"/ns/*.jsonld; do
  [ -f "$f" ] && ns_docs=$((ns_docs + 1))
done
[ "$ns_docs" -ge 1 ] || miss "no namespace document (*.jsonld) under /ns/"

# --- Schemas: canonical, catalog, aliases, every listed version --------------
need_file schema/mif.schema.json
need_file schema/index.json
need_dir schema/latest
if [ -f "$site/schema/index.json" ]; then
  catalog="$site/schema/index.json"
  # The shape is checked first, so a catalog that lacks a key is reported as a
  # failed check and never as a raw jq error.
  shape_ok=1
  cat_has() { jq -e "$1" "$catalog" > /dev/null 2>&1; }
  if ! cat_has '.'; then
    miss "/schema/index.json is not valid JSON"; shape_ok=0
  else
    cat_has '(.versions | type) == "array" and (.versions | length) > 0 and all(.versions[]; type == "string")' \
      || { miss "/schema/index.json has no .versions list of version names"; shape_ok=0; }
    cat_has '(.aliases | type) == "object" and (.aliases | length) > 0' \
      || { miss "/schema/index.json has no .aliases object"; shape_ok=0; }
    cat_has '(.schemas | type) == "array" and (.schemas | length) > 0 and all(.schemas[]; (.canonical | type) == "string")' \
      || { miss "/schema/index.json has no .schemas list with a canonical address each"; shape_ok=0; }
    cat_has '(.canonicalBase | type) == "string" and (.canonicalBase | length) > 0' \
      || { miss "/schema/index.json has no .canonicalBase"; shape_ok=0; }
  fi

  if [ "$shape_ok" -eq 1 ]; then
    versions="$(jq -r '.versions[]' "$catalog")"
    for v in $versions; do
      need_dir "schema/$v"
      need_file "schema/$v/mif.schema.json"
    done

    aliases="$(jq -r '.aliases | keys[]' "$catalog")"
    major_aliases=0
    for a in $aliases; do
      need_dir "schema/$a"
      need_file "schema/$a/mif.schema.json"
      case "$a" in v[0-9]*) major_aliases=$((major_aliases + 1)) ;; esac
    done
    [ "$major_aliases" -ge 1 ] || miss "no major alias folder (/schema/v*/) named in /schema/index.json"

    # Every address the catalog names under its own base must be a file here.
    base="$(jq -r '.canonicalBase' "$catalog")"
    urls="$(jq -r '.schemas[] | .canonical, ((.versioned // {}) | if type == "object" then .[] else empty end) | strings' "$catalog")"
    named=0
    for u in $urls; do
      case "$u" in
        "$base"*) need_file "schema/${u#"$base"}"; named=$((named + 1)) ;;
        *) miss "/schema/index.json names an address outside $base: $u" ;;
      esac
    done
    [ "$named" -gt 0 ] || miss "/schema/index.json names no schema files"
    echo "check-site: schema catalog: $(echo "$versions" | wc -w | tr -d ' ') versions, $(echo "$aliases" | wc -w | tr -d ' ') aliases, $named named files"
  fi
fi

# --- Nothing the spec build emitted was lost or altered ----------------------
# Every file of the spec's dist/ must be in the site unchanged, except the two
# root files the landing replaces and CNAME, which is never copied.
spec_files=0
while IFS= read -r -d '' f; do
  rel="${f#"$spec"/}"
  case "$rel" in index.html | favicon.svg | CNAME) continue ;; esac
  spec_files=$((spec_files + 1))
  if [ ! -f "$site/$rel" ]; then
    miss "spec file missing from the site: /$rel"
  elif ! cmp -s "$f" "$site/$rel"; then
    miss "spec file altered in the site: /$rel"
  fi
done < <(find "$spec" -type f -print0)
echo "check-site: $spec_files spec files compared with the site"
[ "$spec_files" -gt 0 ] || miss "no spec files were found to compare in --spec: $spec"

# --- The other sections, and what must not be there --------------------------
need_file docs/index.html
if [ "$want_harness" -eq 1 ]; then
  need_file research-harness-template/index.html
fi
need_file .nojekyll
[ ! -e "$site/CNAME" ] || miss "/CNAME must not be in the composed site"

finish

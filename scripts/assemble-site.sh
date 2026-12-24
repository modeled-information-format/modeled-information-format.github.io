#!/usr/bin/env bash
# Assemble the published org site from its already-built sources.
#
# Called by .github/workflows/deploy.yml and by anyone who wants to reproduce
# the composition locally: the workflow holds no assembly logic of its own, so
# a local run and a CI run cannot differ.
#
# Order matters:
#   1. the MIF specification's dist/ is copied to the site root FIRST
#      (specification/, ns/, schema/, ontologies/, _astro/, pagefind/, ...);
#   2. the landing's index.html and favicon.svg are placed OVER it, so the
#      landing page wins at "/";
#   3. doc-site's dist/ is mounted at /docs/;
#   4. research-harness-template's dist/ is mounted at
#      /research-harness-template/ (optional locally, passed in CI).
#
# The only overlap allowed between sources is the two root files the landing
# is meant to replace (index.html, favicon.svg). Any other path that two
# sources both supply fails the build before anything is published.
#
# Usage:
#   scripts/assemble-site.sh --spec DIR --landing DIR --docs DIR \
#       [--research-harness DIR] --out DIR

set -euo pipefail

spec="" landing="" docs="" harness="" out=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --spec) spec="${2:?--spec needs a directory}"; shift 2 ;;
    --landing) landing="${2:?--landing needs a directory}"; shift 2 ;;
    --docs) docs="${2:?--docs needs a directory}"; shift 2 ;;
    --research-harness) harness="${2:?--research-harness needs a directory}"; shift 2 ;;
    --out) out="${2:?--out needs a directory}"; shift 2 ;;
    *) echo "assemble-site: unknown argument: $1" >&2; exit 2 ;;
  esac
done

fail() {
  echo "assemble-site: $*" >&2
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error::assemble-site: $*"; fi
  exit 1
}

warn() {
  echo "assemble-site: warning: $*" >&2
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::warning::assemble-site: $*"; fi
}

[ -n "$spec" ] && [ -n "$landing" ] && [ -n "$docs" ] && [ -n "$out" ] \
  || fail "--spec, --landing, --docs and --out are all required"

# A trailing slash on a folder argument must not change any path below.
strip_slashes() {
  local p="$1"
  while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do p="${p%/}"; done
  printf '%s' "$p"
}
spec="$(strip_slashes "$spec")"
landing="$(strip_slashes "$landing")"
docs="$(strip_slashes "$docs")"
out="$(strip_slashes "$out")"
if [ -n "$harness" ]; then harness="$(strip_slashes "$harness")"; fi

# The two root files the landing replaces. Nothing else may overlap.
landing_files="index.html favicon.svg"

[ -d "$spec" ] || fail "--spec is not a folder: $spec"
[ -d "$landing" ] || fail "--landing is not a folder: $landing"
[ -d "$docs" ] || fail "--docs is not a folder: $docs"
[ -f "$spec/index.html" ] || fail "spec build has no index.html: $spec"
[ -f "$docs/index.html" ] || fail "doc-site build has no index.html: $docs"
for f in $landing_files; do
  [ -f "$landing/$f" ] || fail "landing source has no $f: $landing"
done
if [ -n "$harness" ]; then
  [ -d "$harness" ] || fail "--research-harness is not a folder: $harness"
  [ -f "$harness/index.html" ] || fail "research-harness build has no index.html: $harness"
fi

# --- --out must be apart from every source, before anything is deleted --------
# --out is removed and rebuilt, so it must not be a source, hold a source, or
# sit inside one. Compared as physical paths, so "..", "." and symlinked
# parents cannot hide an overlap. Its parent folder must already exist.
physical() { (cd "$1" 2> /dev/null && pwd -P); }
out_parent="$(physical "$(dirname "$out")")" \
  || fail "the parent folder of --out does not exist: $out"
out_name="$(basename "$out")"
case "$out_name" in
  . | ..) out_abs="$(physical "$out")" || fail "--out cannot be resolved: $out" ;;
  *) out_abs="${out_parent%/}/$out_name" ;;
esac
if [ -d "$out" ]; then out_abs="$(physical "$out")"; fi
[ "$out_abs" != "/" ] || fail "--out must not be the filesystem root"
for src in "$spec" "$landing" "$docs" "$harness"; do
  [ -n "$src" ] || continue
  src_abs="$(physical "$src")" || fail "source folder cannot be resolved: $src"
  case "$out_abs/" in
    "$src_abs/"*) fail "--out ($out_abs) is, or sits inside, a source folder ($src_abs); nothing deleted" ;;
  esac
  case "$src_abs/" in
    "$out_abs/"*) fail "--out ($out_abs) contains a source folder ($src_abs); nothing deleted" ;;
  esac
done

# --- No symlinks in any source ------------------------------------------------
# The collision list below is built with `find -type f`, which does not see
# symlinks, and the Pages upload would publish a symlink's target unchecked.
symlinks=0
for src in "$spec" "$docs" "$harness"; do
  [ -n "$src" ] || continue
  while IFS= read -r link; do
    echo "assemble-site: symlink in a source build: $link" >&2
    symlinks=$((symlinks + 1))
  done < <(find "$src/." -type l)
done
for f in $landing_files; do
  if [ -L "$landing/$f" ]; then
    echo "assemble-site: landing file is a symlink: $landing/$f" >&2
    symlinks=$((symlinks + 1))
  fi
done
[ "$symlinks" -eq 0 ] || fail "$symlinks symlink(s) in the sources; nothing assembled"

script_dir="$(cd "$(dirname "$0")" && pwd)"

# --- Collision check, before anything is written -----------------------------
# The spec owns the root, so every root-level name it emits is compared with
# the names the other sources claim.
collisions=0
for mount in docs research-harness-template; do
  if [ -e "$spec/$mount" ]; then
    echo "assemble-site: collision: the spec build emits /$mount, which is a composed section" >&2
    collisions=$((collisions + 1))
  fi
done

# Every file each source would publish, as its path in the site. A path named
# by two sources is a collision unless it is one of the two landing files.
manifest="$(mktemp)"
trap 'rm -f "$manifest"' EXIT
(cd "$spec" && find . -type f ! -path ./CNAME | sed 's:^\./::') >> "$manifest"
for f in $landing_files; do echo "$f" >> "$manifest"; done
(cd "$docs" && find . -type f | sed 's:^\./:docs/:') >> "$manifest"
if [ -n "$harness" ]; then
  (cd "$harness" && find . -type f | sed 's:^\./:research-harness-template/:') >> "$manifest"
fi
while IFS= read -r dup; do
  case "$dup" in
    index.html | favicon.svg) ;;
    *) echo "assemble-site: collision: /$dup is supplied by more than one source" >&2
       collisions=$((collisions + 1)) ;;
  esac
done < <(sort "$manifest" | uniq -d)
echo "assemble-site: $(wc -l < "$manifest" | tr -d ' ') files from all sources checked for collisions"
[ "$collisions" -eq 0 ] || fail "$collisions path collision(s) between sources; nothing assembled"

# Root-level names that another repository's own project Pages site serves at
# https://<org>.github.io/<name>/. GitHub routes that whole path prefix to the
# project site, so anything the composed site puts there is never served.
# That cannot be fixed here; it is reported so it is never silent.
if [ -f "$script_dir/project-sites.txt" ]; then
  while IFS= read -r name; do
    case "$name" in '' | '#'*) continue ;; esac
    if [ -e "$spec/$name" ]; then
      warn "the spec build emits /$name/, but the '$name' repository's own Pages site serves that path; the composed copy is shadowed"
    fi
  done < "$script_dir/project-sites.txt"
fi

# --- Assemble ----------------------------------------------------------------
rm -rf "$out"
mkdir -p "$out"

# 1. The specification, at the same paths it has on its own site.
cp -R "$spec/." "$out/"
# The custom domain is a Pages setting, never a file in the composed site.
rm -f "$out/CNAME"

# 2. The landing wins at "/".
for f in $landing_files; do
  cp "$landing/$f" "$out/$f"
done

# 3. Ecosystem docs under /docs (Astro built with base "/docs").
[ ! -e "$out/docs" ] || fail "collision: $out/docs already exists"
mkdir "$out/docs"
cp -R "$docs/." "$out/docs/"

# 4. Research-harness docs under /research-harness-template.
if [ -n "$harness" ]; then
  [ ! -e "$out/research-harness-template" ] \
    || fail "collision: $out/research-harness-template already exists"
  mkdir "$out/research-harness-template"
  cp -R "$harness/." "$out/research-harness-template/"
else
  echo "assemble-site: no --research-harness given; /research-harness-template/ not assembled"
fi

# Skip Jekyll so Astro's _astro/ assets are served verbatim.
touch "$out/.nojekyll"

echo "assemble-site: root of $out:"
ls -A "$out"

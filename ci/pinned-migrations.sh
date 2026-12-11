#!/usr/bin/env bash
# Migrations of the git-pinned Decidim engines (vocdoni/decidim) and of decidim-elections-vocdoni
# (vocdoni/decidim-secure_elections) that db/migrate lacks, compared by base name as pin-bump-check.sh
# does. Reads the pinned repositories with git only; never runs their code.
#
# usage: pinned-migrations.sh check|copy <Gemfile.lock> <db/migrate dir>
#   check  print each missing migration; exit 1 if there is any
#   copy   write them into the directory the way `railties:install:migrations` does (new timestamp,
#          .<engine> suffix, "This migration comes from" line) and print the new file names
# Exit 2: bad arguments, or a pinned repository cannot be read.
set -euo pipefail

usage() { echo "usage: $0 check|copy <Gemfile.lock> <db/migrate dir>" >&2; exit 2; }
[ $# -eq 3 ] || usage
mode=$1 lock=$2 dir=$3
case $mode in check | copy) ;; *) usage ;; esac
if [ ! -f "$lock" ] || [ ! -d "$dir" ]; then usage; fi

decidim_remote=https://github.com/vocdoni/decidim.git
gem_remote=https://github.com/vocdoni/decidim-secure_elections.git
name_re='^([0-9]+)_([a-z0-9_]+)(\.[a-z0-9_]+)?\.rb$'

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

revision() { awk -v r="  remote: $1" '$0 == r { f = 1 } f && $1 == "revision:" { print $2; exit }' "$lock"; }

# fetch <remote> <revision> <dir>: the commit's tree, blobs fetched on demand (partial clone).
fetch() {
  git init -q "$3"
  git -C "$3" remote add origin "$1"
  if ! git -C "$3" fetch -q --depth 1 --filter=blob:none origin "$2" 2> "$work/fetch.err"; then
    echo "cannot fetch $2 from $1: $(head -c 300 "$work/fetch.err")" >&2
    exit 2
  fi
}

have=$(find "$dir" -maxdepth 1 -type f -name '*.rb' -printf '%f\n' | sed -nE "s/$name_re/\\2/p" | sort -u)

# One line per migration at the pins: <original version> <scope> <repo dir> <revision> <path>
: > "$work/pinned"
rev=$(revision "$decidim_remote")
if [ -n "$rev" ]; then
  [[ "$rev" =~ ^[0-9a-f]{40}$ ]] || { echo "bad revision for $decidim_remote" >&2; exit 2; }
  engines=$(awk -v r="  remote: $decidim_remote" '
    /^GIT$/ { b = 0 } $0 == r { b = 1 } /^$/ { b = 0 }
    b && /^    decidim-[a-z_]+ \(/ { print $1 }' "$lock" | sort -u)
  fetch "$decidim_remote" "$rev" "$work/decidim"
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    # Each engine's migrations carry its engine name: decidim-core's is plain "decidim".
    scope=${e//-/_}
    [ "$e" = decidim-core ] && scope=decidim
    git -C "$work/decidim" ls-tree --name-only "$rev" "$e/db/migrate/" \
      | while IFS= read -r p; do echo "$scope $work/decidim $rev $p"; done >> "$work/pinned"
  done <<<"$engines"
fi
rev=$(revision "$gem_remote")
if [ -n "$rev" ]; then
  [[ "$rev" =~ ^[0-9a-f]{40}$ ]] || { echo "bad revision for $gem_remote" >&2; exit 2; }
  fetch "$gem_remote" "$rev" "$work/gem"
  git -C "$work/gem" ls-tree --name-only "$rev" db/migrate/ \
    | while IFS= read -r p; do echo "decidim_elections_vocdoni $work/gem $rev $p"; done >> "$work/pinned"
fi

# Missing ones, in their original order.
: > "$work/missing"
while read -r scope repo rev path; do
  f=${path##*/}
  [[ "$f" =~ $name_re ]] || { echo "unexpected migration name in a pinned repository: $path" >&2; exit 2; }
  grep -qxF "${BASH_REMATCH[2]}" <<<"$have" || echo "${BASH_REMATCH[1]} ${BASH_REMATCH[2]} $scope $repo $rev $path" >> "$work/missing"
done < "$work/pinned"
sort -n -o "$work/missing" "$work/missing"

if [ "$mode" = check ]; then
  [ -s "$work/missing" ] || exit 0
  while read -r _ name scope _ _ path; do echo "missing: $name ($scope, $path)"; done < "$work/missing"
  exit 1
fi

# copy: versions follow railties' next_migration_number, max(now, last + 1).
last=$(find "$dir" -maxdepth 1 -type f -name '*.rb' -printf '%f\n' | sed -nE "s/$name_re/\\1/p" | sort -n | tail -1)
version=$(date -u +%Y%m%d%H%M%S)
[ -n "$last" ] && [ "$last" -ge "$version" ] && version=$((last + 1))
while read -r orig name scope repo rev path; do
  out="$dir/${version}_$name.$scope.rb"
  git -C "$repo" cat-file -p "$rev:$path" > "$work/src"
  # The line goes after any leading magic comments (and the blank line after them), as railties puts it.
  awk -v line="# This migration comes from $scope (originally $orig)" '
    !done && /^#.*(en)?coding:[[:space:]]*[^[:space:]]+|^#[[:space:]]*frozen_string_literal:[[:space:]]*(true|false)/ { print; magic = 1; next }
    !done && magic && !blank && /^$/ { print; blank = 1; next }
    !done { print line; done = 1 }
    { print }
    END { if (!done) print line }' "$work/src" > "$out"
  echo "${out##*/}"
  version=$((version + 1))
done < "$work/missing"

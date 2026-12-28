#!/usr/bin/env bash
# Versions that are pinned in more than one place and have to agree.
# `just version-check` and the CI Check job both run this script.
set -euo pipefail
cd "$(dirname "$0")/.."

fail=0
problem() {
  echo "$1"
  fail=1
}

# Docs and examples pin the current crate version. Blog posts and upgrade guides
# keep the version they were written for. The last matching glob wins in grep, so
# --exclude stays after --include.
VERSION=$(grep '^version' rapina/Cargo.toml | head -1 | sed 's/.*"\(.*\)"/\1/')
MINOR="${VERSION%.*}"
BAD=$(grep -rn 'rapina = { version = "' docs/ rapina/examples/ --exclude-dir="blog" \
  --include="*.md" --include="*.toml" --exclude="upgrading-to-*.md" \
  | grep -v "\"$VERSION\"\|\"$MINOR\"\|\"\.\.\.\"" || true)
if [ -n "$BAD" ]; then
  problem "Outdated version references found (expected $VERSION or $MINOR):"
  echo "$BAD"
fi

# The MSRV lives in every place CONTRIBUTING.md lists.
MANIFESTS=(rapina/Cargo.toml rapina-macros/Cargo.toml rapina-cli/Cargo.toml)
MSRVS=$(grep -h '^rust-version' "${MANIFESTS[@]}" | sed 's/.*"\(.*\)"/\1/' | sort -u)
if [ "$(echo "$MSRVS" | wc -l | tr -d ' ')" != 1 ]; then
  problem "rust-version differs across ${MANIFESTS[*]}:"
  grep -H '^rust-version' "${MANIFESTS[@]}"
fi
MSRV=$(echo "$MSRVS" | head -1)
MSRV_RE=${MSRV//./\\.}

MSRV_JOB=$(awk '/^  msrv:/ { f = 1; print; next } f && /^  [a-z]/ { exit } f' .github/workflows/ci.yml)
for want in "name: MSRV ($MSRV)" "toolchain: \"$MSRV\"" "'^rustc $MSRV_RE\\.'"; do
  grep -qF -- "$want" <<<"$MSRV_JOB" \
    || problem ".github/workflows/ci.yml: MSRV job does not contain $want (rust-version is $MSRV)"
done
grep -qF -- "- Rust $MSRV or later" CONTRIBUTING.md \
  || problem "CONTRIBUTING.md: prerequisites do not say Rust $MSRV"
grep -qF -- "Rapina supports Rust $MSRV and newer" CONTRIBUTING.md \
  || problem "CONTRIBUTING.md: MSRV section does not say Rust $MSRV"
grep -qF -- "FROM rust:$MSRV-" docs/content/docs/guides/deployment.md \
  || problem "docs/content/docs/guides/deployment.md: Dockerfile does not build on rust:$MSRV"

# The route harness builds rapina from its path with its own lockfile, which the
# workspace build never touches. A dependency change in rapina leaves it stale.
HARNESS=.claude/skills/verify-public-routes/harness/Cargo.toml
cargo metadata --locked --format-version 1 --manifest-path "$HARNESS" >/dev/null \
  || problem "$(dirname "$HARNESS")/Cargo.lock is out of date: run cargo update -w --manifest-path $HARNESS"

[ "$fail" = 0 ] || exit 1
echo "pins ok (version $VERSION, MSRV $MSRV)"

#!/usr/bin/env bash
# Runs the public route resolution check against the real rapina crate.
# Usage: .claude/skills/verify-public-routes/run.sh [extra cargo test args]
# PROPTEST_CASES=N overrides the number of generated cases (default 1000).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"

# Use the toolchain the repo pins, even if RUSTUP_TOOLCHAIN says otherwise.
channel="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$repo/rust-toolchain.toml")"
export RUSTUP_TOOLCHAIN="$channel"

# Own target dir: never shares or wipes the workspace target/.
export CARGO_TARGET_DIR="$here/harness/target"

cd "$here/harness"
exec cargo test --locked --test public_routes "$@"

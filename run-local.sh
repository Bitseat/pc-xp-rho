#!/bin/sh
# Run f1r3lang programs on this computer, without a node or blockchain:
# with rholang-cli, the Rholang interpreter of F1R3FLY's node on its own.
#
#   ./run-local.sh                 run pc-xp.rho, after the corpus it reads
#   ./run-local.sh P.rho           the same for P.rho, a variant of pc-xp.rho
#                                  such as pc-xp-parallel.rho
#   ./run-local.sh A.rho B.rho     run A.rho, then B.rho, in the same tuplespace
#
# The first run builds rholang-cli from github.com/F1R3FLY-io/f1r3node-rust
# (the version of the node run-rho.sh runs, 0.4.46) in ~/.cache/f1r3node-rust,
# or F1R3NODE_SRC, at low priority, in about 25 minutes: Rust from rustup and
# protoc are needed.  Three patches adapt it: rholang-cli-threads.patch lets
# it run on more threads, rspace-standalone.patch keeps its memory from
# growing with every message, by not recording what only a node needs (the
# deploy trace, and channels once empty), and rholang-cli-mimalloc.patch
# gives it a faster allocator.  It is built with link-time optimization, for
# about 20% more speed with the allocator.  RHOLANG_CLI names a rholang-cli
# built elsewhere (without the patches, it runs on one thread, and its memory
# grows by about 20 GB an hour of searching).
#
# A program runs until it has nothing left to do, without a phlo limit, so
# pc-xp.rho runs without pausing.  The interpreter runs on THREADS threads,
# by default 1, leaving the other cores free; with 2, two workers of
# pc-xp-parallel.rho search in parallel (upToIdx 20: 55 s on 1 thread, 43 s
# on 2, on 2 cores).  NICE (default 10) sets its priority, 19 the lowest.

set -eu
here=$(cd "$(dirname "$0")" && pwd)
src=${F1R3NODE_SRC:-$HOME/.cache/f1r3node-rust}
cli=${RHOLANG_CLI:-$src/target/release/rholang-cli}
commit=21c50a9dd3d513a8db2e834e8fc41d026a03787f
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM

if [ -z "${RHOLANG_CLI:-}" ]; then
  if [ ! -d "$src" ]; then
    git init -q "$src"
    git -C "$src" fetch -q --depth 1 https://github.com/F1R3FLY-io/f1r3node-rust.git $commit
    git -C "$src" checkout -q FETCH_HEAD
  fi
  if ! grep -q RHOLANG_THREADS "$src/rholang/src/rholang_cli.rs"; then
    git -C "$src" apply "$here/rholang-cli-threads.patch"
    rm -f "$cli"
  fi
  if ! grep -q RSPACE_STANDALONE "$src/rspace++/src/rspace/hot_store.rs"; then
    git -C "$src" apply "$here/rspace-standalone.patch"
    rm -f "$cli"
  fi
  if ! grep -q mimalloc "$src/rholang/src/rholang_cli.rs"; then
    git -C "$src" apply "$here/rholang-cli-mimalloc.patch"
    rm -f "$cli"
  fi
  if [ ! -x "$cli" ]; then
    echo "building rholang-cli in $src, once, which takes a while"
    (cd "$src" && PROTOC=${PROTOC:-$(command -v protoc)} \
       CARGO_PROFILE_RELEASE_LTO=fat CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1 \
       nice -n 19 cargo build --release -p rholang --bin rholang-cli)
  fi
fi

# pc-xp.rho reads the corpus selected by its reverseArguments parameter, up
# to its upToIdx: run only those assertions first.
[ $# -eq 0 ] && set -- "$here/pc-xp.rho"
if [ $# -eq 1 ] && grep -q '^ *upToIdx = ' "$1"; then
  case $(grep -o 'reverseArguments = [a-z]*' "$1") in
    *true)  corpus=propositional-calculus-reversed-arguments ;;
    *false) corpus=propositional-calculus ;;
  esac
  [ -f "$here/$corpus.rho" ] || python3 "$here/metta-corpus-to-rho.py" "$here/$corpus.metta"
  upto=$(sed -n 's/^ *upToIdx = \([0-9]*\);.*/\1/p' "$1")
  grep '^@(' "$here/$corpus.rho" | head -n "$upto" | sed 's/ |$//; $!s/$/ |/' > "$work/$corpus.rho"
  # No phlo limit to stay within: no pausing (pc-xp.rho).
  sed 's/^\( *visitsPerDeploy = \)[0-9]*;/\11000000000000;/' "$1" > "$work/${1##*/}"
  set -- "$work/$corpus.rho" "$work/${1##*/}"
fi

# rholang-cli runs the files one after the other, each until it has nothing
# left to do, then prints its cost.  Print what the programs write to stdout
# (strings without their quotes) and their errors, with the time each took.
printf '%s\n' "$@" > "$work/files"
exec 3< "$work/files"
next() {
  IFS= read -r program <&3 || return 0
  echo "running ${program##*/}"
  start=$(date +%s)
}
next
RSPACE_STANDALONE=1 RHOLANG_THREADS=${THREADS:-1} nice -n "${NICE:-10}" "$cli" --quiet --data-dir "$work/data" --map-size 17179869184 "$@" 2>&1 |
while IFS= read -r line; do
  case $line in
    'This is taking a long time.'*) ;;
    'Estimated deploy cost: '*)
      echo "done in $(( $(date +%s) - start )) s"; next ;;
    '"'*'"') line=${line#'"'}; printf '%s\n' "${line%'"'}" ;;
    *) printf '%s\n' "$line" ;;
  esac
done

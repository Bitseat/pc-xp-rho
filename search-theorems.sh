#!/bin/sh
# Search the proof of each theorem of the corpus in a run of its own, with
# run-local.sh, several runs at a time, and record how each went.
#
#   ./search-theorems.sh                  all the theorems before upToIdx
#   ./search-theorems.sh SHARD SHARDS     those whose index is SHARD modulo
#                                         SHARDS, for one of SHARDS machines
#
# A run searching theorem I reads the corpus up to I, adds the assertions
# before I to the knowledge bases without searching their proofs (fromIdx),
# then searches I, so it finds the proof a run of the whole corpus finds.
#
# Settings, from the environment:
#   PROGRAM   the program, by default pc-xp-parallel.rho
#   UP_TO     search the theorems before this index, by default its upToIdx
#   WORKERS   its workers, and threads of each run, by default 1: the
#             search is then depth first and finds the same proofs as PeTTa
#   PARALLEL  runs at a time, by default the number of cores / WORKERS
#   DEADLINE  time (seconds since 1970) when to stop the runs, by default none
#   MIN_FREE  MB of memory to keep free, by default 1500: a search uses more
#             memory the longer it runs, so when less is left, the largest
#             search is stopped, recorded as out of memory
#   OUT       where to write I.log, the output of the run of theorem I, and
#             I.tsv: index, label, outcome, seconds and proof found
#
# The theorems with the highest index, usually the slowest, are run first.

set -eu
here=$(cd "$(dirname "$0")" && pwd)
program=$(realpath "${PROGRAM:-$here/pc-xp-parallel.rho}")
case $(grep -o 'reverseArguments = [a-z]*' "$program") in
  *true)  corpus=propositional-calculus-reversed-arguments ;;
  *false) corpus=propositional-calculus ;;
esac
workers=${WORKERS:-1}
out=${OUT:-$here/results}
export here program corpus workers out
mkdir -p "$out"

if [ "${1:-}" = --one ]; then
  idx=$2
  entry=$(grep "^@(\"$corpus\", $idx)!" "$here/$corpus.rho")
  label=$(printf '%s' "$entry" | sed 's/^@([^)]*)!(("MkTheorem", "\([^"]*\)".*/\1/')
  limit=
  if [ "${DEADLINE:-0}" -gt 0 ]; then
    limit=$(( DEADLINE - $(date +%s) ))
    if [ "$limit" -lt 60 ]; then
      printf '%s\t%s\t%s\t%s\t%s\n' "$idx" "$label" "not run (time limit)" 0 "" > "$out/$idx.tsv"
      exit 0
    fi
  fi
  rm -f "$out/$idx.oom"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  sed -e "s/^\( *upToIdx = \)[0-9]*;/\1$((idx + 1));/" \
      -e "s/^\( *fromIdx = \)[0-9]*;/\1$idx;/" \
      -e "s/^\( *workers = \)[0-9]*;/\1$workers;/" \
      -e 's/^\( *logLevel = \)"[a-z]*";/\1"info";/' \
      "$program" > "$tmp/theorem-$idx.rho"
  start=$(date +%s)
  status=0
  THREADS=$workers ${limit:+timeout "$limit"} "$here/run-local.sh" "$tmp/theorem-$idx.rho" \
    > "$out/$idx.log" 2>&1 || status=$?
  seconds=$(( $(date +%s) - start ))
  proof=$(sed -n 's/^\[INFO\] Found proof: //p' "$out/$idx.log" | head -n 1)
  if [ -n "$proof" ]; then outcome=found
  elif [ -e "$out/$idx.oom" ]; then outcome="not finished (out of memory)"
  elif [ $status -eq 124 ]; then outcome="not finished (time limit)"
  elif grep -q '^\[INFO\] No proof found' "$out/$idx.log"; then outcome="no proof"
  else outcome="error (exit $status)"
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$idx" "$label" "$outcome" "$seconds" "$proof" > "$out/$idx.tsv"
  echo "$idx $label: $outcome in $seconds s"
  exit 0
fi

shard=${1:-0}
shards=${2:-1}
upto=${UP_TO:-$(sed -n 's/^ *upToIdx = \([0-9]*\);.*/\1/p' "$program")}
# Memory guard: stop the largest search when the memory left is low.  Its
# command names the file theorem-I.rho.
(while sleep 15; do
   free=$(awk '/MemAvailable/ { print int($2 / 1024) }' /proc/meminfo)
   if [ "$free" -lt "${MIN_FREE:-1500}" ]; then
     ps -C rholang-cli -o pid=,args= --sort=-rss | head -n 1 | {
       read -r pid args || exit 0
       idx=$(printf '%s' "$args" | sed -n 's/.*theorem-\([0-9]*\)\.rho.*/\1/p')
       [ -n "$idx" ] && touch "$out/$idx.oom"
       echo "memory low ($free MB free): stopping the search of theorem $idx"
       kill "$pid"
     } || true
   fi
 done) &
guard=$!
trap 'kill $guard 2>/dev/null' EXIT

# The corpus publishes assertion I on line I + 1; the search starts at 2.
grep '^@(' "$here/$corpus.rho" | head -n "$upto" |
  awk -v s="$shard" -v n="$shards" 'NR > 2 && /"MkTheorem"/ && (NR - 1) % n == s { print NR - 1 }' |
  sort -rn |
  xargs -r -P "${PARALLEL:-$(( $(nproc) / workers > 0 ? $(nproc) / workers : 1 ))}" -I{} "$0" --one {}

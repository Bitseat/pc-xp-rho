#!/bin/sh
# Summarize the outcomes search-theorems.sh recorded in DIR (default
# results): write DIR/summary.tsv, all of them in index order, and print a
# Markdown report.
#
#   ./report.sh [DIR]

set -eu
dir=${1:-results}
{ printf 'index\tlabel\toutcome\tseconds\tproof\n'
  cat "$dir"/[0-9]*.tsv | sort -n; } > "$dir/summary.tsv"

awk -F '\t' '
  NR == 1 { next }
  { n++; count[$3]++; total += $4; if ($4 > slowest) { slowest = $4; which = $2 }
    rows = rows sprintf("| %s | %s | %s | %s | `%s` |\n", $1, $2, $3, $4, $5) }
  END {
    print "## pc-xp: proof search of " n " theorems\n"
    for (o in count) print "- " o ": " count[o]
    printf "- search time, all theorems added up: %d h %d min\n", total / 3600, total % 3600 / 60
    print "- slowest: " which ", " slowest " s\n"
    print "| index | theorem | outcome | seconds | proof found |"
    print "|---|---|---|---|---|"
    printf "%s", rows
  }' "$dir/summary.tsv"

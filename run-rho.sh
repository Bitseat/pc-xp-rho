#!/bin/sh
# Run f1r3lang programs on a throwaway F1R3FLY node and print their output.
#
#   ./run-rho.sh                 run pc-xp.rho, after the corpus it reads
#   ./run-rho.sh P.rho           the same for P.rho, a variant of pc-xp.rho
#                                such as pc-xp-parallel.rho
#   ./run-rho.sh A.rho B.rho     deploy A.rho, wait until it has run, then B.rho
#
# Requires docker; the first run pulls the node image, IMAGE or else
# f1r3flyindustries/f1r3fly-rust:latest (about 110 MB), built from
# github.com/F1R3FLY-io/f1r3node-rust.  The node is a standalone validator
# with the development key of its standalone setup.  It publishes no ports
# and is removed when the script ends, also on Ctrl-C.  PHLO sets the phlo
# limit of each deploy, by default 10^15, enough for hours of computation.
#
# A program can continue in another deploy, for instance to stay within the
# phlo limit: printing "run-rho: paused", it has this script deploy
# @"run-rho:resume"!(Nil).

set -eu
here=$(cd "$(dirname "$0")" && pwd)
image=${IMAGE:-f1r3flyindustries/f1r3fly-rust:latest}
node=run-rho
key=5f668a7ee96d944a4494cc947e4005e172d7ab3461ee5538f1f2a45a835e9657
phlo=${PHLO:-1000000000000000}
config=$(mktemp -d)
trap 'docker rm -f $node >/dev/null 2>&1; rm -rf "$config"' EXIT
trap 'exit 130' INT TERM

# pc-xp.rho reads the corpus selected by its reverseArguments parameter, up
# to its upToIdx: deploy only those assertions, the whole corpus taking
# about 100 s to load.
[ $# -eq 0 ] && set -- "$here/pc-xp.rho"
if [ $# -eq 1 ] && grep -q '^ *upToIdx = ' "$1"; then
  case $(grep -o 'reverseArguments = [a-z]*' "$1") in
    *true)  corpus=propositional-calculus-reversed-arguments ;;
    *false) corpus=propositional-calculus ;;
  esac
  [ -f "$here/$corpus.rho" ] || python3 "$here/metta-corpus-to-rho.py" "$here/$corpus.metta"
  upto=$(sed -n 's/^ *upToIdx = \([0-9]*\);.*/\1/p' "$1")
  grep '^@(' "$here/$corpus.rho" | head -n "$upto" | sed 's/ |$//; $!s/$/ |/' > "$config/$corpus.rho"
  set -- "$config/$corpus.rho" "$1"
fi

# Standalone configuration, from docker/ of f1r3node-rust, without the
# reports: a node in dev mode replays every finalized block for them, which
# would run every deploy twice.
cat > "$config/rnode.conf" <<EOF
standalone = true
dev-mode = true
protocol-server {
  network-id = "standalone-dev"
  allow-private-addresses = true
  no-upnp = true
}
casper {
  fault-tolerance-threshold = 0.0
  synchrony-constraint-threshold = 0.0
  casper-loop-interval = 5 seconds
  fork-choice-stale-threshold = 30 seconds
  fork-choice-check-if-stale-interval = 1 minutes
  max-number-of-parents = 100
  enable-mergeable-channel-gc = true
  enable-block-store-gc = true
  heartbeat {
    enabled = true
    check-interval = 5 seconds
    max-lfb-age = 10 seconds
  }
  genesis-ceremony {
    required-signatures = 0
    approve-interval = 1 seconds
    approve-duration = 1 seconds
    autogen-shard-size = 1
    ceremony-master-mode = true
  }
  genesis-block-data {
    number-of-active-validators = 1
    pos-multi-sig-quorum = 1
  }
}
metrics {
  prometheus = true
}
api-server {
  enable-reporting = false
}
EOF
echo 1111AtahZeefej4tvVR6ti9TJtv8yxLebT31SCEVDCKMNikBk5r3g,50000000000000000 > "$config/wallets.txt"
echo 04ffc016579a68050d655d55df4e09f04605164543e257c8e6df10361e6068a5336588e9b355ea859c5ab4285a5ef0efdf62bc28b80320ce99e26bb1607b3ad93d 1000 > "$config/bonds.txt"

echo "starting node"
docker rm -f $node >/dev/null 2>&1 || true
docker run -d --name $node --user root \
  -v "$config/rnode.conf:/var/lib/rnode/rnode.conf:ro" \
  -v "$config/wallets.txt:/var/lib/rnode/genesis/wallets.txt:ro" \
  -v "$config/bonds.txt:/var/lib/rnode/genesis/bonds.txt:ro" \
  "$image" --log-sink=stdout run -s --host=localhost --validator-private-key=$key \
  --allow-private-addresses >/dev/null

# Follow the node's log through a FIFO, read line by line on descriptor 3.
mkfifo "$config/log"
docker logs -f $node > "$config/log" 2>&1 &
exec 3< "$config/log"

# Read the log up to a line matching the pattern $1, printing on the way what
# the programs write to stdout (strings without the quotes the node adds) and
# the errors of their deploys, but not the node's own log.
follow() {
  while IFS= read -r line <&3; do
    case $line in
      $1) return ;;
      *'"message":"Deploy ('*') errors: '*)
        line=${line#*') errors: '}; printf 'error: %s\n' "${line%%'","'*}" ;;
      '{"timestamp"'*) ;;
      '"run-rho: paused"') paused=true ;;
      '"'*'"') line=${line#'"'}; printf '%s\n' "${line%'"'}" ;;
      *) printf '%s\n' "$line" ;;
    esac
  done
  echo "the node stopped:" >&2; docker logs $node 2>&1 | tail -5 >&2; exit 1
}

# Deploy a file and follow the log until the program has run, when the block
# running the deploy is finalized.
deploy() {
  docker cp -q "$1" $node:/tmp/program.rho
  # A deploy expires 50 blocks after its valid-after block: take the latest.
  tries=0
  until result=$(docker exec $node /opt/docker/bin/node --profile=docker deploy \
      "$phlo" 1 "$(docker logs $node 2>&1 | grep -o 'Creating block #[0-9]*' |
                   tail -1 | grep -o '[0-9]*$' || echo 0)" \
      $key /tmp/key.txt /tmp/program.rho root 2>&1) &&
      echo "$result" | grep -q Success; do
    tries=$((tries + 1))
    if echo "$result" | grep -q 'Parsing error' || [ $tries -ge 30 ]; then
      echo "$result" | grep -v '^priv_key' >&2; exit 1
    fi
    sleep 2
  done
  id=$(echo "$result" | sed -n 's/^DeployId is: //p')
  # Make the block now rather than at the next heartbeat of the node.
  docker exec $node /opt/docker/bin/node --profile=docker propose >/dev/null 2>&1 &
  paused=false
  follow "*\"event\":\"finalized_inclusion\",\"deploy_sig\":\"$id\"*"
}

follow '*Engine initialization completed*'
docker exec $node sh -c "echo $key > /tmp/key.txt"
echo '@"run-rho:resume"!(Nil)' > "$config/resume.rho"

for program; do
  echo "deploying ${program##*/}"
  start=$(date +%s)
  deploys=1
  deploy "$program"
  while $paused; do deploy "$config/resume.rho"; deploys=$((deploys + 1)); done
  if [ $deploys -eq 1 ]; then echo "done in $(( $(date +%s) - start )) s"
  else echo "done in $(( $(date +%s) - start )) s, in $deploys deploys"; fi
done

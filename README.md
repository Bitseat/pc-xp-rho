# pc-xp in f1r3lang

A translation of
[pc-xp.metta](https://github.com/trueagi-io/chaining/tree/main/experimental/metamath)
to [f1r3lang](https://f1r3lang.ai/), F1R3FLY's Rholang. pc-xp rediscovers the
proofs of the propositional calculus theorems of Metamath's set.mm by
backward chaining, each theorem searched with the axioms and the statements of
the theorems before it.

- `pc-xp.rho`: a direct translation of pc-xp.metta.
- `pc-xp-parallel.rho`: an optimized version whose workers search
  concurrently. With one worker it finds the same proofs as PeTTa.
- `propositional-calculus*.rho`: the corpus, generated from the `.metta`
  files by `metta-corpus-to-rho.py`. Each assertion comes with its
  matchers: its conclusion compiled into Rholang patterns, as PeTTa compiles
  MeTTa into Prolog, so that `pc-xp-parallel.rho` matches a goal with it in
  one step of the interpreter instead of unifying them symbol by symbol,
  both ways when the goal has variables.

## Running

- `./run-local.sh pc-xp-parallel.rho` runs a program with `rholang-cli`, the
  interpreter of the F1R3FLY node, without a node. Its first run builds
  `rholang-cli`, which needs Rust and protoc, with three patches:
  `rholang-cli-threads.patch` lets it use more threads,
  `rspace-standalone.patch` stops it from recording what only a node needs
  (the deploy trace, and channels once empty), without which its memory
  grows by about 20 GB an hour of searching, and
  `rholang-cli-mimalloc.patch` gives it a faster allocator. It is built
  with link-time optimization.
- `./run-rho.sh pc-xp-parallel.rho` runs it on a throwaway F1R3FLY node in
  Docker.
- `./search-theorems.sh` searches each theorem in a run of its own, several at
  a time, and `./report.sh` summarizes the outcomes.
- On GitHub Actions, the **pc-xp** workflow (Actions tab, Run workflow)
  splits the theorems across 20 machines with 4 cores each, two searches at a
  time on each, as memory runs out before the cores. Its results are a
  table in the run's summary and the `pc-xp-results` artifact, which holds
  the output of every search.

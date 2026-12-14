- **The sweeps part runs on the build job's checked Stage1 (#2117).** `scripts/sweeps.sh` no longer
  rebuilds Stage1 from the seed in a gate part (about 12 minutes on the hosted runner): given
  `ALATYR_FULL_SHARED_BUILD`, it takes the binary `full.sh` installed, and refuses one whose sha256 is
  not the build job's, before the sweeps and again after them, so `progen` and the container matrix
  measure the checked binary too. Without it, local runs build from the seed as before.
  `scripts/sweeps.sh --self-test` plants a swapped, corrupted, foreign and clobbered binary.

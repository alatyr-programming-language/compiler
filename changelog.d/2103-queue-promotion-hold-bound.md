- The merge queue no longer stops while a seed promotion waits for the integrator: `--enqueue N=SHA
  --promotion "<one sentence>."` pre-states the reading of the seed delta, and a green promotion whose
  members all carry one lands in the pass that gates it; any other hold is dropped after
  `ALATYR_QUEUE_PROMOTION_HOLD` (2 h), its members leaving the queue labelled `reseed-owed`, and the
  other queued PRs go on (#2103).

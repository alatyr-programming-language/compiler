- **`scripts/metrics.sh` reports each criterion of the landing-loop epic (#2070).** The hosted gate time
  line now gives the median of the last ten runs. New lines report gate runs per landing, the
  first-parent "baselines follow" commits of the window, and the open `reseed-owed` items aged from
  the time each was labelled. The pre-gate wall time and the queue wait have lines that say `n/a` and
  point to #2078, which records them.

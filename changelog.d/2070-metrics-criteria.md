- **`scripts/metrics.sh` reports each criterion of the landing-loop epic (#2070).** The hosted gate time
  line now gives the median of the last ten runs. New lines report gate runs per landing, the
  first-parent "baselines follow" commits of the window, the open `reseed-owed` items aged from the
  time each was labelled (`n/a`, never 0, when gh cannot say), and the queue wait: per merged PR, from
  its last trusted `queue-head:` enqueue comment to the merge, with the median, the longest and the PRs
  over 4 h. The pre-gate wall time says `n/a` and points to #2078, which records it.

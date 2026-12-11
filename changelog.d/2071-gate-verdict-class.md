- **A red gate names its cause class (#2071).** Every verdict of the parallel gate but GREEN is now
  followed by `*** FULL GATE CLASS: <class> ***`, one of `infra`, `pr`, `baseline`, `oracle-owed` and
  `reseed-owed`, so a run says whether the PR needs a fix, the integrator owes a step, or the runner
  broke. The x86 legacy ratchet is a stage of its own, `x86-legacy`, rather than a red `ir-verifier`;
  a red before the first stage names the check that failed and its exit code
  (`before-parts[strict-forms rc=1]`); every stage prints its wall time; and `scripts/metrics.sh`
  counts the window's hosted gate runs by class, and its cancelled runs by whether a later run of the
  same branch replaced them.

- The merge queue no longer jams on a PR that changes `.github/workflows/**`, which its token cannot
  push: such a PR leaves the queue labelled `needs-hand-land` for the integrator to land by hand, and
  the other queued PRs are composed, gated and landed without it (#2115).

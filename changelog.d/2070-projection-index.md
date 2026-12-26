- Name resolution reads the list of a projection `(a, b) := m` once instead of once per lookup, so a package
  with long projections builds in much less time (#2070).

- **A store into a deeper place is a store (#1992, Grammar §3.3).** `h.hs[i].v[j] = v`, and any other place of
  two or more steps that no narrower rule read, was taken for a discarded value: the store and every statement
  after it in the block were dropped without a diagnostic. The store is now made and the block runs on.

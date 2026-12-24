- On x86_64 a struct payload bound by a `match` arm of a non-generic enum is now a copy (Memory §5.9): an
  arm that assigns a new value to the matched variable no longer changes the payload it bound (#2288).
  PATCH.

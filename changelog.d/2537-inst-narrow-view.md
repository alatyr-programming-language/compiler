- On x86_64 a generic that takes or returns a view of elements narrower than a word (`vec::as_slice(u8, …)`) is
  built from the shared IR when its callers are, and so are those callers (#2537).

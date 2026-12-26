- **`expect`, `unwrap` and `unwrap_or` answer a one-field struct on x86_64** (#2315, Control Flow §3).
  `h := r.expect("…")` over a `Result` or an `Option` of a struct with one field read back 0. A handle from
  `allocate(…)` is such a struct.

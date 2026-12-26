## #1397 — two calls to a generic fn returning `Option(T)` compared directly. By Stdlib appendix §2.6 the
## first comparison is false and the second true. The legacy x86_64 routing types a generic call's result
## only for a `-> T` return and stops at the comparison's source line; the shared IR compares the two
## values (#1992).

wrap := fn(T : type, v : T) -> Option(T) { Option.Some(v) }

main := fn() -> u64 {
  if wrap(u64, 1) == wrap(u64, 2) { return 12 }
  if not (wrap(u64, 1) == wrap(u64, 1)) { return 13 }
  42
}
## expect: run 42

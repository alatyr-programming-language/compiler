## Types §6.2 — a discriminant pin may use all 64 bits, and an unpinned variant continues from it: `Mid`
## is 2^63, one past i64's maximum, and `Top` is 2^64-1, all ones. Each arm must be reached by its own
## variant: 20 + 21 + 1 = 42.
E := @repr(u64) enum { Low = 9223372036854775807, Mid, Top = 18446744073709551615 }

pick := fn(e : E) -> u64 {
  match e {
    E.Low => { return 1 }
    E.Mid => { return 20 }
    E.Top => { return 21 }
  }
}

main := fn() -> u64 {
  l : E = E.Low
  m : E = E.Mid
  pick(l) + pick(m) + pick(E.Top)
}
## expect: run 42

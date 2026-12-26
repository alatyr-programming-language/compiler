## Types §7 / I11 — a `str` field of a by-value struct-returning call is a valid two-word view, used here
## directly as a `str_eq` operand. The shared IR builds it on x86_64 (#1992). The legacy emitters have no
## path for this live view expression and refuse it, where they once compared against an empty string.
P := struct { name : str }

mk := fn() -> P {
  return P(name = "abc")
}

main := fn() -> u64 {
  if str_eq(mk().name, "abc") { return 42 }
  return 0
}
## expect(x86_64): run 42

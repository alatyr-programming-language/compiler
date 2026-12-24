## e2e — two break exits carrying locals of the same inferred integer type remain accepted.
## `x` and `y` are `i64` (Types §9.1), so the loop is one, and its value converts to `u64` explicitly (§4.2).
main := fn() -> u64 {
  x := 10
  y := 20
  z := loop {
    if true { break x }
    break y
  }
  return u64(z)
}
## expect: accept

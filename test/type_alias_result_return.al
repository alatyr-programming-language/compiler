## One-hop generic enum alias keeps both its return identity and its payload layout.
E := enum { Bad }
R := Result(u64, E)

f := fn(x : u64) -> R { R.Ok(x + 1) }

## #1839 — a literal through an alias of an instance binds its fields by name (`b` read 9 for 5).
Pair(T) := struct { b : T, a : T }
Two := Pair(u64)

main := fn() -> u64 {
  t := Two(a = 9, b = 5)
  if t.b != 5 { return 8 }
  match f(41) {
    Ok(v) => { return 100 + v }
    Err(_) => { return 7 }
  }
}

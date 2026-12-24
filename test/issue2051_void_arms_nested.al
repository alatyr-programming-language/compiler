## #2051 / Control Flow §5.1 — a `match` with a payload literal whose arms call functions without a result, as a
## statement of a nested block. Nothing reads its value, so it is no aggregate used inside the function.
## wasm refuses such arms with or without a literal: the module does not validate.
## expect: run 42
mut G : u64 = 0
set := fn(v : u64) { G = v }
f := fn(o : Option(u64), c : bool) {
  if c {
    match o { Some(1) => set(1); _ => set(5) }
    G = G + 0
  }
}
main := fn() -> u64 {
  mut e : u64 = 0
  f(Option(u64).Some(1), true)
  if G != 1 { e += 1 }
  f(Option(u64).Some(2), true)
  if G != 5 { e += 1 }
  f(Option(u64).Some(1), false)
  if G != 5 { e += 1 }
  42 + e
}

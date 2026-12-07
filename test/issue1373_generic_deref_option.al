## #1373 / Comptime §3.2, Memory §4.3: `get(Option(u64), ptr(e))` returns the whole pointee, `Some(42)`.
## x86_64 once lost the payload and answered 10 (`Some(0)`).
get := fn(T : type, p : ptr(T)) -> T { deref(p) }
main := fn() -> u64 {
  e := Option(u64).Some(42)
  x := get(Option(u64), ptr(e))
  match x { Option::Some(v) => { if v == 0 { return 10 } v } Option::None => { 8 } }
}
## expect(x86_64): run 42

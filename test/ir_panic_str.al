## #2240: `panic(msg)` of a runtime `str` writes the message and exits 1 (Stdlib appendix §1.1).
at := fn(h : Option(u64), msg : str) -> u64 {
  match h { Some(x) => { x }; None => { panic(msg) } }
}
main := fn() -> u64 { at(Option(u64).None, "no value here") }
## expect: run 1

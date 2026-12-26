## A `str` final field of a deeper chain, assigned whole and read back (`o.mid.name = "hello"`). The legacy
## x86_64 emitter refuses the store; the shared IR moves the view's two words (#1992).
Mid := struct { name : str, x : i64 }
Outer := struct { mid : Mid, tag : i64 }
main := fn() -> u64 {
  mut o : Outer = Outer(mid = Mid(name = "xx", x = 0), tag = 7)
  o.mid.name = "hello"
  return u64(o.mid.name.len() + 37)
}
## expect: run 42

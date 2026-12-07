## #1351 / Modules §4: `m::S` names a type through a module `m` that does not exist, so the program is
## ill-formed and `check` refuses it, located. It was once accepted and ran to a wrong value.
V := enum {
  Null,
  Arr(m::S),
}

walk := fn(v : V) -> u64 {
  match v {
    V.Null => {
      1
    }
    V.Arr(xs) => {
      xs.a + xs.b + xs.c + xs.d
    }
  }
}

main := fn() -> u64 {
  walk(V.Arr(m::S(a = 3, b = 4, c = 5, d = 30)))
}
## expect: reject "path head names no struct"

## #2229 (Overview §6): an enum variant whose payload is an INSTANCE of a generic enum is as wide as
## the instance, its type arguments counted. `D` is four words: its own tag, the tag of `Result`,
## the tag of `Er` and the number. The payload was counted as if `Er` were one word, so a returned
## `D` lost its last word and the number was read as 0 (12 for 42).
## expect: run 42
Er := enum { A, B(u64) }
D := enum { Z, Y(Result(u64, Er)) }
rk := fn(x : u64) -> D { D.Y(Result(u64, Er).Err(Er.B(x))) }
main := fn() -> u64 {
  s := rk(30)
  match s {
    Z => { return 5 }
    Y(r) => { match r { Result::Ok(v) => { return 6 }; Result::Err(e) => { match e { A => { return 7 }; B(x) => { return x + 12 } } } } }
  }
}

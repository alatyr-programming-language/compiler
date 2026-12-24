one := fn() -> u64 {
  r := geo::os::mk(10)
  match r { A => { return 1 }; B(x) => { return x + 2 }; _ => { return 3 } }
}
two := fn() -> u64 {
  s := geo::os::rk(30)
  match s { Result::Ok(v) => { return v }; Result::Err(e) => { return 5 } }
}
main := fn() -> u64 { one() + two() }
## Compiled alone (the corpus walk), this file names a module `geo` it does not have.
## expect: reject

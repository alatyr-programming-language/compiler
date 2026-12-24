## expect: run 42
## #1657 control: the same instance under another spelling initializes the binding: an alias of the
## argument and a blank inside the parentheses; and a local of the same instance.

F := brand(u64)
Word := u64
mk := fn() -> Option(F) { return Option(F).Some(F(10)) }
mw := fn() -> Option(u64) { return Option(u64).Some(22) }
val := fn(o : Option(F)) -> u64 {
  match o {
    Some(f) => { return u64(f) }
    None => { return 100 }
  }
}
main := fn() -> u64 {
  a : Option(F) = mk()
  c : Option( F ) = a
  b : Option(Word) = mw()
  mut r := val(a) + val(c)
  match b {
    Some(v) => { r = r + v }
    None => { return 3 }
  }
  r
}

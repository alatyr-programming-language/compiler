## expect: run 42
## #1657 control: the same instance under another spelling initializes the binding: an alias of the
## argument, a blank inside the parentheses, and `usize` / `isize`, which name `u64` / `i64` here (Types
## §7); and a local of the same instance.

F := brand(u64)
Word := u64
mk := fn() -> Option(F) { return Option(F).Some(F(10)) }
mw := fn() -> Option(u64) { return Option(u64).Some(22) }
mi := fn() -> Option(isize) { return Option(isize).Some(3) }
val := fn(o : Option(F)) -> u64 {
  match o {
    Some(f) => { return u64(f) }
    None => { return 100 }
  }
}
word := fn(o : Option(u64)) -> u64 {
  match o {
    Some(v) => { return v }
    None => { return 100 }
  }
}
main := fn() -> u64 {
  a : Option(F) = mk()
  c : Option( F ) = a
  b : Option(Word) = mw()
  r := val(a) + val(c) + word(b)
  u : Option(usize) = mw()
  match u {
    Some(v) => { if v != 22 { return 3 } }
    None => { return 4 }
  }
  i : Option(i64) = mi()
  match i {
    Some(v) => { if v != 3 { return 5 } }
    None => { return 6 }
  }
  r
}

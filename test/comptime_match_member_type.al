## #2374, Comptime §8.2 — `typeinfo(f.type)` in a comptime loop is the MEMBER's type. The kind tested was the
## enclosing instance's (`S` is a struct), so every member took the `Struct` arm; x86_64 refused the
## condition form.
In := struct { a : u64, b : u64 }
S := struct { a : u64, p : In, c : u8, d : i32, e : bool }
## A type alias is the type it names.
Id := u64
Al := In
Named := struct { i : Id, p : Al }
## The condition form's digits, a 0, then the statement form's digits.
kinds := fn(T : type, v : T) -> u64 {
  mut r : u64 = 0
  comptime for f in typeinfo(T).fields {
    comptime if (match typeinfo(f.type) { Struct(_) => true; _ => false }) { r = r * 10 + 1 } else { r = r * 10 + 2 }
  }
  r = r * 10
  comptime for f in typeinfo(T).fields {
    comptime match typeinfo(f.type) {
      Struct(_) => { r = r * 10 + 1 }
      Scalar(b, k) => {
        comptime match k {
          Uint => { r = r * 10 + 3 }
          Int => { r = r * 10 + 4 }
          _ => { r = r * 10 + 5 }
        }
      }
      _ => { r = r * 10 + 6 }
    }
  }
  r
}
main := fn() -> u64 {
  s := S(a = 1, p = In(a = 1, b = 2), c = 3, d = 4, e = true)
  if kinds(S, s) != 21222031345 { return 1 }
  n := Named(i = 1, p = In(a = 1, b = 2))
  if kinds(Named, n) != 21031 { return 2 }
  42
}
## expect: run 42

## A user generic `fn(T:type, b:ptr(Box(T))) -> T { deref(b).v }` returning a type-parameter field
## whose concrete type is an enum must deliver the full (disc, payload) pair — not `{0, 0}`.
## #1654: without the fix the lowerer sees the unsubstituted `T` (not an enum decl), classifies the
## field as scalar, and falls to the `$0` fallback.
## expect: run 42

Box := fn(T : type) -> type { struct { v : T, tag : u64 } }
bget := fn(T : type, b : ptr(Box(T))) -> T { deref(b).v }

E := enum { X, Y(u64) }

val := fn(e : E) -> u64 {
  match e {
    E.Y(k) => { k }
    E.X => { 1 }
  }
}

main := fn() -> u64 {
  be : Box(E) = Box(E)(v = E.Y(7), tag = 1)
  e := bget(E, ptr(be))
  if val(e) != 7 { return 103 }
  42
}

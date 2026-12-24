## `==` / `!=` over PAYLOAD-carrying enums must link and compute correctly (regression lock for the
## PRIMARY bug: a bare `==` on payload enum locals linked to an UNDEFINED `base__derive__eq__<E>`
## because the mono pre-pass couldn't infer an inferred enum local's type — `block_decl_type` only
## resolved struct-literal RHSs, not enum literals — so the derive instance was never collected; and
## the derive enum arm's implicit `eq(pa, pb)` recursion mis-inferred the payload type as the VARIABLE
## NAME `pa`, now routed through the bare `==` operator which resolves the type from the slot).

##
## #512: a variant whose payload is a STRUCT, and a struct nested in that struct, compared as two locals.
## The derived `eq` recurses into the payload (Comptime §5.5), so the mono worklist must collect `eq` for
## `P` and for `Q`; it missed them and the link failed on `base__derive__eq__P`. 1 to 4 name the failing
## comparison; the scalar controls answer 20 or 22 when they fail alone.

E := enum { A(u64), B(u64) }
Q := struct { a : u64, b : u64 }
P := struct { x : u64, y : u64 }
N := struct { x : u64, q : Q }
Ep := enum { A(P), B(u64) }
En := enum { A(N), B(u64) }

main := fn() -> u64 {
  o1 := Option.Some(20)
  o2 := Option.Some(20)
  a := E.A(1)
  b := E.B(1)
  p := Ep.A(P(x = 1, y = 2))
  p2 := Ep.A(P(x = 1, y = 2))
  p3 := Ep.A(P(x = 1, y = 3))
  if p != p2 { return 1 }
  if p == p3 { return 2 }
  n := En.A(N(x = 1, q = Q(a = 2, b = 3)))
  n2 := En.A(N(x = 1, q = Q(a = 2, b = 3)))
  n3 := En.A(N(x = 1, q = Q(a = 2, b = 4)))
  if n != n2 { return 3 }
  if n == n3 { return 4 }
  mut r : u64 = 0
  if o1 == o2 { r = r + 20 }   ## same variant + equal payload -> equal -> +20
  if a != b { r = r + 22 }     ## different variant -> not equal -> +22
  return r                     ## 42
}
## expect: run 42

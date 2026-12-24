## #2280 / Comptime §9.2 — of two declarations of one type under complementary `when` guards, the one whose
## guard is false is absent. Its layout, tags and fields are taken nowhere, whichever of the two comes first.
## Every program below is right on every target: only a mix of the two declarations gives another value.

## the pins differ
Pin1 := enum { A = 5, B = 6 } when target.arch != Arch.x86_64
Pin1 := enum { A = 1, B = 2 } when target.arch == Arch.x86_64
Pin2 := enum { A = 1, B = 2 } when target.arch == Arch.x86_64
Pin2 := enum { A = 5, B = 6 } when target.arch != Arch.x86_64

## the representation differs, and one pin fits only the active one
Rep1 := @repr(u8) enum { A = 1, B = 2 } when target.arch != Arch.x86_64
Rep1 := @repr(u16) enum { A = 1, B = 300 } when target.arch == Arch.x86_64
Rep2 := @repr(u16) enum { A = 1, B = 300 } when target.arch == Arch.x86_64
Rep2 := @repr(u8) enum { A = 1, B = 2 } when target.arch != Arch.x86_64

## the variant order differs
Pay1 := enum { P, Q(u64) } when target.arch != Arch.x86_64
Pay1 := enum { Q(u64), P } when target.arch == Arch.x86_64
Pay2 := enum { Q(u64), P } when target.arch == Arch.x86_64
Pay2 := enum { P, Q(u64) } when target.arch != Arch.x86_64

## the fields differ in order, width and number
Rec1 := struct { b : u8, a : u8 } when target.arch != Arch.x86_64
Rec1 := struct { a : u64, x : u64, b : u64 } when target.arch == Arch.x86_64
Rec2 := struct { a : u64, x : u64, b : u64 } when target.arch == Arch.x86_64
Rec2 := struct { b : u8, a : u8 } when target.arch != Arch.x86_64

## the fields are read through a pointer, and one declaration has a field the other has not
Ptr1 := struct { b : u64, a : u64 } when target.arch != Arch.x86_64
Ptr1 := struct { a : u64, b : u64 } when target.arch == Arch.x86_64
Ptr2 := struct { a : u64, b : u64 } when target.arch == Arch.x86_64
Ptr2 := struct { b : u64, a : u64 } when target.arch != Arch.x86_64
In := struct { c : u64, a : u64, d : u64 } when target.arch != Arch.x86_64
In := struct { a : u64, b : u64 } when target.arch == Arch.x86_64
Out := struct { z : u64, p : In }

words := fn(x86 : u64, other : u64) -> u64 when target.arch != Arch.x86_64 { other }
words := fn(x86 : u64, other : u64) -> u64 when target.arch == Arch.x86_64 { x86 }

pin1 := fn(x : Pin1) -> u64 { match x { Pin1::A => { 0 } Pin1::B => { 1 } } }
pin2 := fn(x : Pin2) -> u64 { match x { Pin2::A => { 0 } Pin2::B => { 1 } } }
rep1 := fn(x : Rep1) -> u64 { match x { Rep1::A => { 0 } Rep1::B => { 1 } } }
rep2 := fn(x : Rep2) -> u64 { match x { Rep2::A => { 0 } Rep2::B => { 1 } } }
pay1 := fn(x : Pay1) -> u64 { match x { Pay1::P => { 0 } Pay1::Q(v) => { v } } }
pay2 := fn(x : Pay2) -> u64 { match x { Pay2::P => { 0 } Pay2::Q(v) => { v } } }

ptr1 := fn(p : ptr(Ptr1)) -> u64 { deref(p).b * 10 + deref(p).a }
ptr2 := fn(p : ptr(Ptr2)) -> u64 { deref(p).b * 10 + deref(p).a }

main := fn() -> u64 {
  if pin1(Pin1.B) != 1 { return 1 }
  if pin2(Pin2.B) != 1 { return 2 }
  if rep1(Rep1.B) != 1 { return 3 }
  if rep2(Rep2.B) != 1 { return 4 }
  if pay1(Pay1.Q(9)) != 9 or pay1(Pay1.P) != 0 { return 5 }
  if pay2(Pay2.Q(9)) != 9 or pay2(Pay2.P) != 0 { return 6 }
  if size(Rec1) != words(24, 2) { return 7 }
  if size(Rec2) != words(24, 2) { return 8 }
  mut p1 := Ptr1(a = 2, b = 4)
  if ptr1(ptr(p1)) != 42 { return 9 }
  mut p2 := Ptr2(a = 2, b = 4)
  if ptr2(ptr(p2)) != 42 { return 10 }
  if size(Out) != words(24, 32) { return 11 }
  42
}
## expect: run 42

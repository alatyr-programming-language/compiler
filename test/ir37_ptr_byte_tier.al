## IR-37 (#1786): a BYTE-tier struct (a direct `[u8; N]` field puts it in the §6.1 byte layout,
## `lower_layout::layout_kind`) reached through a pointer, with narrow fields of both signednesses. The
## shared IR does not reach a FIELD of such a pointee: x86_64's legacy emitter reads and writes
## `deref(p).f` at the §6.1 offsets, but writes `p.f = v` at the word offset (#1790), so the legacy
## readers do not agree on one layout. `put` and `chk` are therefore left to their target's legacy
## emitter, through the `deref(p).f` form; the program must still answer the spec's value.
## #1998: the pointee read WHOLE, `t := deref(p)`, is built — a copy of its §6.1 image, which every
## legacy reader agrees on — and x86_64 selects `whole` and `wk` (`K`: scalar fields only, one narrower
## than a word, the other way into the BYTE tier) from the shared IR. `whole` reads its copy after
## `put` wrote through the pointer, so the copy is a value of its own.
S := struct { x : u8, buf : [u8; 3], y : u32, z : i16, w : i8 }
K := struct { kind : u8, start : usize, len : u32 }
put := fn(p : ptr(mut S)) {
  deref(p).y = 4000000000
  deref(p).z = -300
  deref(p).w = -7
}
chk := fn(p : ptr(S)) -> u64 {
  if deref(p).y != 4000000000 { return 1 }
  if deref(p).z != -300 { return 2 }
  if deref(p).w != -7 { return 3 }
  if deref(p).x != 1 { return 4 }
  0
}
whole := fn(p : ptr(mut S)) -> u64 {
  t := deref(p)
  put(p)
  if t.y != 5 or t.z != 6 or t.w != 7 { return 6 }
  if t.x != 1 or t.buf[0] != 2 or t.buf[1] != 3 or t.buf[2] != 4 { return 7 }
  u := deref(p)
  if u.y != 4000000000 or u.z != -300 or u.w != -7 or u.buf[2] != 4 { return 8 }
  0
}
wk := fn(p : ptr(K)) -> u64 {
  k := deref(p)
  if k.kind != 200 or k.start != 123456789012 or k.len != 3000000000 { return 9 }
  0
}
main := fn() -> u64 {
  mut s := S(x = 1, buf = [2, 3, 4], y = 5, z = 6, w = 7)
  rw := whole(ptr(mut s))
  if rw != 0 { return rw }
  r := chk(ptr(s))
  if r != 0 { return r }
  if s.buf[0] != 2 or s.buf[2] != 4 or s.y != 4000000000 { return 5 }
  k := K(kind = 200, start = 123456789012, len = 3000000000)
  rk := wk(ptr(k))
  if rk != 0 { return rk }
  42
}
## expect: run 42

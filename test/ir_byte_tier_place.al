## Epic #1992, #2000 — a struct with fields narrower than a word (the BYTE tier) reached by its place: an
## `in out` parameter, a pointer parameter, `ptr(x)` of a local or a parameter, and a `mut` module global.
## Types §6.1 puts every field at its own offset and width, so a store writes exactly the field's bytes and
## leaves its neighbours alone (#1790: the legacy emitter stores a word at the field's word index).
## Functions §2.1, §4.1: an `in out` argument is the caller's place; an `in` one is the caller's copy.
## expect: run 42
S := struct { x : u8, buf : [u8; 3], y : u32, z : i16, w : i8 }
E := struct { ns : usize, sns : usize, ek : u8, st : usize, eek : u8, r : bool, ms : usize, ip : bool }
G := struct { known : bool, at : usize }
mut GV : G = G(known = false, at = 0)
gset := fn(k : bool, at : usize) { GV.known = k; GV.at = at }
gget := fn(at : usize) -> bool { GV.known and GV.at == at }
put := fn(p : ptr(mut S), v : i16) { p.z = v; deref(p).w = -7; p.y = 4000000000; p.x = 9 }
adopt := fn(p : ptr(mut E), ts : usize) { deref(p).sns = ts; p.eek = 250; p.r = true; p.ip = true }
mod := fn(in out s : S, k : u32) { s.y = s.y + k; s.w = -1; s.x = s.x + 1 }
fwd := fn(in out s : S) { mod(s, 1); put(ptr(s), -2) }
taken := fn(e : E) -> usize { q : ptr(E) = ptr(e); deref(q).ms + usize(q.eek) }
main := fn() -> i32 {
  mut s := S(x = 1, buf = [2, 3, 4], y = 5, z = 6, w = 7)
  mod(s, 10)
  if s.x != 2 or s.y != 15 or s.z != 6 or s.w != -1 { return 1 }
  if s.buf[0] != 2 or s.buf[1] != 3 or s.buf[2] != 4 { return 2 }
  put(ptr(s), -300)
  if s.x != 9 or s.y != 4000000000 or s.z != -300 or s.w != -7 { return 3 }
  if s.buf[0] != 2 or s.buf[1] != 3 or s.buf[2] != 4 { return 4 }
  s = S(x = 3, buf = [5, 6, 7], y = 8, z = -9, w = -10)
  if s.x != 3 or s.y != 8 or s.z != -9 or s.w != -10 or s.buf[2] != 7 { return 5 }
  fwd(s)
  if s.x != 9 or s.y != 4000000000 or s.z != -2 or s.w != -7 or s.buf[1] != 6 { return 6 }
  mut e := E(ns = 0, sns = 0, ek = 0, st = 0, eek = 0, r = true, ms = 0, ip = true)
  e = E(ns = 1, sns = 2, ek = 3, st = 4, eek = 5, r = false, ms = 6, ip = false)
  if e.ns != 1 or e.sns != 2 or e.ek != 3 or e.st != 4 or e.eek != 5 or e.r or e.ms != 6 or e.ip { return 7 }
  if taken(e) != 11 { return 10 }
  adopt(ptr(e), 99)
  if e.ns != 1 or e.sns != 99 or e.ek != 3 or e.st != 4 or e.eek != 250 or not e.r or e.ms != 6 or not e.ip { return 8 }
  if gget(0) { return 9 }
  gset(true, 77)
  if not gget(77) or gget(78) { return 11 }
  gset(false, 77)
  if gget(77) { return 12 }
  42
}

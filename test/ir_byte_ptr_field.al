## #2237: a scalar field of a BYTE-tier struct (`lower_layout::layout_kind`), read through a pointer: by a
## pointer name, and through `deref` of a name and of a call. `S` holds a byte array, and `E` has the shape
## of the compiler's `SlotEntry`. The narrow fields of `S` share a word (Types §6.1), so a read at a word
## offset, or a word wide, answers another value. `ptr(s)` of such a local is not built, so `main` is
## legacy: it writes the image the IR readers read.
S := struct { a : u64, k : u8, f : bool, h : i16, w : i32, z : u64, t : [u8; 3], g : bool }
E := struct { ns : usize, nl : usize, off : usize, sns : usize, snl : usize, ek : u8, st : usize, eek : u8, r : bool, ms : usize, ml : usize, ps : usize, pl : usize, ip : bool }
rk := fn(p : ptr(S)) -> u8 { deref(p).k }
rf := fn(p : ptr(S)) -> bool { p.f }
rh := fn(p : ptr(S)) -> i16 { deref(p).h }
rw := fn(p : ptr(S)) -> i32 { p.w }
rz := fn(p : ptr(S)) -> u64 { deref(p).z }
rg := fn(p : ptr(S)) -> bool { deref(p).g }
same := fn(p : ptr(S)) -> ptr(S) { p }
rcall := fn(p : ptr(S)) -> u64 { deref(same(p)).z + u64(deref(same(p)).k) }
ek := fn(p : ptr(E)) -> u8 { deref(p).ek }
en := fn(p : ptr(E)) -> usize { p.pl }
ei := fn(p : ptr(E)) -> bool { deref(p).ip }
main := fn() -> u64 {
  s := S(a = 7, k = 200, f = true, h = -300, w = -5, z = 90, t = [1, 2, 3], g = false)
  if rk(ptr(s)) != 200 { return 1 }
  if not rf(ptr(s)) { return 2 }
  if rh(ptr(s)) != -300 { return 3 }
  if rw(ptr(s)) != -5 { return 4 }
  if rz(ptr(s)) != 90 { return 5 }
  if rg(ptr(s)) { return 6 }
  if rcall(ptr(s)) != 290 { return 7 }
  e := E(ns = 1, nl = 2, off = 3, sns = 4, snl = 5, ek = 6, st = 7, eek = 8, r = false, ms = 9, ml = 10, ps = 11, pl = 12, ip = true)
  if ek(ptr(e)) != 6 { return 8 }
  if en(ptr(e)) != 12 { return 9 }
  if not ei(ptr(e)) { return 10 }
  42
}
## expect: run 42

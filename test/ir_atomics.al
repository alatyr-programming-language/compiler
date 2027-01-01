## expect(x86_64): run 42
## The atomic operations, `fence` and `volatile::…` at each width the IR takes (Concurrency §2–§4; #1992).
mut CELL : u64 = 7
mut COUNT := 40

## Every operation returns the value it found, and leaves the bytes beside the location alone.
narrow := fn() -> u64 {
  mut w : u64 = 25769803775
  q := unchecked bitcast(ptr(mut u32), ptr(w))
  a := atomic::fetch_add(q, 3, Ordering.relaxed)
  b := atomic::fetch_sub(q, 4, Ordering.acq_rel)
  c := atomic::swap(q, 12, Ordering.seq_cst)
  d := atomic::fetch_xor(q, 6, Ordering.seq_cst)
  e := atomic::fetch_and(q, 3, Ordering.seq_cst)
  f := atomic::fetch_or(q, 8, Ordering.seq_cst)
  if a != 4294967295 or b != 2 or c != 4294967294 or d != 12 or e != 10 or f != 2 { return 1 }
  if atomic::load(q, Ordering.acquire) != 10 or w != 21474836490 { return 2 }
  0
}
signed := fn(p : ptr(mut i64)) -> i64 {
  atomic::store(p, -5, Ordering.release)
  old := atomic::fetch_sub(p, -2, Ordering.seq_cst)
  old * 10 + atomic::load(p, Ordering.seq_cst)
}
cas := fn(p : ptr(mut u64)) -> u64 {
  mut n : u64 = 0
  r := atomic::cas_strong(p, 7, 8, Ordering.seq_cst, Ordering.acquire)
  if r.1 { n = n + r.0 }
  s := atomic::cas_strong(p, 7, 9, Ordering.seq_cst, Ordering.relaxed)
  if not s.1 { n = n + s.0 }
  loop {
    cur := atomic::load(p, Ordering.relaxed)
    t := atomic::cas_weak(p, cur, cur + 1, Ordering.acq_rel, Ordering.relaxed)
    if t.1 { break }
  }
  n + deref(p)
}
cas_narrow := fn() -> u64 {
  mut w : u64 = 12884901897
  q := unchecked bitcast(ptr(mut u32), ptr(w))
  r := atomic::cas_strong(q, 9, 4294967290, Ordering.seq_cst, Ordering.acquire)
  if not r.1 or r.0 != 9 or w != 17179869178 { return 1 }
  0
}
device := fn(p : ptr(mut u64)) -> u64 {
  volatile::store(p, 20)
  fence(Ordering.seq_cst)
  volatile::load(p) + volatile::load(p)
}
## The unannotated `COUNT` is the native signed integer (Types §9.1).
counter := fn() -> i64 {
  p := ptr(COUNT)
  old := atomic::fetch_add(p, 1, Ordering.seq_cst)
  if old != 40 { return 0 }
  atomic::load(p, Ordering.seq_cst)
}
main := fn() -> i32 {
  if narrow() != 0 { return 1 }
  mut w : i64 = 0
  if signed(ptr(w)) != -53 { return 2 }
  if cas(ptr(CELL)) != 24 or CELL != 9 { return 3 }
  if cas_narrow() != 0 { return 4 }
  mut x : u64 = 0
  if device(ptr(x)) != 40 { return 5 }
  if counter() != 41 { return 6 }
  42
}

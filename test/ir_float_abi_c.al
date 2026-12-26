## expect: run 42
## #1992: an `@abi(c)` function takes and returns a float in the SSE registers (System V AMD64, FN-9), and so
## does its caller. The IR selector places no float there, so the definition and the call both stay with the
## legacy emitter: were one of them selected, `three` would leave its result in %rax for a caller that reads
## %xmm0. `Wide` lies in the caller's stack area, its float among its words.
Wide := struct { a : usize, b : f64, c : usize }

half := @abi(c) fn(x : f64) -> f64 { x / 2.0 }
three := @abi(c) fn(n : usize) -> f64 { if n == 0 { return 1.5 }; 3.0 }
count := @abi(c) fn(n : usize, x : f64) -> usize { if x > 2.0 { return n + 1 }; n }
wide := @abi(c) fn(w : Wide) -> usize { if w.b == 2.5 { return w.a + w.c }; 0 }

main := fn() -> usize {
  h := half(8.0)
  t := three(1)
  mut r : usize = 0
  if h == 4.0 { r = r + 10 }
  if t == 3.0 { r = r + 10 }
  if three(0) == 1.5 { r = r + 10 }
  r = r + count(4, 2.5)
  r = r + wide(Wide(a = 3, b = 2.5, c = 4))
  r
}

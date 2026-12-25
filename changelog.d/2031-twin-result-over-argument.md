- `w = f(w)` over a struct or enum wider than eight words no longer answers a wrong value on aarch64 and
  riscv64: the result is written beside `w` and copied to it after the call (#2031).

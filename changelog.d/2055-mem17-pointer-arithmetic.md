- **Pointer arithmetic is a byte offset of the pointer's own type (Memory §4.5, MEM-17; #2055).** The
  checker now types `p + n` and `p - n` on a `ptr(T)` as `ptr(T)`, keeping `p`'s pointee and
  permission. It used to type them as an integer. It refuses `n + p`, `p - q` and a signed offset `n`,
  each located with its own message: a distance is written `bitcast(usize, p) - bitcast(usize, q)`.
  `str_at` takes a `ptr(u8)` (Stdlib appendix §3.6, STD-14). The compiler's own sources follow both:
  span starts are `usize`, and scanner bases are pointers.

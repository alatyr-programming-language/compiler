- **Two compiler crashes on valid programs are fixed** (#2262). An unchecked constant shift that sets
  bit 63 (`unchecked shl(1, 63)`) builds on x86_64, and an enum discriminant pin may use all 64 bits,
  up to 2^64-1, on every backend (Types §6.2).
- **An enum discriminant its tag type cannot represent is refused with a location** (#2262, Types §8):
  the check reads the values, not the number of variants, so `@repr(u8) enum { A = 1, B = 300 }` is no
  longer accepted. An unpinned variant after a pin of 2^64-1 is refused too.

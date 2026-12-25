- **Codegen: an `@abi(c)` function reads every element of a narrow view** (#1992). On x86_64 a caller passed a
  view of a `[u16; N]`, `[i32; N]` or `[u32; N]` whose elements lay one word apart, so the callee summed 10 for
  42; the caller now comes from the shared IR, which lays them at their own size. A scalar passed as
  `in out` no longer crashes there.

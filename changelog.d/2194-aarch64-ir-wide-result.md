- **`alatyr aarch64-ir` returns an aggregate of more than eight words (#2194).** The caller passes the
  address of the result in `x8` (ABI appendix §4.4). A function with such a result, and every call of one,
  was refused.

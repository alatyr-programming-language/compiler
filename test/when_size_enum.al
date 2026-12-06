## #1813: a `when size(T)` guard over an enum type answers the enum's layout size. Before #1813 the
## guard read every enum as 0 bytes (`guard_type_bytes` through `standard_type_byte_size`), so
## `pick(E, 42)` was refused at check time while `size(E)` itself answered non-zero. Types §6.2: an enum
## is a tag (the smallest `uN` that tells the variants apart) followed by its payload, so its size is
## at least one byte; the guard below holds for every layout the spec allows. On the parent: `check`
## refused line 3; on #1813: runs to 42.
E := enum {
  A,
  B,
  C,
}

pick := fn(T : type, x : u64) -> u64 when size(T) >= 1 {
  x
}

main := fn() -> u64 {
  pick(E, 42)
}
## expect: run 42

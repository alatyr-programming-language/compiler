- **An enum whose payload is a view, `Option(Slice(u8))` or `Result(Slice(T), E)`, is built by the shared IR
  (#2358).** On x86_64 a success payload copied from a view parameter lost its length. `unchecked
  bitcast(str, v)` of a view of bytes is built too, and back.

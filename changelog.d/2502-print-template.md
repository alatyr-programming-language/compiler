- **`print` with a `{}` template is built by the shared IR** (#2502, Functions §7.1). On x86_64 the bytes after an
  escape are no longer lost: `print("a\tb{}\n", x)` printed `a<TAB>b{` and dropped the argument. A hole over `s.len`,
  `xs.len`, a tuple component or a value-`if` is rendered where it was refused, and `u64` arithmetic above the signed
  range prints as unsigned. A function the legacy emitter keeps for another reason still has the old expansion (#2501).

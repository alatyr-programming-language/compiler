- **`check` refuses an ambiguous short call to a variadic callee with an allocator parameter (FN-19,
  Functions §5.5, spec 1.15.0; #1980).** When a callee has one allocator parameter `a` and a trailing
  variadic parameter (§7), and a positional argument reaches `a`'s position, the written reading binds
  `a` and the elided reading gives the variadic one more argument: the call is ambiguous and ill-formed,
  a located Semantic diagnostic naming `a` and the variadic. `alloc::fmt::format("{}", 5)` used to pass
  `check` and fail at link with `undefined reference`; it is now refused at the call. PATCH.

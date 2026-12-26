- **On x86_64 `defer` runs at every exit of its scope** (#1992, Control Flow §9.3). A `defer` written after a
  `return` or a `?` was refused, and an action whose name a later local shadows read the later one. This
  holds for the functions the shared IR builds.

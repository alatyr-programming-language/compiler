- **A deferred action that has a value is refused** (#1530, Memory §5.8, SYN-10). `defer f()` over an `f`
  that returns a value, and a `defer { … }` block that ends in one, were accepted and the value dropped
  silently. Discard it explicitly: `defer { _ := f() }`.

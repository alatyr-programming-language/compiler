- **`size(Box(T))` and `align(Box(T))` in a generic answer for the instance's type** (#2396, Comptime §3.2). They took
  `T` for one machine word: `size(Box(T))` at a two-word struct was 16 for 24 on x86_64, without a diagnostic.
  Where `T` is given a nested tuple or an array, whose layout the compiler does not recover, such a query is refused.

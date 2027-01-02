- On x86_64 a generic that takes a `Slice(T)` reads its elements when `T` is a struct: `s[i]` read the wrong
  place (#2532, Types §7).
- On x86_64 a view local of any element can be pointed at another view: `q = q[1..3]` moved a view of pointers by
  one byte an element and skipped the bounds check (#2532, Types §7).

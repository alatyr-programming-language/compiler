- **A qualified call reaches the member of an overload set its arguments select** (#455, #568, #1745, Modules
  §3, Functions §1.4). `base::num::wrapping_add(i32(40), i32(2))` and `base::str::next(it)` over a `SplitIter`
  passed `check` and then failed at link on x86_64, because only the set's first member was emitted.

- A call elides its allocator parameter whenever FN-16's elided reading is the only viable one
  (Functions §5.5), not only when it is exactly one argument short: inside `alloc::with`, `dk()` and
  `g(35)` now bind the ambient allocator and take their defaults. A call whose written and elided
  readings are both viable and differ, such as `dk(ptr(mut other))`, is refused as ill-formed (FN-16)
  inside `alloc::with` too, where it used to be read as eliding the allocator (#1845). PATCH.

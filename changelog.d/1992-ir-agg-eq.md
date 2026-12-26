- **On x86_64 `==` and `!=` of two structs or two enums come from the shared IR** (#1992, Stdlib appendix §2.6):
  field by field, an enum by its variant and then that variant's payload, a `str` or slice by content. A type
  with its own `eq`, `==` or `!=`, or marked `@owning`, stays with the legacy emitter.

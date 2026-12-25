- **`print` renders a conversion, a parameter and an outer local in a template hole** (#2418, Functions §7.1). A hole
  holding `u64(x)`, a local bound to such a conversion, a parameter of a scalar type, a local of an outer block, a scalar
  field of a struct local or parameter (`f32` excepted), or an element of a parameter `[T; N]` of a narrow integer passed
  `check` and failed to link with an undefined `print_one__…`. A conversion to a brand over a number, which was refused,
  prints too. Where one name is bound twice in a function, the hole reads the binding it sees; if the two are stored
  differently it is refused. A local, a function's result or an array element of a brand over `str`, `char` or `bool`
  printed its word as a number and is now refused.

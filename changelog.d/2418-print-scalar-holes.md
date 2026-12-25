- **`print` renders a scalar whatever declares it** (#2418, Functions §7.1). A template hole holding a conversion
  (`print("{}", u64(x))`), a local bound to one, a parameter of a type such as `u8`, a local of an outer block,
  a field of such a type or an element of an array parameter passed `check` and failed to link with an undefined `print_one__…`. A conversion to a brand in the hole, which was
  refused, prints too.

- An integer constant expression with a negative operand of `/`, `%`, `&`, `|`, `^` or `~` now gives
  the signed run-time operator's answer whatever the context type (Comptime §1.1, CT-16): `a : u64 =
  (0 - 8) & 255` is 248 and `a : u64 = (0 - 7) / 2 + 10` is 7, where they trapped on every backend.
  PATCH.

- **On x86_64 a view local declared in a block no longer replaces the outer one of the same name** (#1992):
  with `v : Slice(u64) = s[1..4]` outside and another `v` in an `if`, reads after the `if` saw the inner one.

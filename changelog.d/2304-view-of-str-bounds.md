- **An index past the end of a `Slice(str)` traps on x86_64** (#2304, Types §6.4). `s := v[i]` with `i` at
  or past `v.len` read the two words behind the view and went on with them as a string. It now stops with
  the bounds trap, as an index into a slice of any other element type does.

## #2570 — a type passed to a name with both a `: type` and a value overload stays refused in a lambda's
## body: overload resolution may still pick the value one and read the type's name as a value (#1376).
## A control: main answers the same before #2570.
k := fn(T : type) -> u64 { size(T) }
k := fn(n : u64) -> u64 { n }
main := fn() -> u64 {
  f := fn(x : u64) -> u64 { k(str) }
  f(7)
}
## expect: reject "unbound name"

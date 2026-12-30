## #2584 / Functions §1.4, §5.2: a named call of an overload set means the member that has the names it writes,
## and members with the same names in the same order are told apart by the arguments' types, as in a positional
## call. The last member of the name was taken, so `area(side = 4)` was refused, and so was `pick`'s call.
area := fn(side : u64) -> u64 { side * side }
area := fn(w : u64, h : u64) -> u64 { w * h }
diff := fn(a : u64, b : u64) -> u64 { a - b }
diff := fn(a : bool, b : u64) -> u64 { 99 }
## the size of a type is a constant: a default of it may run at any time
wide := fn(a : usize = size(u64), b : u64) -> u64 { u64(a) + b }
same := fn(x : u64) -> u64 { x }
main := fn() -> u64 {
  x : u64 = 7
  ## a call beside a name that cannot change: any order gives the same
  y : u64 = 1
  area(side = 4) + area(h = 3, w = 4) + diff(b = 2, a = x) + diff(b = y, a = same(1)) + wide(b = same(1))
}
## expect: run 42

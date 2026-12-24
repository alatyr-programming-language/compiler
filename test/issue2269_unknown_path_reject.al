## #2269: a name nothing declares, behind a module path of two segments, is still refused as a type
## argument.
## expect: reject "invalid" "at line 5"
main := fn() -> i32 { 42 }
bad := fn(r : Result(u64, std::io::NoSuchError)) -> i32 { 1 }

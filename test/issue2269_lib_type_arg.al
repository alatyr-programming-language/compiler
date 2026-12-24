## #2269: a type argument written with a module path of two segments (`std::io::IoError`) names that
## module's type, in a parameter and in a result. The parent refused both signatures with a bare
## "invalid": the name was cut after the first `::`, so `io::IoError` was looked up.
##   * `opened`: a `Result` over a library enum;
##   * `code`: the same type as a parameter;
##   * `some`: an `Option` over a library struct.
## expect: run 42
opened := fn(fd : u64) -> Result(u64, std::io::IoError) {
  if fd == 0 { return Result(u64, std::io::IoError).Err(std::io::IoError.NotFound) }
  Result(u64, std::io::IoError).Ok(fd)
}
code := fn(r : Result(u64, std::io::IoError)) -> u64 {
  match r {
    Ok(f) => { 1 }
    Err(e) => {
      match e {
        NotFound => { 40 }
        _ => { 2 }
      }
    }
  }
}
some := fn(o : Option(std::time::Timespec)) -> i64 {
  match o { Some(t) => { t.nsec }; None => { 0 } }
}
main := fn() -> u64 {
  code(opened(0)) + u64(some(Option(std::time::Timespec).Some(std::time::Timespec(sec = 1, nsec = 2))))
}

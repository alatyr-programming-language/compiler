## #2269: a type argument written with a module path of two segments (`std::io::File`) names that
## module's type, in a parameter and in a result. The parent refused both signatures with a bare
## "invalid": the name was cut after the first `::`, so `io::File` was looked up.
##   * `opened`: a `Result` over two library types;
##   * `code`: the same type as a parameter;
##   * `some`: an `Option` over a library struct.
## expect: run 42
opened := fn(fd : i32) -> Result(std::io::File, std::io::IoError) {
  if fd < 0 { return Result(std::io::File, std::io::IoError).Err(std::io::IoError.NotFound) }
  Result(std::io::File, std::io::IoError).Ok(std::io::File(fd = fd))
}
code := fn(r : Result(std::io::File, std::io::IoError)) -> i32 {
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
some := fn(o : Option(std::io::File)) -> i32 {
  match o { Some(f) => { f.fd }; None => { 0 } }
}
main := fn() -> i32 {
  code(opened(0 - 1)) + some(Option(std::io::File).Some(std::io::File(fd = 2)))
}

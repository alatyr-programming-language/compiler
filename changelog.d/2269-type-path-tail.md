- **A library type spelled by its full path is accepted in a signature (#2269).**
  `-> Result(std::io::File, std::io::IoError)` was refused with a bare "invalid" unless both types were
  imported. A result spelled `alloc::strbuf::StrBuf` is now also known as the owning type it is, so a
  function that never releases it is refused, as through an import.

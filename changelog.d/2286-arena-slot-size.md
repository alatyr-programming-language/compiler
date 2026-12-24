- **`std::time` and `std::process` reserve the bytes they write** (#2286, Stdlib §5.1). Reading a clock
  asked its arena for 2 bytes and wrote 16, and waiting for a child asked for 1 and wrote 8, so near the
  end of an arena they overwrote what follows its buffer. A clock read that does not fit now answers the
  zero timespec, and a wait that does not fit answers -1.

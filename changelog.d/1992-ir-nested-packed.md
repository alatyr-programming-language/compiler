- **A `@packed` struct may hold a struct at any byte on x86_64 (#1992).** A child at an offset that is not a multiple of
  8 was refused with "an aggregate/str field in a @packed struct must be 8-aligned".

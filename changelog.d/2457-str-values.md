- On x86_64 a `match` whose arms are `str` values from different places (`0 => { "none" }; 1 => { APP.version }`)
  now builds; it was refused at the build before. The length of a constant struct's `str` field
  (`APP.version.len`) is that of the string instead of 0 (#2457, Control Flow §5, Comptime §1.1). PATCH.

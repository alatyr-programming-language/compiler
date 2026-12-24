- **A call through an alias that renames a function returns that function's struct** (#2156, Modules §4.1).
  With `mk2 := m::mk`, `v := mk2()` read a struct result as a scalar on x86_64 and gave wrong fields or a
  crash. The shared IR now follows the alias to the function its path names. An alias of the module's own
  function (`z := loc`) is followed too: `z(4).b` read 0, and `v := z(4)` did not link.

- **Codegen: a module global array can be an array argument** (#1660). An immutable one crashed on x86_64;
  it is now passed by a copy, as Functions §4.1 has it.

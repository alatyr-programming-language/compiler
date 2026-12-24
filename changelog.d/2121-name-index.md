- **The compiler builds itself faster** (#2121). `sema`, the IR builder and `alatyr ir` find a name's
  declarations through the name index instead of scanning every declaration of the program. The emitted
  code does not change.

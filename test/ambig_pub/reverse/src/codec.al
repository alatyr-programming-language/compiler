pub Error := enum {
  InvalidByte(u64),
  OutputTooSmall,
}
## expect: reject

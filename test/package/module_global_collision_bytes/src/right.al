VALUES : [u8; 4] = [10, 20, 30, 40]
pub pick := fn(i : usize) -> u8 { VALUES[i] }
## expect: reject

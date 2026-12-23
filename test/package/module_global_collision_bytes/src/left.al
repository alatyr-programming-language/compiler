VALUES : [u8; 4] = [1, 2, 3, 4]
pub pick := fn(i : usize) -> u8 { VALUES[i] }
## expect: reject

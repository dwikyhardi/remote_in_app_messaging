/// FNV-1a 32-bit hash. Gives the same number on every platform and in every
/// session.
int stableHash(String input) {
  var hash = 0x811C9DC5;
  for (final codeUnit in input.codeUnits) {
    hash = (hash ^ codeUnit) & 0xFFFFFFFF;
    // Times the FNV prime 0x01000193, in two parts: JavaScript rounds numbers
    // above 2^53, and the whole product can reach 2^57.
    hash = ((hash & 0xFF) * 0x1000000 + hash * 0x193) & 0xFFFFFFFF;
  }
  return hash;
}

/// Spreads [hash] over all 32 bits, with the last step of MurmurHash3.
///
/// The lowest bits of [stableHash] follow a pattern: whether it is even depends
/// only on how many characters have an odd code.
int spreadHash(int hash) {
  var h = hash;
  h = _multiply(h ^ (h >>> 16), 0x85EBCA6B);
  h = _multiply(h ^ (h >>> 13), 0xC2B2AE35);
  return h ^ (h >>> 16);
}

/// The low 32 bits of [a] times [b], in two parts for JavaScript too.
int _multiply(int a, int b) =>
    ((a & 0xFFFF) * b + (((a >>> 16) * b) & 0xFFFF) * 0x10000) & 0xFFFFFFFF;

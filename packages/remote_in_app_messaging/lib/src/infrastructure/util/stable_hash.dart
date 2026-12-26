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

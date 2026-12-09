/// A raster image's natural size in pixels, off its header: PNG (IHDR),
/// GIF (logical screen), JPEG (the first SOFn) and WebP (VP8, VP8L, VP8X).
/// Null for anything else or a header cut short.
(double, double)? rasterSize(List<int> b) {
  int be16(int o) => b[o] << 8 | b[o + 1];
  int le16(int o) => b[o] | b[o + 1] << 8;
  int le24(int o) => b[o] | b[o + 1] << 8 | b[o + 2] << 16;
  bool at(int o, List<int> sig) {
    if (b.length < o + sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (b[o + i] != sig[i]) return false;
    }
    return true;
  }

  try {
    if (at(0, [0x89, 0x50, 0x4E, 0x47]) && at(12, 'IHDR'.codeUnits)) {
      final w = be16(16) << 16 | be16(18), h = be16(20) << 16 | be16(22);
      return (w.toDouble(), h.toDouble());
    }
    if (at(0, 'GIF8'.codeUnits)) return (le16(6).toDouble(), le16(8).toDouble());
    if (at(0, [0xFF, 0xD8])) {
      var o = 2;
      while (o + 9 < b.length) {
        if (b[o] != 0xFF) return null;
        final m = b[o + 1];
        if (m == 0xFF) {
          o++;
          continue;
        }
        final len = be16(o + 2);
        if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) {
          return (be16(o + 7).toDouble(), be16(o + 5).toDouble());
        }
        o += 2 + len;
      }
      return null;
    }
    if (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) {
      if (at(12, 'VP8X'.codeUnits)) return ((le24(24) + 1).toDouble(), (le24(27) + 1).toDouble());
      if (at(12, 'VP8L'.codeUnits)) {
        final v = b[21] | b[22] << 8 | b[23] << 16 | b[24] << 24;
        return (((v & 0x3FFF) + 1).toDouble(), ((v >> 14 & 0x3FFF) + 1).toDouble());
      }
      if (at(12, 'VP8 '.codeUnits)) return ((le16(26) & 0x3FFF).toDouble(), (le16(28) & 0x3FFF).toDouble());
    }
  } on RangeError {
    return null;
  }
  return null;
}

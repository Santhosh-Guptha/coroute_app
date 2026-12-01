import 'dart:convert';
import 'dart:typed_data';

/// Pure-Dart ISO/IEC 18004 QR Code Version 1..6 Byte-mode matrix generator (ECC Level L).
///
/// Zero external package dependencies so invite cards and sheets can render real scannable
/// QR codes cleanly both offline and in pure Dart/widget tests.
class QrMatrix {
  final int size;
  final List<bool> _modules;

  const QrMatrix._(this.size, this._modules);

  bool at(int row, int col) {
    if (row < 0 || col < 0 || row >= size || col >= size) return false;
    return _modules[row * size + col];
  }

  /// Encodes [data] (UTF-8, up to ~106 bytes) into a scannable QR matrix.
  static QrMatrix encode(String data) {
    final bytes = utf8.encode(data.isEmpty ? 'coroute' : data);
    final spec = _pickVersion(bytes.length);
    final codewords = _buildCodewords(bytes, spec);
    final size = spec.version * 4 + 17;

    List<bool>? best;
    var bestPenalty = 1 << 30;
    for (var mask = 0; mask < 8; mask++) {
      final grid = _buildCandidate(size, spec.version, spec.alignPositions, codewords, mask);
      final p = _penalty(size, grid);
      if (p < bestPenalty) {
        bestPenalty = p;
        best = grid;
      }
    }
    return QrMatrix._(size, best ?? List<bool>.filled(size * size, false));
  }

  static _QrSpec _pickVersion(int byteLen) {
    for (final s in _specs) {
      if (byteLen + 2 <= s.dataCodewords) return s;
    }
    return _specs.last;
  }

  static Uint8List _buildCodewords(List<int> input, _QrSpec spec) {
    final bits = <int>[];
    void pushBits(int val, int len) {
      for (var i = len - 1; i >= 0; i--) {
        bits.add((val >> i) & 1);
      }
    }

    final maxBytes = spec.dataCodewords - 2;
    final payload = input.length > maxBytes ? input.sublist(0, maxBytes) : input;

    // Mode 0100 (Byte), 8-bit character count (Versions 1..9).
    pushBits(0x4, 4);
    pushBits(payload.length, 8);
    for (final b in payload) {
      pushBits(b, 8);
    }

    final totalDataBits = spec.dataCodewords * 8;
    final term = (totalDataBits - bits.length).clamp(0, 4);
    pushBits(0, term);
    while (bits.length % 8 != 0) {
      bits.add(0);
    }

    final data = Uint8List(spec.dataCodewords);
    var idx = 0;
    for (var i = 0; i < bits.length && idx < data.length; i += 8) {
      var v = 0;
      for (var j = 0; j < 8; j++) {
        v = (v << 1) | bits[i + j];
      }
      data[idx++] = v;
    }
    var padToggle = true;
    while (idx < data.length) {
      data[idx++] = padToggle ? 0xEC : 0x11;
      padToggle = !padToggle;
    }

    final ec = _reedSolomon(data, spec.ecCodewords);
    final all = Uint8List(data.length + ec.length);
    all.setRange(0, data.length, data);
    all.setRange(data.length, all.length, ec);
    return all;
  }

  static Uint8List _reedSolomon(Uint8List data, int ecLen) {
    final gen = _rsGenerator(ecLen);
    final res = Uint8List(ecLen);
    for (final b in data) {
      final factor = b ^ res[0];
      for (var i = 0; i < ecLen - 1; i++) {
        res[i] = res[i + 1] ^ _gfMul(gen[i], factor);
      }
      res[ecLen - 1] = _gfMul(gen[ecLen - 1], factor);
    }
    return res;
  }

  static List<int> _rsGenerator(int degree) {
    var poly = List<int>.filled(degree, 0);
    poly[degree - 1] = 1;
    var root = 1;
    for (var i = 0; i < degree; i++) {
      for (var j = 0; j < poly.length; j++) {
        poly[j] = _gfMul(poly[j], root);
        if (j + 1 < poly.length) poly[j] ^= poly[j + 1];
      }
      root = _gfMul(root, 0x02);
    }
    return poly;
  }

  static int _gfMul(int x, int y) {
    var a = x;
    var b = y;
    var r = 0;
    for (var i = 0; i < 8; i++) {
      if ((b & 1) != 0) r ^= a;
      final hi = (a & 0x80) != 0;
      a = (a << 1) & 0xFF;
      if (hi) a ^= 0x1D;
      b >>= 1;
    }
    return r;
  }

  static List<bool> _buildCandidate(
    int size,
    int version,
    List<int> alignPos,
    Uint8List codewords,
    int mask,
  ) {
    final grid = List<bool>.filled(size * size, false);
    final fixed = List<bool>.filled(size * size, false);

    void setFn(int r, int c, bool dark) {
      if (r < 0 || c < 0 || r >= size || c >= size) return;
      grid[r * size + c] = dark;
      fixed[r * size + c] = true;
    }

    void drawFinder(int r0, int c0) {
      for (var dr = -1; dr <= 7; dr++) {
        for (var dc = -1; dc <= 7; dc++) {
          final r = r0 + dr;
          final c = c0 + dc;
          if (r < 0 || c < 0 || r >= size || c >= size) continue;
          final inBox = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6;
          final dark = inBox &&
              (dr == 0 ||
                  dr == 6 ||
                  dc == 0 ||
                  dc == 6 ||
                  (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4));
          setFn(r, c, dark);
        }
      }
    }

    drawFinder(0, 0);
    drawFinder(0, size - 7);
    drawFinder(size - 7, 0);

    // Alignment patterns
    for (final ar in alignPos) {
      for (final ac in alignPos) {
        final topLeft = ar <= 8 && ac <= 8;
        final topRight = ar <= 8 && ac >= size - 9;
        final botLeft = ar >= size - 9 && ac <= 8;
        if (topLeft || topRight || botLeft) continue;
        for (var dr = -2; dr <= 2; dr++) {
          for (var dc = -2; dc <= 2; dc++) {
            final dist = dr.abs() > dc.abs() ? dr.abs() : dc.abs();
            setFn(ar + dr, ac + dc, dist != 1);
          }
        }
      }
    }

    // Timing patterns
    for (var i = 8; i < size - 8; i++) {
      if (!fixed[6 * size + i]) setFn(6, i, i.isEven);
      if (!fixed[i * size + 6]) setFn(i, 6, i.isEven);
    }

    // Dark module & reserve format info strips
    setFn(size - 8, 8, true);
    for (var i = 0; i < 9; i++) {
      if (i != 6) {
        fixed[8 * size + i] = true;
        fixed[i * size + 8] = true;
      }
    }
    for (var i = size - 8; i < size; i++) {
      fixed[8 * size + i] = true;
      if (i >= size - 7) fixed[i * size + 8] = true;
    }

    // Zigzag data placement
    var bitIdx = 0;
    final totalBits = codewords.length * 8;
    var upward = true;
    for (var right = size - 1; right >= 1; right -= 2) {
      if (right == 6) right = 5;
      for (var step = 0; step < size; step++) {
        final r = upward ? (size - 1 - step) : step;
        for (var dx = 0; dx < 2; dx++) {
          final c = right - dx;
          final idx = r * size + c;
          if (fixed[idx]) continue;
          var dark = false;
          if (bitIdx < totalBits) {
            dark = ((codewords[bitIdx >> 3] >> (7 - (bitIdx & 7))) & 1) != 0;
          }
          bitIdx++;
          grid[idx] = dark ^ _maskAt(mask, r, c);
        }
      }
      upward = !upward;
    }

    // Write format info (ECC L = 01, masked with 101010000010010)
    final fmt = _formatBits(0x01, mask);
    for (var i = 0; i < 15; i++) {
      final bit = ((fmt >> i) & 1) != 0;
      if (i < 6) {
        grid[i * size + 8] = bit;
      } else if (i < 8) {
        grid[(i + 1) * size + 8] = bit;
      } else {
        grid[(size - 15 + i) * size + 8] = bit;
      }

      if (i < 8) {
        grid[8 * size + (size - 1 - i)] = bit;
      } else if (i < 9) {
        grid[8 * size + 7] = bit;
      } else {
        grid[8 * size + (14 - i)] = bit;
      }
    }

    return grid;
  }

  static bool _maskAt(int mask, int r, int c) {
    return switch (mask) {
      0 => (r + c) % 2 == 0,
      1 => r % 2 == 0,
      2 => c % 3 == 0,
      3 => (r + c) % 3 == 0,
      4 => ((r ~/ 2) + (c ~/ 3)) % 2 == 0,
      5 => (r * c) % 2 + (r * c) % 3 == 0,
      6 => ((r * c) % 2 + (r * c) % 3) % 2 == 0,
      7 => ((r + c) % 2 + (r * c) % 3) % 2 == 0,
      _ => false,
    };
  }

  static int _formatBits(int ecc, int mask) {
    final data = (ecc << 3) | mask;
    var rem = data;
    for (var i = 0; i < 10; i++) {
      rem = (rem << 1) ^ (((rem >> 9) & 1) * 0x537);
    }
    return ((data << 10) | rem) ^ 0x5412;
  }

  static int _penalty(int size, List<bool> g) {
    var score = 0;
    for (var r = 0; r < size; r++) {
      var run = 1;
      for (var c = 1; c < size; c++) {
        if (g[r * size + c] == g[r * size + c - 1]) {
          run++;
        } else {
          if (run >= 5) score += 3 + (run - 5);
          run = 1;
        }
      }
      if (run >= 5) score += 3 + (run - 5);
    }
    for (var c = 0; c < size; c++) {
      var run = 1;
      for (var r = 1; r < size; r++) {
        if (g[r * size + c] == g[(r - 1) * size + c]) {
          run++;
        } else {
          if (run >= 5) score += 3 + (run - 5);
          run = 1;
        }
      }
      if (run >= 5) score += 3 + (run - 5);
    }
    return score;
  }

  static const List<_QrSpec> _specs = [
    _QrSpec(1, 19, 7, []),
    _QrSpec(2, 34, 10, [6, 18]),
    _QrSpec(3, 55, 15, [6, 22]),
    _QrSpec(4, 80, 20, [6, 26]),
    _QrSpec(5, 108, 26, [6, 30]),
  ];
}

class _QrSpec {
  final int version;
  final int dataCodewords;
  final int ecCodewords;
  final List<int> alignPositions;
  const _QrSpec(this.version, this.dataCodewords, this.ecCodewords, this.alignPositions);
}

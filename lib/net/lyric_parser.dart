import '../models/song.dart';

/// LRC 解析，对齐安卓 `net/LyricParser.kt`。
class LyricParser {
  static final RegExp _timeRegex =
      RegExp(r'\[(\d{1,2}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
  static final RegExp _tagRegex = RegExp(r'\[[^\]]*\]');
  static final RegExp _offsetRegex =
      RegExp(r'\[offset:\s*(-?\d+(?:\.\d+)?)\]', caseSensitive: false);

  static List<LyricLine> parse(String raw, {double candidateOffsetMs = 0}) {
    final out = <LyricLine>[];
    double offsetMs = candidateOffsetMs;

    for (final line in raw.split('\n')) {
      final om = _offsetRegex.firstMatch(line);
      if (om != null) {
        offsetMs += double.tryParse(om.group(1) ?? '') ?? 0.0;
        continue;
      }
      final matches = _timeRegex.allMatches(line).toList();
      if (matches.isEmpty) continue;
      final text = line.replaceAll(_tagRegex, '').trim();
      if (text.isEmpty) continue;
      for (final m in matches) {
        final min = double.tryParse(m.group(1) ?? '') ?? 0.0;
        final sec = double.tryParse(m.group(2) ?? '') ?? 0.0;
        var frac = 0.0;
        final fs = m.group(3);
        if (fs != null && fs.isNotEmpty) {
          frac = (double.tryParse(fs) ?? 0.0) / pow10(fs.length);
        }
        var t = min * 60 + sec + frac + offsetMs / 1000.0;
        if (t < 0) t = 0;
        out.add(LyricLine(time: t, text: text));
      }
    }

    if (out.isNotEmpty && out.map((e) => e.time).reduce((a, b) => a > b ? a : b) > 1000.0) {
      for (var i = 0; i < out.length; i++) {
        out[i] = LyricLine(time: out[i].time / 1000.0, text: out[i].text);
      }
    }

    out.sort((a, b) => a.time.compareTo(b.time));

    final result = <LyricLine>[];
    for (var i = 0; i < out.length; i++) {
      if (i == 0 ||
          out[i].time != out[i - 1].time ||
          out[i].text != out[i - 1].text) {
        result.add(out[i]);
      }
    }
    return result;
  }

  static double pow10(int n) {
    var r = 1.0;
    for (var i = 0; i < n; i++) {
      r *= 10;
    }
    return r;
  }
}

/// Simplifies detailed Honda colour names (e.g. "PEARL IGNEOUS BLACK",
/// "Black + Red") into clean base names ("Black", "Black / Red").
class ColourSimplifier {
  static final List<MapEntry<RegExp, String>> _tokens = [
    MapEntry(RegExp(r'\bblack\b', caseSensitive: false), 'Black'),
    MapEntry(RegExp(r'\bwhite\b', caseSensitive: false), 'White'),
    MapEntry(RegExp(r'\bred\b|\bmaroon\b|\bcrimson\b', caseSensitive: false), 'Red'),
    MapEntry(RegExp(r'\bblue\b|\bcyan\b|\bteal\b', caseSensitive: false), 'Blue'),
    MapEntry(RegExp(r'\bsilver\b', caseSensitive: false), 'Silver'),
    MapEntry(RegExp(r'\bgrey\b|\bgray\b|\btitanium\b|\bgraphite\b', caseSensitive: false), 'Grey'),
    MapEntry(RegExp(r'\bgreen\b', caseSensitive: false), 'Green'),
    MapEntry(RegExp(r'\byellow\b', caseSensitive: false), 'Yellow'),
    MapEntry(RegExp(r'\borange\b', caseSensitive: false), 'Orange'),
    MapEntry(RegExp(r'\bbrown\b|\bbronze\b|\bbeige\b', caseSensitive: false), 'Brown'),
    MapEntry(RegExp(r'\bgold\b', caseSensitive: false), 'Gold'),
  ];

  static String simplify(String raw) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) return 'Standard';

    final hits = <_TokenHit>[];
    for (final entry in _tokens) {
      final m = entry.key.firstMatch(cleaned);
      if (m != null) {
        hits.add(_TokenHit(m.start, entry.value));
      }
    }
    if (hits.isEmpty) return cleaned;

    hits.sort((a, b) => a.index.compareTo(b.index));
    final ordered = <String>[];
    for (final h in hits) {
      if (!ordered.contains(h.label)) {
        ordered.add(h.label);
      }
    }
    // Up to 2 tones: e.g. "Black" or "Black / Red"
    return ordered.take(2).join(' / ');
  }

  /// Deduplicates a vehicle's colour list by simplified name, preferring items
  /// that already have a `colourImageUrl`.
  static List<Map<String, dynamic>> simplifyAndDedupe(
    List<Map<String, dynamic>> colours,
  ) {
    final bySimple = <String, Map<String, dynamic>>{};
    for (final c in colours) {
      final rawName = (c['name'] ?? '').toString();
      final simple = simplify(rawName);
      final entry = Map<String, dynamic>.from(c)
        ..['officialName'] = rawName
        ..['name'] = simple;
      final existing = bySimple[simple];
      if (existing == null) {
        bySimple[simple] = entry;
      } else {
        final hasNewImg =
            (entry['colourImageUrl']?.toString() ?? '').isNotEmpty;
        final hasOldImg =
            (existing['colourImageUrl']?.toString() ?? '').isNotEmpty;
        if (hasNewImg && !hasOldImg) {
          bySimple[simple] = entry;
        }
      }
    }
    return bySimple.values.toList();
  }
}

class _TokenHit {
  final int index;
  final String label;
  _TokenHit(this.index, this.label);
}

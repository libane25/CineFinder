import 'api.dart';
import 'kids.dart';
import 'models.dart';

/// Islamic Kids row (Kids build only).
///
/// There is no Stremio catalogue provider for Islamic children's
/// films/series, so the catalogue is the hand-curated
/// [kIslamicKidsTitles] list, resolved against Cinemeta by title
/// search at runtime. Only real Cinemeta entries with posters are
/// shown; titles Cinemeta does not carry are silently skipped.
/// Returns [] outside the Kids build, so the standard app (mobile
/// design included) is completely unchanged.
Future<List<MetaItem>> loadIslamicKidsRow() async {
  if (!kKidsMode) return const [];
  final found = <String, MetaItem>{};
  const batch = 10;
  for (var i = 0; i < kIslamicKidsTitles.length; i += batch) {
    final slice = kIslamicKidsTitles.skip(i).take(batch);
    final results = await Future.wait(slice.map(_resolve));
    for (final item in results) {
      if (item != null) found[item.id] = item;
    }
  }
  // Curated order, not search-completion order.
  final byKey = <String, MetaItem>{};
  for (final item in found.values) {
    byKey[normalizeKidsTitle(item.name)] = item;
  }
  final ordered = <MetaItem>[];
  final used = <String>{};
  for (final t in kIslamicKidsTitles) {
    final item = byKey[normalizeKidsTitle(t.title)] ??
        found.values
            .cast<MetaItem?>()
            .firstWhere((m) => m != null && _matches(t, m), orElse: () => null);
    if (item != null && used.add(item.id)) ordered.add(item);
  }
  return ordered;
}

bool _matches(IslamicKidsTitle t, MetaItem m) {
  if (m.type != t.type) return false;
  final want = normalizeKidsTitle(t.title);
  final got = normalizeKidsTitle(m.name);
  if (got != want && !got.startsWith(want) && !want.startsWith(got)) {
    return false;
  }
  if (t.year != null && m.yearInt != null && (m.yearInt! - t.year!).abs() > 1) {
    return false;
  }
  return true;
}

Future<MetaItem?> _resolve(IslamicKidsTitle t) async {
  try {
    final hits = await Api.searchCatalog(t.type, t.title);
    for (final hit in hits) {
      if (!_matches(t, hit)) continue;
      // Curated trust never overrides a known adult certification,
      // and a posterless row card looks broken — skip both.
      final age = certificationMaxAge(hit.certification);
      if (age != null && age > kKidsMaxAge) continue;
      if (hit.poster == null || hit.poster!.isEmpty) continue;
      return hit;
    }
  } catch (_) {
    // One failed title must not sink the whole row.
  }
  return null;
}

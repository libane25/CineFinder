import 'models.dart';

/// Kids-only build (CineFinderKids flavor, lib/main_kids.dart).
/// Compile-time locked: there is no setting, PIN or adult switch in
/// the kids APK — clearing data just starts kids mode again.
class KidsConfig {
  static bool enabled = const bool.fromEnvironment('KIDS_MODE');
}

bool get kKidsMode => KidsConfig.enabled;

/// Highest age rating allowed in the kids build.
const int kKidsMaxAge = 13;

const _safeCerts = {
  'G', 'PG', 'PG-13', 'TV-Y', 'TV-Y7', 'TV-Y7-FV', 'TV-G', 'TV-PG',
  'U', '0', '6', '7', '9', '10', '11', '12', '12A', '13',
};
const _blockedCerts = {
  'R', 'NC-17', 'X', 'TV-14', 'TV-MA', '15', '16', '18', '18A', 'R18',
};

/// Age ceiling implied by a certification string, null if unknown.
int? certificationMaxAge(String? cert) {
  if (cert == null) return null;
  final c = cert.trim().toUpperCase();
  if (c.isEmpty) return null;
  if (_safeCerts.contains(c)) return kKidsMaxAge;
  if (_blockedCerts.contains(c)) return 99;
  final n = int.tryParse(RegExp(r'\d+').firstMatch(c)?.group(0) ?? '');
  return n;
}

const _kidsGenres = {'animation', 'family', 'children', 'kids', 'childrens'};
const _blockedGenres = {
  'horror', 'thriller', 'crime', 'war', 'mystery', 'romance', 'adult',
  'erotic', 'news', 'talk-show', 'reality-tv',
};

/// True when [item] may be shown in the kids build (age <= 13).
/// Known certification decides. Cinemeta catalog rows usually carry
/// no certification, so unknown titles must look like kids/family
/// content (Animation/Family genre) and carry no adult genre.
bool isKidsSafe(MetaItem item) {
  final age = certificationMaxAge(item.certification);
  if (age != null) return age <= kKidsMaxAge;
  final genres = item.genres.map((g) => g.toLowerCase()).toSet();
  if (genres.any(_blockedGenres.contains)) return false;
  return genres.any(_kidsGenres.contains);
}

List<MetaItem> kidsFilter(List<MetaItem> items) =>
    kKidsMode ? items.where(isKidsSafe).toList() : items;

bool isKidsSafeContinue(ContinueEntry e) => isKidsSafe(MetaItem(
    id: e.id, type: e.type, name: e.name,
    genres: e.genres, certification: e.certification));

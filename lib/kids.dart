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
  'G',
  'PG',
  'PG-13',
  'TV-Y',
  'TV-Y7',
  'TV-Y7-FV',
  'TV-G',
  'TV-PG',
  'U',
  '0',
  '6',
  '7',
  '9',
  '10',
  '11',
  '12',
  '12A',
  '13',
};
const _blockedCerts = {
  'R',
  'NC-17',
  'X',
  'TV-14',
  'TV-MA',
  '15',
  '16',
  '18',
  '18A',
  'R18',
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
  'horror',
  'thriller',
  'crime',
  'war',
  'mystery',
  'romance',
  'adult',
  'erotic',
  'news',
  'talk-show',
  'reality-tv',
};

/// True when [item] may be shown in the kids build (age <= 13).
/// Known certification decides. Cinemeta catalog rows usually carry
/// no certification, so unknown titles must look like kids/family
/// content (Animation/Family genre) and carry no adult genre.
bool isKidsSafe(MetaItem item) {
  final age = certificationMaxAge(item.certification);
  if (age != null) return age <= kKidsMaxAge;
  // Hand-curated Islamic Kids titles (below) are trusted even when
  // Cinemeta tags them Drama/History with no certification. A known
  // adult certification above still blocks them.
  if (isIslamicKidsTitle(item.name)) return true;
  final genres = item.genres.map((g) => g.toLowerCase()).toSet();
  if (genres.any(_blockedGenres.contains)) return false;
  return genres.any(_kidsGenres.contains);
}

List<MetaItem> kidsFilter(List<MetaItem> items) =>
    kKidsMode ? items.where(isKidsSafe).toList() : items;

/// Detail-page block decision in the Kids build. A title that was
/// already shown to the child (catalogue/search/library rows are all
/// kids-filtered, Islamic Kids row is curated) must not become
/// unplayable just because the full Cinemeta meta adds a genre like
/// Mystery/Romance that the catalogue row did not carry — that left
/// Play doing nothing on titles the app itself had offered. Only a
/// known adult certification in the meta, or a title that was never
/// kids-safe to begin with, blocks the detail page and its streams.
bool kidsDetailBlocked(MetaItem shown, MetaItem meta) {
  final age = certificationMaxAge(meta.certification);
  if (age != null) return age > kKidsMaxAge;
  if (isKidsSafe(shown)) return false;
  return !isKidsSafe(meta);
}

bool isKidsSafeContinue(ContinueEntry e) => isKidsSafe(MetaItem(
    id: e.id,
    type: e.type,
    name: e.name,
    genres: e.genres,
    certification: e.certification));

/// One hand-curated Islamic Kids catalogue entry. [title] is the
/// Cinemeta search string; [year] (when known) disambiguates remakes
/// and same-name titles. Titles Cinemeta does not carry simply do
/// not appear in the row — nothing is invented or hard-coded with
/// fake posters/ids.
typedef IslamicKidsTitle = ({String title, String type, int? year});

/// Curated Islamic / Muslim-family films & series for the Kids build
/// only: prophet & Quran stories, Islamic cartoons, and kids/family
/// animation from Muslim-majority countries (Arabic, Turkish, Malay,
/// Indonesian, Pakistani, Iranian, Egyptian). No provider/add-on
/// exists for this catalogue, so it is curated here and resolved
/// against Cinemeta at runtime (lib/islamic_kids.dart).
const List<IslamicKidsTitle> kIslamicKidsTitles = [
  // Prophet / Quran stories & Islamic features
  (title: 'Muhammad: The Last Prophet', type: 'movie', year: 2002),
  (title: 'Bilal: A New Breed of Hero', type: 'movie', year: 2015),
  (title: 'Muhammad: The Messenger of God', type: 'movie', year: 2015),
  (title: 'The Prophet', type: 'movie', year: 2014),
  (title: "Azur & Asmar: The Princes' Quest", type: 'movie', year: 2006),
  (title: 'The Prince of Egypt', type: 'movie', year: 1998),
  (title: 'Joseph: King of Dreams', type: 'movie', year: 2000),
  (title: 'The Journey', type: 'movie', year: 2021),
  (title: 'Princess of Rome', type: 'movie', year: 2015),
  (title: 'The Elephant King', type: 'movie', year: 2017),
  (title: 'Salahuddin: The Animated Series', type: 'series', year: 2010),
  (title: 'Journey to Mecca', type: 'movie', year: 2009),
  // Islamic cartoons / series
  (title: 'Omar & Hana', type: 'series', year: 2017),
  (title: 'Nussa', type: 'series', year: 2018),
  (title: 'Alif & Sofia', type: 'series', year: 2019),
  (title: 'Riko The Series', type: 'series', year: 2020),
  (title: 'Burka Avenger', type: 'series', year: 2013),
  (title: 'Team Muhafiz', type: 'series', year: 2022),
  (title: 'Mansour', type: 'series', year: 2013),
  (title: 'Freej', type: 'series', year: 2006),
  (title: 'Bakkar', type: 'series', year: 1998),
  (title: 'Hamdoon', type: 'series', year: 2013),
  // Malay / Indonesian family animation
  (title: 'Upin & Ipin', type: 'series', year: 2007),
  (title: 'Didi & Friends', type: 'series', year: 2014),
  (title: 'Pada Zaman Dahulu', type: 'series', year: 2011),
  (title: 'Ejen Ali', type: 'series', year: 2016),
  (title: 'Mechamato', type: 'series', year: 2021),
  (title: 'BoBoiBoy', type: 'series', year: 2011),
  (title: 'Adit Sopo Jarwo', type: 'series', year: 2014),
  (title: 'Upin & Ipin: Keris Siamang Tunggal', type: 'movie', year: 2019),
  (title: 'Ejen Ali: The Movie', type: 'movie', year: 2019),
  (title: 'BoBoiBoy Movie 2', type: 'movie', year: 2019),
  (title: 'Geng: The Adventure Begins', type: 'movie', year: 2009),
  (title: 'Mechamato Movie', type: 'movie', year: 2022),
  // Turkish kids animation
  (title: 'Rafadan Tayfa', type: 'series', year: 2014),
  (title: 'Kral Şakir', type: 'series', year: 2016),
  (title: 'Pepee', type: 'series', year: 2008),
  (title: 'Niloya', type: 'series', year: 2014),
  (title: 'Maysa ve Bulut', type: 'series', year: 2014),
  (title: 'Doru', type: 'series', year: 2014),
  (title: 'İbi', type: 'series', year: 2018),
  (title: 'Pırıl', type: 'series', year: 2019),
  (title: 'Ege ile Gaga', type: 'series', year: 2015),
  (title: 'Rafadan Tayfa: Göbeklitepe', type: 'movie', year: 2019),
  (title: 'Kral Şakir: Oyun Zamanı', type: 'movie', year: 2018),
  // Pakistani / Iranian / Afghan family animation & film
  (title: 'Allahyar and the Legend of Markhor', type: 'movie', year: 2018),
  (title: 'The Donkey King', type: 'movie', year: 2018),
  (title: '3 Bahadur', type: 'movie', year: 2015),
  (title: '3 Bahadur: The Revenge of Baba Balaam', type: 'movie', year: 2016),
  (title: '3 Bahadur: Rise of the Warriors', type: 'movie', year: 2018),
  (title: 'Tick Tock', type: 'movie', year: 2018),
  (title: 'The Glassworker', type: 'movie', year: 2024),
  (title: 'Sitara: Let Girls Dream', type: 'movie', year: 2020),
  (title: 'The Breadwinner', type: 'movie', year: 2017),
  (title: 'Dolphin Boy', type: 'movie', year: 2020),
  (title: 'The Last Fiction', type: 'movie', year: 2018),
  (title: 'Children of Heaven', type: 'movie', year: 1997),
  (title: 'The Color of Paradise', type: 'movie', year: 1999),
  (title: "Where Is the Friend's House?", type: 'movie', year: 1987),
  (title: 'The White Balloon', type: 'movie', year: 1995),
  (title: 'Wadjda', type: 'movie', year: 2012),
  (title: 'Bekas', type: 'movie', year: 2012),
  // Muslim-family stories (family-rated)
  (title: 'Bajrangi Bhaijaan', type: 'movie', year: 2015),
  (title: 'Dangal', type: 'movie', year: 2016),
  (title: 'Secret Superstar', type: 'movie', year: 2017),
  (title: 'Meena', type: 'series', year: 1993),
  (title: 'Sisimpur', type: 'series', year: 2005),
];

const _translit = {
  'ş': 's',
  'ğ': 'g',
  'ü': 'u',
  'ö': 'o',
  'ç': 'c',
  'ı': 'i',
  'i̇': 'i',
  'é': 'e',
  'è': 'e',
  'á': 'a',
  'à': 'a',
  'â': 'a',
  'î': 'i',
  'û': 'u',
};

/// Lowercase alphanumeric-only title key, Turkish/Arabic-translit
/// diacritics folded, so "Kral Şakir" == "Kral Sakir".
String normalizeKidsTitle(String s) {
  var out = s.toLowerCase();
  _translit.forEach((k, v) => out = out.replaceAll(k, v));
  return out.replaceAll(RegExp(r'[^a-z0-9]'), '');
}

final Set<String> _islamicTitleKeys = {
  for (final t in kIslamicKidsTitles) normalizeKidsTitle(t.title),
};

/// True when [name] is one of the curated Islamic Kids titles
/// (exact normalized match, or one is a prefix of the other so
/// Cinemeta subtitles/suffixes still match).
bool isIslamicKidsTitle(String name) {
  final key = normalizeKidsTitle(name);
  if (key.isEmpty) return false;
  if (_islamicTitleKeys.contains(key)) return true;
  for (final k in _islamicTitleKeys) {
    if (k.length >= 8 && (key.startsWith(k) || k.startsWith(key))) {
      return true;
    }
  }
  return false;
}

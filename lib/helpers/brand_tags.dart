import 'dart:async';
import 'dart:convert' show json, utf8;

import 'package:every_door/constants.dart';
import 'package:every_door/models/amenity.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

final _logger = Logger('BrandTags');

/// For these amenities NSI includes a name equal to the brand, which
/// should not be added to the object (Vespucci does the same).
const _kNoNameAmenities = {'atm', 'vending_machine', 'payment_terminal'};

bool _isBrandKey(String key) => key == 'brand' || key.startsWith('brand:');

/// Keys that identify a brand: these are always replaced with the
/// suggestion values. Other keys are only added when missing, so that
/// values entered by hand are kept.
bool _isIdentityKey(String key) =>
    key == 'name' ||
    key.startsWith('name:') ||
    key == 'operator' ||
    key.startsWith('operator:') ||
    _isBrandKey(key);

/// Applies tags from a Name Suggestion Index entry to the object:
/// name, brand, brand:wikidata and the rest.
void applyBrandTags(OsmChange change, Map<String, String> brandTags) {
  final tags = Map.of(brandTags);
  if (_kNoNameAmenities.contains(tags['amenity']) &&
      tags['name'] != null &&
      tags['name'] == tags['brand']) {
    tags.removeWhere((k, _) => k == 'name' || k.startsWith('name:'));
  }

  // Remove leftovers from a previously chosen brand.
  final current = change.getFullTags().keys.toList();
  for (final key in current) {
    if (_isBrandKey(key) && !tags.containsKey(key)) change.removeTag(key);
  }

  // The typed text is replaced with the name from the index.
  if (!tags.containsKey('name')) change.removeTag('name');

  for (final entry in tags.entries) {
    if (_isIdentityKey(entry.key) || change[entry.key] == null) {
      change[entry.key] = entry.value;
    }
  }
}

/// Adds the official website of the brand from Wikidata, if the object
/// has `brand:wikidata` and no website yet. Does nothing when offline.
Future<void> addBrandWebsite(OsmChange change,
    {bool preferContact = false}) async {
  final qid = change['brand:wikidata'];
  if (qid == null || _hasWebsite(change)) return;

  final website = await fetchWikidataWebsite(qid);
  if (website == null) return;

  // The user could have changed something while we were waiting.
  if (change['brand:wikidata'] != qid || _hasWebsite(change)) return;
  change[preferContact ? 'contact:website' : 'website'] = website;
}

bool _hasWebsite(OsmChange change) =>
    change['website'] != null || change['contact:website'] != null;

final Map<String, String?> _websiteCache = {};
final _kReWikidataId = RegExp(r'^Q\d+$');

/// Queries Wikidata for the "official website" (P856) property of an item.
/// Returns null on any error or when there is no website.
Future<String?> fetchWikidataWebsite(String qid) async {
  if (!_kReWikidataId.hasMatch(qid)) return null;
  if (_websiteCache.containsKey(qid)) return _websiteCache[qid];

  final url = Uri.https('www.wikidata.org', '/w/api.php', {
    'action': 'wbgetclaims',
    'entity': qid,
    'property': 'P856',
    'format': 'json',
  });
  try {
    final response = await http.get(url, headers: {
      'User-Agent': '$kAppTitle/$kAppVersion (https://every-door.app)',
    }).timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      _logger.warning('Wikidata returned ${response.statusCode} for $qid');
      return null;
    }
    final data = json.decode(utf8.decode(response.bodyBytes));
    final website = pickOfficialWebsite(data);
    _websiteCache[qid] = website;
    return website;
  } on Exception catch (e) {
    // Most probably we are offline.
    _logger.info('Could not get a website for $qid: $e');
    return null;
  }
}

/// Chooses the best "official website" value from a `wbgetclaims` response:
/// a preferred-rank statement first, otherwise the first normal one.
/// Deprecated statements and those with an end time (P582) are skipped.
String? pickOfficialWebsite(dynamic data) {
  if (data is! Map) return null;
  final claims = data['claims'];
  if (claims is! Map || claims['P856'] is! List) return null;

  String? normal;
  for (final claim in claims['P856'] as List) {
    if (claim is! Map) continue;
    final rank = claim['rank'];
    if (rank == 'deprecated') continue;
    final qualifiers = claim['qualifiers'];
    if (qualifiers is Map && qualifiers.containsKey('P582')) continue;
    final snak = claim['mainsnak'];
    if (snak is! Map || snak['snaktype'] != 'value') continue;
    final value = snak['datavalue']?['value'];
    if (value is! String || !value.startsWith('http')) continue;
    if (rank == 'preferred') return value;
    normal ??= value;
  }
  return normal;
}

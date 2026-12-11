import 'package:every_door/helpers/brand_tags.dart';
import 'package:every_door/models/amenity.dart';
import 'package:latlong2/latlong.dart';
import 'package:test/test.dart';

const kDefault = LatLng(59.4, 24.7);

void main() {
  const joe = {
    'amenity': 'cafe',
    'brand': 'Joe & The Juice',
    'brand:wikidata': 'Q26221514',
    'cuisine': 'coffee_shop',
    'name': 'Joe & The Juice',
    'takeaway': 'yes',
  };

  test('Applies brand tags to a new object', () {
    final el = OsmChange.create(
        tags: {'amenity': 'cafe', 'name': 'Joe'}, location: kDefault);
    applyBrandTags(el, joe);
    expect(el.getFullTags(), equals(joe));
  });

  test('Keeps values entered by hand, replaces brand ones', () {
    final el = OsmChange.create(tags: {
      'amenity': 'cafe',
      'name': 'Joe',
      'cuisine': 'juice',
      'brand': 'Other',
      'brand:wikipedia': 'en:Other',
    }, location: kDefault);
    applyBrandTags(el, joe);
    expect(el['cuisine'], equals('juice'));
    expect(el['name'], equals('Joe & The Juice'));
    expect(el['brand'], equals('Joe & The Juice'));
    expect(el['brand:wikidata'], equals('Q26221514'));
    expect(el['brand:wikipedia'], isNull);
    expect(el['takeaway'], equals('yes'));
  });

  test('Does not add a name to ATMs and vending machines', () {
    final el = OsmChange.create(
        tags: {'amenity': 'atm', 'name': 'Spark'}, location: kDefault);
    applyBrandTags(el, {
      'amenity': 'atm',
      'brand': 'Sparkasse',
      'brand:wikidata': 'Q114136',
      'name': 'Sparkasse',
    });
    expect(el['name'], isNull);
    expect(el['brand'], equals('Sparkasse'));
  });

  test('Picks the official website from Wikidata claims', () {
    Map<String, dynamic> claim(String url,
            {String rank = 'normal', Map? qualifiers}) =>
        {
          'mainsnak': {
            'snaktype': 'value',
            'datavalue': {'value': url, 'type': 'string'},
          },
          'rank': rank,
          if (qualifiers != null) 'qualifiers': qualifiers,
        };

    expect(pickOfficialWebsite({'claims': {}}), isNull);
    expect(pickOfficialWebsite(null), isNull);
    expect(
        pickOfficialWebsite({
          'claims': {
            'P856': [claim('https://a.com/'), claim('https://b.com/')]
          }
        }),
        equals('https://a.com/'));
    expect(
        pickOfficialWebsite({
          'claims': {
            'P856': [
              claim('https://old.com/', qualifiers: {'P582': []}),
              claim('https://dep.com/', rank: 'deprecated'),
              claim('https://a.com/'),
              claim('https://pref.com/', rank: 'preferred'),
            ]
          }
        }),
        equals('https://pref.com/'));
  });
}

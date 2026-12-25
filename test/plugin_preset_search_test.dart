import 'dart:io';
import 'dart:ui' show Locale;

import 'package:every_door/helpers/normalizer.dart';
import 'package:every_door/models/plugin.dart';
import 'package:every_door/models/preset.dart';
import 'package:every_door/providers/add_presets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:test/test.dart';

void main() {
  const id = 'amenity/cafe';
  const bundled = Preset(id: id, name: 'Cafe', addTags: {'amenity': 'cafe'});
  late PluginPresetsProvider presets;

  setUp(() {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    presets = container.read(pluginPresetsProvider);
  });

  void register({bool area = true, bool nsi = false}) {
    final data = <String, dynamic>{
      'name': '喫茶店 (Café)',
      'tags': {'amenity': 'cafe'},
      'terms': ['カフェ', '珈琲', 'coffee shop', 'Кофейня'],
      'area': area,
      if (!nsi) 'fields': ['name'],
    };
    final plugin = Plugin(
      id: 'test',
      directory: Directory.current,
      data: {
        'presets': {id: data},
      },
    );
    presets.addPreset(
      id,
      data,
      plugin,
      plugin.getLocalizationsBranch('presets.$id'),
    );
  }

  test('Search plugin names and aliases by normalized word prefix', () {
    register();
    for (final query in ['喫茶', 'CAFE', 'カフェ', '珈琲', 'shop', 'коф']) {
      final hits = presets.getAutocomplete(terms: [normalizeString(query)]);
      expect(hits.single.id, id, reason: query);
    }
    expect(presets.getAutocomplete(terms: ['cafe', 'shop']), hasLength(1));
    expect(presets.getAutocomplete(terms: ['tea']), isEmpty);
  });

  test('Bundled search terms keep the plugin form for the same ID', () {
    register();
    final result = presets.resolveSearchResult(
      bundled,
      const Locale('ja'),
      isArea: false,
    );
    expect(result.name, '喫茶店 (Café)');
    expect(result.fieldData!['fields'], ['name']);
  });

  test('Point-only plugins do not replace area results', () {
    register(area: false);
    expect(presets.getAutocomplete(terms: ['cafe'], isArea: true), isEmpty);
    expect(
      presets.resolveSearchResult(bundled, null, isArea: true),
      same(bundled),
    );
  });

  test('Keep the bundled form without a normal plugin preset', () {
    expect(
      presets.resolveSearchResult(bundled, null, isArea: false),
      same(bundled),
    );
    register(nsi: true);
    expect(
      presets.resolveSearchResult(bundled, null, isArea: false),
      same(bundled),
    );
    expect(presets.getAutocomplete(terms: ['喫茶'], nsi: true).single.id, id);
  });
}

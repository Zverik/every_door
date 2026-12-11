import 'package:country_coder/country_coder.dart';
import 'package:every_door/constants.dart';
import 'package:every_door/helpers/brand_tags.dart';
import 'package:every_door/helpers/languages.dart';
import 'package:every_door/helpers/tags/main_key.dart';
import 'package:every_door/models/amenity.dart';
import 'package:every_door/models/field.dart';
import 'package:every_door/models/preset.dart';
import 'package:every_door/providers/editor_settings.dart';
import 'package:every_door/providers/osm_data.dart';
import 'package:every_door/providers/presets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:responsive_grid_list/responsive_grid_list.dart';
import 'package:every_door/generated/l10n/app_localizations.dart' show AppLocalizations;

/// Language-aware field editor. E.g. name + name:en + ...
class NamePresetField extends PresetField {
  final bool capitalize;

  const NamePresetField({
    required super.key,
    required super.label,
    super.icon,
    super.placeholder,
    super.prerequisite,
    this.capitalize = true,
  });

  @override
  buildWidget(OsmChange element) => NameInputField(this, element);
}

class NameInputField extends ConsumerStatefulWidget {
  final NamePresetField field;
  final OsmChange element;

  const NameInputField(this.field, this.element);

  @override
  ConsumerState<NameInputField> createState() => _NameInputFieldState();
}

class _NameInputFieldState extends ConsumerState<NameInputField> {
  static final _logger = Logger('NameInputField');
  final _controllers = <String, TextEditingController>{};
  final _languages = <String>[];
  static final _langData = LanguageData();
  late FocusNode nameFocus;
  late bool _needFocus;
  List<Preset> _brandSuggestions = const [];
  int _brandQueryId = 0;

  @override
  void initState() {
    super.initState();
    _controllers[''] =
        TextEditingController(text: widget.element[widget.field.key] ?? '');

    for (final k in getLanguageKeysForLocation()) addLanguage(k);
    for (final k in widget.element.getFullTags().keys) {
      if (k.startsWith(widget.field.key + ':')) addLanguage(k);
    }

    // This is a hack to auto-focus on the name when the element was just created.
    final updatedAgo = DateTime.now().difference(widget.element.updated);
    _needFocus = widget.element.isNew &&
        widget.field.key == 'name' &&
        widget.element[widget.field.key] == null &&
        updatedAgo < Duration(seconds: 3);

    nameFocus = FocusNode();
    nameFocus.addListener(onNameFocusChange);
    if (_needFocus) {
      WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
        nameFocus.requestFocus();
      });
    }
  }

  Iterable<String> getLanguageKeysForLocation() {
    final countries = CountryCoder.instance.load();
    final countryId = countries.regionsContaining(
        lat: widget.element.location.latitude,
        lon: widget.element.location.longitude);
    final langLists = countryId
        .map((c) => _langData.dataForCountry(c.id))
        .where((list) => list.isNotEmpty)
        .toList();
    if (langLists.isEmpty) return const [];
    langLists.sort((a, b) => b.length.compareTo(a.length));
    return langLists.first.map((l) => l.key);
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    nameFocus.removeListener(onNameFocusChange);
    nameFocus.dispose();
    super.dispose();
  }

  void onNameFocusChange() {
    if (!nameFocus.hasFocus && _brandSuggestions.isNotEmpty) {
      setState(() {
        _brandSuggestions = const [];
      });
    }
  }

  /// Looks up brands from the Name Suggestion Index that start with
  /// the typed name and have the same type as the edited object.
  Future<void> updateBrandSuggestions(String value) async {
    final queryId = ++_brandQueryId;
    List<Preset> suggestions = const [];

    final tags = widget.element.getFullTags();
    final mainKey = getMainKey(tags);
    // Skipping lifecycle-prefixed keys like "disused:shop".
    if (widget.field.key == 'name' &&
        mainKey != null &&
        !mainKey.contains(':') &&
        value.trim().length >= 2) {
      try {
        suggestions = await ref.read(presetProvider).getNSIForName(
              value,
              mainKey: mainKey,
              mainValue: tags[mainKey]!,
              location: widget.element.location,
            );
      } on Exception catch (e) {
        _logger.warning('Failed to query brands: $e');
      }
      // Do not suggest the brand that has just been chosen.
      final wikidata = tags['brand:wikidata'];
      if (wikidata != null) {
        suggestions = suggestions
            .where((p) => p.addTags['brand:wikidata'] != wikidata)
            .toList();
      }
    }

    // Results for an outdated query, or the field is gone.
    if (!mounted || queryId != _brandQueryId) return;
    if (suggestions.isEmpty && _brandSuggestions.isEmpty) return;
    setState(() {
      _brandSuggestions = suggestions;
    });
  }

  void chooseBrand(Preset brand) {
    _brandQueryId++; // Cancel pending queries.
    setState(() {
      _brandSuggestions = const [];
      applyBrandTags(widget.element, brand.addTags);
      for (final k in widget.element.getFullTags().keys) {
        if (k.startsWith('${widget.field.key}:')) addLanguage(k);
      }
      updateFromTags();
    });
    nameFocus.unfocus();
    addBrandWebsite(
      widget.element,
      preferContact: ref.read(editorSettingsProvider).preferContact,
    );
  }

  /// Tags of a suggested brand that are not obvious from the name.
  String? describeBrand(Preset brand) {
    final mainKey = getMainKey(brand.addTags);
    final extra = brand.addTags.entries
        .where((e) =>
            e.key != mainKey &&
            !e.key.startsWith('name') &&
            !e.key.startsWith('brand') &&
            !e.key.contains('wiki'))
        .map((e) => '${e.key}=${e.value}');
    return extra.isEmpty ? null : extra.join(', ');
  }

  void addLanguage(String key) {
    if (_controllers.containsKey(key)) return;
    if (key.endsWith(':signed') || key.contains('19')) return;
    _controllers[key] = TextEditingController(text: widget.element[key] ?? '');
    _languages.add(key);
  }

  void copyForLanguageKey(String key) {
    if (widget.element[key] == null) {
      // Copy from name.
      setState(() {
        widget.element[key] = widget.element[widget.field.key];
        _controllers[key]!.text = widget.element[key] ?? '';
      });
    } else if (widget.element[widget.field.key] == null) {
      // Copy to name.
      setState(() {
        widget.element[widget.field.key] = widget.element[key];
        _controllers['']!.text = widget.element[widget.field.key] ?? '';
      });
    }
  }

  Future<void> openLanguageChooser() async {
    final String? result = await showModalBottomSheet(
      context: context,
      builder: (_) => NameLanguageChooser(langData: _langData),
    );

    if (result != null) {
      setState(() {
        addLanguage(result);
      });
    }
  }

  void updateFromTags() {
    for (final kv in _controllers.entries) {
      final value = widget.element[kv.key.isEmpty ? widget.field.key : kv.key];
      if (value != kv.value.text.trim().replaceAll('  ', ' ')) {
        // Hopefully that's not the time when we type a letter in the field.
        kv.value.text = value ?? '';
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    // TODO: only update when page is back from inactive?
    updateFromTags();

    final capitalization = !widget.field.capitalize
        ? TextCapitalization.none
        : ref.watch(osmDataProvider).capitalizeNames
            ? TextCapitalization.words
            : TextCapitalization.sentences;

    return Column(
      children: [
        // Main suffix-less field.
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controllers[''],
                focusNode: nameFocus,
                textCapitalization: capitalization,
                decoration: InputDecoration(
                  hintText: widget.field.placeholder,
                  labelText:
                      widget.field.icon != null ? widget.field.label : null,
                ),
                style: kFieldTextStyle,
                onChanged: (value) {
                  // On every keypress, since the focus can change at any minute.
                  setState(() {
                    widget.element[widget.field.key] =
                        value.trim().replaceAll('  ', ' ');
                  });
                  updateBrandSuggestions(value);
                },
              ),
            ),
            IconButton(
              onPressed: openLanguageChooser,
              icon: Icon(Icons.language),
              tooltip: loc.fieldNameLanguages,
            ),
          ],
        ),
        if (_brandSuggestions.isNotEmpty)
          // Tapping a suggestion should not unfocus the name field.
          TextFieldTapRegion(
            child: Column(
              children: [
                for (final brand in _brandSuggestions)
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    leading: Icon(Icons.storefront),
                    title: Text(brand.name, style: kFieldTextStyle),
                    subtitle: describeBrand(brand) == null
                        ? null
                        : Text(describeBrand(brand)!),
                    onTap: () {
                      chooseBrand(brand);
                    },
                  ),
              ],
            ),
          ),
        for (final key in _languages.where((k) => k.isNotEmpty))
          Row(
            children: [
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10.0),
                  border: Border.all(color: Colors.grey),
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 5.0, vertical: 1.0),
                child: Text(key.substring(key.indexOf(':') + 1),
                    style: kFieldTextStyle),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10.0),
                  child: TextField(
                    controller: _controllers[key],
                    textCapitalization: capitalization,
                    decoration: InputDecoration(
                      hintText: _langData.dataForKey(key)?.nameLoc ?? key,
                    ),
                    style: kFieldTextStyle,
                    onChanged: (value) {
                      // On every keypress, since the focus can change at any minute.
                      setState(() {
                        widget.element[key] =
                            value.trim().replaceAll('  ', ' ');
                      });
                    },
                  ),
                ),
              ),
              if (widget.element[key] == null ||
                  widget.element[widget.field.key] == null)
                IconButton(
                  icon: Icon(Icons.sync_alt),
                  tooltip: loc.fieldNameCopy,
                  onPressed: widget.element[key] != null &&
                          widget.element[widget.field.key] != null
                      ? null
                      : () {
                          copyForLanguageKey(key);
                        },
                ),
            ],
          ),
        SizedBox(height: 5.0),
      ],
    );
  }
}

class NameLanguageChooser extends StatefulWidget {
  final LanguageData langData;

  const NameLanguageChooser({super.key, required this.langData});

  @override
  State<NameLanguageChooser> createState() => _NameLanguageChooserState();
}

class _NameLanguageChooserState extends State<NameLanguageChooser> {
  String filter = "";

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final languages = widget.langData.languages.where((lang) =>
        filter.isEmpty ||
        lang.nameLoc.toLowerCase().contains(filter) ||
        lang.nameEn.toLowerCase().contains(filter) ||
        lang.isoCode.contains(filter));
    return Padding(
      padding: EdgeInsets.only(
        top: 8.0,
        left: 8.0,
        right: 8.0,
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        children: [
          Expanded(
            child: ResponsiveGridList(
              minItemWidth: 130.0,
              children: [
                for (final lang in languages)
                  ListTile(
                    visualDensity: VisualDensity.compact,
                    title: Text(lang.nameLoc, style: kFieldTextStyle),
                    subtitle: Text(lang.nameEn),
                    tileColor: kFieldColor.withValues(alpha: 0.2),
                    onTap: () {
                      Navigator.pop(context, lang.key);
                    },
                  ),
              ],
            ),
          ),
          SizedBox(height: 8.0),
          TextField(
            decoration: InputDecoration(
              fillColor: Theme.of(context).canvasColor,
              filled: true,
              hintText: loc.fieldNameLangSearch,
            ),
            onChanged: (value) {
              setState(() {
                filter = value.trim().toLowerCase();
              });
            },
          ),
        ],
      ),
    );
  }
}

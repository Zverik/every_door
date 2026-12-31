import 'dart:async';

import 'package:every_door/helpers/draw_style.dart';
import 'package:every_door/helpers/geometry/geometry.dart';
import 'package:every_door/models/note.dart';
import 'package:every_door/providers/database.dart';
import 'package:every_door/providers/notes.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:sqflite/sqflite.dart';
import 'package:test/test.dart';

/// Keeps note rows in memory. Queries wait while [busy] is set, like they do
/// when another transaction holds the database.
class FakeDatabase implements Database {
  final rows = <int, Map<String, Object?>>{};
  Completer<void>? busy;

  @override
  Future<List<Map<String, Object?>>> query(String table,
      {bool? distinct,
      List<String>? columns,
      String? where,
      List<Object?>? whereArgs,
      String? groupBy,
      String? having,
      String? orderBy,
      int? limit,
      int? offset}) async {
    await busy?.future;
    if (columns?.first == 'min(id)') {
      final ids = rows.keys.toList()..sort();
      return [
        {'min(id)': ids.isEmpty ? null : ids.first}
      ];
    }
    return [
      {'count(*)': rows.length}
    ];
  }

  @override
  Future<int> insert(String table, Map<String, Object?> values,
      {String? nullColumnHack, ConflictAlgorithm? conflictAlgorithm}) async {
    await busy?.future;
    final id = values['id'] as int;
    rows[id] = values;
    return id;
  }

  @override
  Future<int> delete(String table,
      {String? where, List<Object?>? whereArgs}) async {
    await busy?.future;
    return rows.remove(whereArgs!.first) == null ? 0 : 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeDatabaseHelper implements DatabaseHelper {
  final db = FakeDatabase();

  @override
  Future<Database> get database async => db;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

MapDrawing drawing(double lat) => MapDrawing(
      path: LineString([LatLng(lat, 0), LatLng(lat, 1)]),
      style: kToolScribble,
    );

/// Lets everything that is not blocked run to completion.
Future<void> settle() => Future.delayed(Duration(milliseconds: 10));

void main() {
  late FakeDatabase db;
  late NotesProvider notes;
  late ProviderContainer container;

  setUp(() {
    final helper = FakeDatabaseHelper();
    db = helper.db;
    container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(helper)]);
    addTearDown(container.dispose);
    notes = container.read(notesProvider.notifier);
  });

  List<double> savedLines() => db.rows.values
      .map((row) => MapDrawing.fromJson(row).path.nodes.first.latitude)
      .toList();

  test('Undo removes the last line', () async {
    await notes.saveNote(drawing(1));
    await notes.saveNote(drawing(2));
    await notes.undo();

    expect(savedLines(), equals([1]));
    expect(container.read(notesProvider), equals(1));
  });

  test('Undo while a line is still being saved removes that line', () async {
    await notes.saveNote(drawing(1));

    db.busy = Completer();
    notes.saveNote(drawing(2));
    notes.undo();
    await settle();
    db.busy!.complete();
    await settle();

    expect(savedLines(), equals([1]));
  });

  test('Lines drawn while the database is busy are all kept', () async {
    db.busy = Completer();
    notes.saveNote(drawing(1));
    notes.saveNote(drawing(2));
    await settle();
    db.busy!.complete();
    await settle();

    expect(savedLines(), unorderedEquals([1, 2]));
  });

  test('Erasing a line that is still being saved removes it', () async {
    db.busy = Completer();
    final line = drawing(1);
    final drawings = [line];
    notes.saveNote(line);
    notes.deleteDrawings(drawings.where((d) => true));
    drawings.clear(); // the map reloads its list in the meantime
    await settle();
    db.busy!.complete();
    await settle();

    expect(savedLines(), isEmpty);
  });
}

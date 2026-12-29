import 'package:drift/drift.dart';
import 'package:mai_hub_client/mai_hub_client.dart';

import '../data/app_database.dart';
import '../data/hub_triggers.dart';
import 'hub_records.dart';

/// Brücke zwischen [HubSync] und der drift-Datenbank (CLIENT-GUIDE § 5).
///
/// Ein Budget-Space (persönlich oder Familie) trägt die Budget-Tabellen, der
/// `hub`-Space die Profile und den Familiennamen. Welcher Space welche Rolle
/// hat, steht in [HubConfig] (`budget_space_id`, `profile_space_id`).
class DriftHubAdapter implements HubSyncAdapter {
  DriftHubAdapter(this.db, {required this.clock, required this.deviceId});

  final AppDatabase db;
  final Hlc clock;

  /// Gerät dieses Kontos (`dev_…`), für `hub_node`.
  final String Function() deviceId;

  /// Höchster gespeicherter Zeitstempel — Startwert der Uhr nach dem Neustart.
  static Future<int> maxStoredHlc(AppDatabase db) async {
    var best = 0;
    for (final t in hubSyncedTables) {
      final row = await db
          .customSelect('SELECT MAX(hub_hlc) AS m FROM $t')
          .getSingle();
      final m = row.read<int?>('m') ?? 0;
      if (m > best) best = m;
    }
    return best;
  }

  /// Lokale Änderungen ohne Zeitstempel stempeln (Trigger setzt `-1`).
  Future<int> stampPending() async {
    var count = 0;
    for (final t in hubSyncedTables) {
      count += await db.customUpdate(
        'UPDATE $t SET hub_hlc = ?, hub_node = ?, hub_dirty = 1 '
        'WHERE hub_hlc IS NULL OR hub_hlc < 0',
        variables: [Variable.withInt(clock.next()), Variable(deviceId())],
      );
    }
    return count;
  }

  Future<HubConfigData> _config() =>
      (db.select(db.hubConfig)..where((t) => t.id.equals(1))).getSingle();

  /// Sammlungen eines Space (leer, wenn der Space keine Rolle hat).
  Future<List<String>> _collections(String spaceId) async {
    final c = await _config();
    if (spaceId == c.budgetSpaceId) return HubRecords.budgetCollections;
    if (spaceId == c.profileSpaceId) {
      return const [HubRecords.profileCollection];
    }
    return const [];
  }

  Future<bool> _isHubSpace(String spaceId) async =>
      (await _config()).profileSpaceId == spaceId;

  TableInfo<Table, dynamic> _table(String name) =>
      db.allTables.firstWhere((t) => t.actualTableName == name)
          as TableInfo<Table, dynamic>;

  /// Primärschlüssel als SQL-Wert (Einstellungen: Ganzzahl 1).
  Variable<Object> _key(String collection, String key) =>
      collection == 'app_settings'
      ? Variable<int>(int.tryParse(key) ?? 1)
      : Variable<String>(key);

  @override
  Future<int> cursor(String spaceId) async {
    final row = await (db.select(
      db.hubSpaceState,
    )..where((t) => t.spaceId.equals(spaceId))).getSingleOrNull();
    return row?.cursor ?? 0;
  }

  @override
  Future<void> saveCursor(String spaceId, int cursor) => db
      .into(db.hubSpaceState)
      .insertOnConflictUpdate(
        HubSpaceStateCompanion.insert(spaceId: spaceId, cursor: Value(cursor)),
      );

  @override
  Future<List<LocalRecord>> pending(String spaceId) async {
    await stampPending();
    final out = <LocalRecord>[];
    for (final name in await _collections(spaceId)) {
      final table = _table(name);
      final rows = await db
          .customSelect(
            'SELECT * FROM $name WHERE hub_dirty = 1',
            readsFrom: {table},
          )
          .get();
      for (final r in rows) {
        final row = table.map(r.data) as Object;
        final archived = r.data['archived_at'] != null;
        // Profile werden beim Archivieren als Grabstein gelöscht; Budgetzeilen
        // tragen `archivedAt` im Inhalt (weich gelöscht, wiederherstellbar).
        final deleted = name == HubRecords.profileCollection && archived;
        out.add(
          LocalRecord(
            collection: HubRecords.remoteName(name),
            key: '${r.data['id']}',
            hlc: r.read<int>('hub_hlc'),
            baseRev: r.read<int?>('hub_rev') ?? 0,
            deleted: deleted,
            data: deleted ? const {} : HubRecords.encode(row),
          ),
        );
      }
    }
    if (await _isHubSpace(spaceId)) {
      final c = await _config();
      if (c.familyNameDirty && c.familyName != null) {
        out.add(
          LocalRecord(
            collection: 'family',
            key: 'main',
            hlc: c.familyNameHlc ?? clock.next(),
            baseRev: c.familyNameRev,
            data: {'name': c.familyName},
          ),
        );
      }
    }
    return out;
  }

  @override
  Future<LocalVersion?> localVersion(
    String spaceId,
    String collection,
    String key,
  ) async {
    final hubSpace = await _isHubSpace(spaceId);
    if (hubSpace && collection == 'family' && key == 'main') {
      final c = await _config();
      if (c.familyNameHlc == null) return null;
      return LocalVersion(c.familyNameHlc!, c.familyNameNode ?? '');
    }
    final name = HubRecords.localName(collection, hubSpace: hubSpace);
    if (name == null) return null;
    final row = await db
        .customSelect(
          'SELECT hub_hlc, hub_node FROM $name WHERE id = ?',
          variables: [_key(name, key)],
        )
        .getSingleOrNull();
    if (row == null) return null;
    return LocalVersion(
      row.read<int?>('hub_hlc') ?? 0,
      row.read<String?>('hub_node') ?? '',
    );
  }

  @override
  Future<void> applyRemote(
    String spaceId,
    RemoteRecord r, {
    required bool apply,
  }) async {
    final hubSpace = await _isHubSpace(spaceId);
    if (hubSpace && r.collection == 'family' && r.key == 'main') {
      await (db.update(db.hubConfig)..where((t) => t.id.equals(1))).write(
        HubConfigCompanion(
          familyNameRev: Value(r.rev),
          familyName: apply
              ? Value(r.data['name'] as String?)
              : const Value.absent(),
          familyNameHlc: apply ? Value(r.hlc) : const Value.absent(),
          familyNameNode: apply ? Value(r.node) : const Value.absent(),
          familyNameDirty: apply ? const Value(false) : const Value.absent(),
        ),
      );
      return;
    }
    final name = HubRecords.localName(r.collection, hubSpace: hubSpace);
    if (name == null) return; // fremde Sammlung (z. B. `diet`) — nicht unsere
    final key = _key(name, r.key);
    if (!apply) {
      // Nur die Basis-Revision merken. Bedingt schreiben, damit der Trigger
      // nicht feuert (unveränderte hub-Spalten = „lokale Änderung“).
      await db.customUpdate(
        'UPDATE $name SET hub_rev = ? WHERE id = ? AND hub_rev IS NOT ?',
        variables: [Variable.withInt(r.rev), key, Variable.withInt(r.rev)],
      );
      return;
    }
    final table = _table(name);
    final existing = await db
        .customSelect(
          'SELECT * FROM $name WHERE id = ?',
          variables: [key],
          readsFrom: {table},
        )
        .getSingleOrNull();
    Map<String, dynamic>? local;
    if (existing != null) {
      final row = table.map(existing.data);
      local = (row as DataClass).toJson();
    }
    final insertable = HubRecords.decode(
      db,
      name,
      r.key,
      r.data,
      local: local,
      hlc: r.hlc,
      rev: r.rev,
      node: r.node,
      deleted: r.deleted,
    );
    if (insertable == null) {
      // Nicht lesbar: Basis merken, damit unser Stand beim nächsten Hochladen
      // nicht als Konflikt endet.
      await db.customUpdate(
        'UPDATE $name SET hub_rev = ? WHERE id = ? AND hub_rev IS NOT ?',
        variables: [Variable.withInt(r.rev), key, Variable.withInt(r.rev)],
      );
      return;
    }
    await db.into(table).insertOnConflictUpdate(insertable);
  }

  @override
  Future<void> markPushed(
    String spaceId,
    String collection,
    String key,
    int rev,
    int hlc,
  ) async {
    final hubSpace = await _isHubSpace(spaceId);
    if (hubSpace && collection == 'family' && key == 'main') {
      final c = await _config();
      await (db.update(db.hubConfig)..where((t) => t.id.equals(1))).write(
        HubConfigCompanion(
          familyNameRev: Value(rev),
          familyNameHlc: Value(hlc),
          familyNameNode: Value(deviceId()),
          familyNameDirty: Value(
            c.familyNameHlc != null && c.familyNameHlc != hlc,
          ),
        ),
      );
      return;
    }
    final name = HubRecords.localName(collection, hubSpace: hubSpace);
    if (name == null) return;
    // Die neue Revision unterscheidet sich immer von der alten → kein Trigger.
    await db.customUpdate(
      'UPDATE $name SET hub_rev = ?, hub_node = ?, '
      'hub_dirty = CASE WHEN hub_hlc = ? THEN 0 ELSE hub_dirty END '
      'WHERE id = ?',
      variables: [
        Variable.withInt(rev),
        Variable(deviceId()),
        Variable.withInt(hlc),
        _key(name, key),
      ],
      updates: {_table(name)},
    );
  }

  /// Neuer Space für eine Rolle (z. B. Budget nun mit der Familie geteilt):
  /// alle Zeilen erneut hochladen, alte Revisionen gelten nicht mehr.
  Future<void> resetRole({required bool profiles}) async {
    final tables = profiles
        ? const [HubRecords.profileCollection]
        : HubRecords.budgetCollections;
    for (final t in tables) {
      await db.customUpdate(
        'UPDATE $t SET hub_rev = 0, hub_dirty = 1, '
        'hub_hlc = CASE WHEN hub_hlc > 0 THEN hub_hlc ELSE ? END',
        variables: [Variable.withInt(clock.next())],
      );
    }
    if (profiles) {
      await (db.update(db.hubConfig)..where((t) => t.id.equals(1))).write(
        HubConfigCompanion(
          familyNameRev: const Value(0),
          familyNameDirty: Value((await _config()).familyName != null),
        ),
      );
    }
  }
}

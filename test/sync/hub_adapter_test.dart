import 'dart:convert';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mai_budget_planer/data/app_database.dart';
import 'package:mai_budget_planer/data/repositories/household_repository.dart';
import 'package:mai_budget_planer/data/repositories/profile_repository.dart';
import 'package:mai_budget_planer/sync/drift_hub_adapter.dart';
import 'package:mai_budget_planer/sync/hub_records.dart';
import 'package:mai_budget_planer/sync/hub_service.dart';
import 'package:mai_hub_client/mai_hub_client.dart';

/// Abgleich-Logik ohne Server: Trigger, Stempel, Hochladen, Übernehmen.
void main() {
  late AppDatabase db;
  late DriftHubAdapter adapter;
  const budgetSpace = 'spc_budget', hubSpace = 'spc_hub';

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.customSelect('SELECT 1').get();
    await (db.update(db.hubConfig)..where((t) => t.id.equals(1))).write(
      const HubConfigCompanion(
        budgetSpaceId: Value(budgetSpace),
        profileSpaceId: Value(hubSpace),
      ),
    );
    adapter = DriftHubAdapter(db, clock: Hlc(), deviceId: () => 'dev_a');
  });
  tearDown(() => db.close());

  Future<Map<String, Object?>> hubCols(String table, String id) async =>
      (await db
              .customSelect(
                'SELECT hub_hlc, hub_rev, hub_dirty, hub_node FROM $table '
                'WHERE id = ?',
                variables: [Variable(id)],
              )
              .getSingle())
          .data;

  Future<void> pushAll(String space) async {
    var rev = 100;
    for (final r in await adapter.pending(space)) {
      final table = HubRecords.localName(
        r.collection,
        hubSpace: space == hubSpace,
      )!;
      await adapter.markPushed(space, r.collection, r.key, rev++, r.hlc);
      expect(table, isNotEmpty);
    }
  }

  test('local changes are marked, stamped and cleared after upload', () async {
    final id = await HouseholdRepository(db).addPerson('Alex');
    expect((await hubCols('persons', id))['hub_hlc'], -1);
    final pending = await adapter.pending(budgetSpace);
    final person = pending.singleWhere((r) => r.collection == 'persons');
    expect(person.hlc, greaterThan(0));
    expect(person.data['name'], 'Alex');
    expect(person.data.keys, isNot(contains('hubHlc')));
    // Kategorien und Budgetregel gehören zum Budget-Space.
    expect(
      pending.map((r) => r.collection),
      containsAll(['categories', 'app_settings']),
    );
    expect(
      pending.where((r) => r.collection == 'app_settings').single.data.keys,
      unorderedEquals(['ruleNeeds', 'ruleWants', 'ruleSavings', 'splitMode']),
    );

    await pushAll(budgetSpace);
    expect(await adapter.pending(budgetSpace), isEmpty);
    expect((await hubCols('persons', id))['hub_dirty'], 0);

    // Erneute Änderung wird wieder ausstehend.
    await HouseholdRepository(db).renamePerson(id, 'Alex B.');
    expect((await hubCols('persons', id))['hub_dirty'], 1);
  });

  test('known remote state does not bounce back as a local change', () async {
    final id = await HouseholdRepository(db).addPerson('Alex');
    await pushAll(budgetSpace);
    final cols = await hubCols('persons', id);
    // Eigenes Echo vom Server: gleicher Stand, gleiche Revision.
    await adapter.applyRemote(
      budgetSpace,
      RemoteRecord(
        collection: 'persons',
        key: id,
        hlc: cols['hub_hlc']! as int,
        node: 'dev_a',
        by: 'usr_a',
        deleted: false,
        data: const {},
        rev: cols['hub_rev']! as int,
      ),
      apply: false,
    );
    expect(await adapter.pending(budgetSpace), isEmpty);
  });

  test('remote rows are inserted, merged and soft-deleted', () async {
    final hlc = Hlc().next();
    // Unvollständiger Datensatz (älterer Stand): Standardwerte ergänzen.
    await adapter.applyRemote(
      budgetSpace,
      RemoteRecord(
        collection: 'persons',
        key: 'p_sam',
        hlc: hlc,
        node: 'dev_b',
        by: 'usr_b',
        deleted: false,
        data: const {'name': 'Sam', 'unknownField': 1},
        rev: 7,
      ),
      apply: true,
    );
    final sam = await (db.select(
      db.persons,
    )..where((t) => t.id.equals('p_sam'))).getSingle();
    expect(sam.name, 'Sam');
    expect(sam.hubDirty, isFalse);
    expect(sam.hubRev, 7);
    expect(
      await adapter.localVersion(budgetSpace, 'persons', 'p_sam'),
      isA<LocalVersion>().having((v) => v.node, 'node', 'dev_b'),
    );

    // Grabstein → weich gelöscht, nicht ausstehend.
    await adapter.applyRemote(
      budgetSpace,
      RemoteRecord(
        collection: 'persons',
        key: 'p_sam',
        hlc: hlc + 1,
        node: 'dev_b',
        by: 'usr_b',
        deleted: true,
        data: const {},
        rev: 8,
      ),
      apply: true,
    );
    final gone = await (db.select(
      db.persons,
    )..where((t) => t.id.equals('p_sam'))).getSingle();
    expect(gone.archivedAt, isNotNull);
    expect(gone.name, 'Sam');
    expect(gone.hubDirty, isFalse);

    // Fremde Sammlungen werden ignoriert.
    await adapter.applyRemote(
      budgetSpace,
      RemoteRecord(
        collection: 'transactions',
        key: 'x',
        hlc: hlc,
        node: 'dev_b',
        by: 'usr_b',
        deleted: false,
        data: const {},
        rev: 9,
      ),
      apply: true,
    );
  });

  test('profiles use the shared hub format and keep foreign fields', () async {
    final repo = ProfileRepository(db);
    final id = await repo.add('Alex Beispiel', colorIndex: 2);
    final pending = await adapter.pending(hubSpace);
    final rec = pending.single;
    expect(rec.collection, 'profile');
    expect(rec.data['name'], 'Alex Beispiel');
    expect(rec.data['short'], 'AB');
    expect(rec.data['kind'], 'adult');
    expect(HubRecords.colorIndexOf(rec.data['color']), 2);
    // Budget-Space sieht keine Profile.
    expect(
      (await adapter.pending(budgetSpace))
          .where((r) => r.collection == 'profile'),
      isEmpty,
    );

    // Fremde App ergänzt ein Feld; es bleibt beim nächsten Hochladen erhalten.
    await adapter.applyRemote(
      hubSpace,
      RemoteRecord(
        collection: 'profile',
        key: id,
        hlc: Hlc().next() + 1000000,
        node: 'dev_b',
        by: 'usr_b',
        deleted: false,
        rev: 3,
        data: const {
          'name': 'Alex',
          'kind': 'adult',
          'color': '#3F7CAC',
          'avatar_blob': 'blob1',
        },
      ),
      apply: true,
    );
    final p = (await repo.profiles()).single;
    expect(p.name, 'Alex');
    expect(jsonDecode(p.hubExtra!)['avatar_blob'], 'blob1');
    await repo.update(
      id,
      name: 'Alex B',
      colorIndex: 0,
      kind: ProfileKind.adult,
    );
    final again = (await adapter.pending(hubSpace)).single;
    expect(again.data['avatar_blob'], 'blob1');
    expect(again.data['name'], 'Alex B');

    // Archivieren = Grabstein im hub-Space.
    await repo.archive(id);
    expect((await adapter.pending(hubSpace)).single.deleted, isTrue);
  });

  test('family name travels as family/main in the hub space', () async {
    await (db.update(db.hubConfig)..where((t) => t.id.equals(1))).write(
      const HubConfigCompanion(
        familyName: Value('Familie Beispiel'),
        familyNameHlc: Value(5),
        familyNameDirty: Value(true),
      ),
    );
    final rec = (await adapter.pending(hubSpace))
        .singleWhere((r) => r.collection == 'family');
    expect(rec.key, 'main');
    expect(rec.data['name'], 'Familie Beispiel');
    await adapter.markPushed(hubSpace, 'family', 'main', 4, 5);
    expect(
      (await adapter.pending(hubSpace)).where((r) => r.collection == 'family'),
      isEmpty,
    );
  });

  test('server address must be https, except on this device', () {
    expect(
      HubService.normalizeServer('hub.example.org/'),
      'https://hub.example.org',
    );
    expect(
      HubService.normalizeServer('http://localhost:8080'),
      'http://localhost:8080',
    );
    expect(
      () => HubService.normalizeServer('http://192.168.1.10:8080'),
      throwsA(
        isA<HubSetupException>().having((e) => e.reason, 'reason', 'insecure'),
      ),
    );
  });

  test(
    'onboarding creates my own profile linked to the first person',
    () async {
      await HouseholdRepository(db).setUpHousehold(
        [(name: 'Alex', netCents: 1), (name: 'Sam', netCents: 1)],
        mainAccountName: (n) => 'Giro $n',
        incomeLabel: 'Gehalt',
      );
      final settings = await db.select(db.appSettings).getSingle();
      final profiles = await ProfileRepository(db).profiles();
      expect(profiles.single.name, 'Alex');
      expect(settings.activeProfileId, profiles.single.id);
      final alex = (await db.select(db.persons).get()).firstWhere(
        (p) => p.name == 'Alex',
      );
      expect(alex.profileId, profiles.single.id);
    },
  );
}

// Ende-zu-Ende gegen einen echten Mai Hub (nicht in der CI):
//   cd app-hub/server && HUB_ADDR=127.0.0.1:8099 HUB_DATA_DIR=/tmp/hub \
//     HUB_SETUP_CODE=dev go run ./cmd/mai-hub
//   HUB_E2E_URL=http://127.0.0.1:8099 HUB_E2E_SETUP=dev \
//     flutter test test/sync/hub_e2e_test.dart
import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mai_budget_planer/data/app_database.dart';
import 'package:mai_budget_planer/data/repositories/budget_repository.dart';
import 'package:mai_budget_planer/data/repositories/household_repository.dart';
import 'package:mai_budget_planer/data/repositories/profile_repository.dart';
import 'package:mai_budget_planer/domain/budget_ai.dart';
import 'package:mai_budget_planer/sync/hub_service.dart';

void main() {
  final url = Platform.environment['HUB_E2E_URL'];
  final setup = Platform.environment['HUB_E2E_SETUP'];

  setUpAll(() {
    HttpOverrides.global = null; // echtes Netz nur hier
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  Future<(AppDatabase, HubService)> device(String name) async {
    final db = AppDatabase(NativeDatabase.memory());
    await HouseholdRepository(db).setUpHousehold(
      [(name: name, netCents: 300000)],
      mainAccountName: (n) => 'Giro $n',
      incomeLabel: 'Gehalt',
    );
    final hub = HubService(db);
    await hub.load();
    addTearDown(() async {
      hub.dispose();
      await db.close();
    });
    return (db, hub);
  }

  test('zwei Familienmitglieder teilen ein Budget verschlüsselt', () async {
    final suffix = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final (aDb, alex) = await device('Alex');
    final info = await alex.checkServer(url!);
    await alex.register(
      server: url,
      handle: 'alex$suffix',
      setupCode: info['needs_setup'] == true ? setup : null,
    );
    await alex.sync();
    expect(alex.lastError, isNull);
    await alex.createFamily('Familie Beispiel');
    await alex.setShareWithFamily(true);
    expect(alex.lastError, isNull);
    final invite = await alex.createInvite();

    final (sDb, sam) = await device('Sam');
    await sam.register(server: url, handle: 'sam$suffix', inviteLink: invite);
    await sam.setShareWithFamily(true);
    expect(sam.config!.familyName, 'Familie Beispiel');
    // Sam wartet, bis Alex die Schlüssel verpackt hat.
    expect(sam.status, HubStatus.waitingForKeys);
    await alex.sync();
    await sam.sync();
    expect(sam.lastError, isNull);
    expect(sam.status, HubStatus.idle);

    // Alex' Posten kommt bei Sam an.
    final cat = (await aDb.select(aDb.categories).get()).first;
    final itemId = await BudgetRepository(aDb).saveItem(
      BudgetItemsCompanion(
        categoryId: Value(cat.id),
        label: const Value('Miete'),
        amountCents: const Value(90000),
      ),
    );
    await alex.sync();
    await sam.sync();
    final seen = await BudgetRepository(sDb).item(itemId);
    expect(seen?.label, 'Miete');
    expect(seen?.amountCents, 90000);

    // Beide Personen und Profile sind auf beiden Geräten.
    final persons = await sDb.select(sDb.persons).get();
    expect(persons.map((p) => p.name).toSet(), {'Alex', 'Sam'});
    await alex.sync();
    final profiles = await ProfileRepository(aDb).profiles();
    expect(profiles.map((p) => p.name).toSet(), {'Alex', 'Sam'});
    expect(profiles.every((p) => p.userId != null), isTrue);

    // Sam ändert, Alex übernimmt; nichts bleibt ausstehend.
    await BudgetRepository(sDb).saveItem(
      BudgetItemsCompanion(id: Value(itemId), amountCents: const Value(95000)),
    );
    await sam.sync();
    await alex.sync();
    expect((await BudgetRepository(aDb).item(itemId))?.amountCents, 95000);
    final dirty = await aDb
        .customSelect(
          'SELECT COUNT(*) AS n FROM budget_items WHERE hub_dirty = 1',
        )
        .getSingle();
    expect(dirty.read<int>('n'), 0);

    // Budgetregel wird geteilt.
    await (aDb.update(aDb.appSettings)..where((t) => t.id.equals(1))).write(
      const AppSettingsCompanion(ruleNeeds: Value(60), ruleWants: Value(20)),
    );
    await alex.sync();
    await sam.sync();
    final rule = await sDb.select(sDb.appSettings).getSingle();
    expect((rule.ruleNeeds, rule.ruleWants), (60, 20));

    // Archivieren (weich löschen) kommt an.
    await BudgetRepository(aDb).archiveItem(itemId);
    await alex.sync();
    await sam.sync();
    expect((await BudgetRepository(sDb).item(itemId))?.archivedAt, isNotNull);

    // KI über das Gateway: erst nach Freigabe durch den Admin und Schalter.
    expect(await sam.aiAvailable(), isFalse);
    await alex.setFamilyAi(true);
    await sam.setAiEnabled(true);
    await sam.sync(); // Familien-Einstellungen neu laden
    final aiOk = await sam.aiAvailable();
    // HUB_E2E_AI=1: Server mit KI (z. B. Ollama-Attrappe) — dann Pflicht.
    if (Platform.environment['HUB_E2E_AI'] == '1') expect(aiOk, isTrue);
    if (aiOk) {
      final cats = await sDb.select(sDb.categories).get();
      final raw = await sam.aiChat(
        BudgetAi.categoryMessages(label: 'Streamingdienst', categories: cats),
        format: BudgetAi.categorySchema,
      );
      final suggestion = BudgetAi.parseCategory(raw, cats);
      expect(suggestion?.category.id, 'cat_${CategoryKey.subscriptions}');
    } else {
      markTestSkipped('KI auf dem Testserver nicht aktiv');
    }
  }, skip: url == null ? 'HUB_E2E_URL nicht gesetzt' : false);
}

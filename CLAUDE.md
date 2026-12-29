# Mai Budget Planer — Hinweise für Änderungen

Lokaler, verschlüsselter Budgetplaner (Flutter, Android). Gleiche Prinzipien
und gleicher Stack wie Mai Doctor Hub. UI Deutsch/Englisch nach Systemsprache.

## Datenschutz (Pflicht)

- **Keine echten Finanzdaten ins Repo** — keine Tabellen, Exporte,
  Sicherungen, Screenshots mit echten Zahlen. Testdaten sind frei erfunden
  (Beispielhaushalt „Alex“/„Sam“). `.gitignore` blockt `*.xlsx`, `*.csv`,
  `*.maibudget` usw. — nicht aufweichen.
- INTERNET nur für den optionalen Familienserver (Mai Hub, `lib/sync/`):
  Verbindungen ausschließlich zur eingetragenen Adresse, nur HTTPS
  (`network_security_config.xml`, Ausnahme localhost/Emulator), ohne Server
  kein Netzverkehr. Uhr-App ohne INTERNET (CI prüft). Kein Android-Backup
  (`allowBackup=false`, `data_extraction_rules.xml`), keine Analytics.
- Hub-Anmeldung (`hub_config.account`, private Schlüssel) nie in Sicherungen
  oder Logs. KI nur auf Tippen, Standard aus; an die KI nur Summen bzw. die
  Postenbezeichnung, nie Namen, Notizen, Vertrags- oder Telefonnummern
  (`lib/domain/budget_ai.dart`, Test `budget_ai_test.dart`).

## Rückwärtskompatibilität (sobald es echte Nutzer gibt)

- **Datenbank (drift, `lib/data/app_database.dart`)**
  - Nur additive Migrationen: neue Tabellen, neue Spalten *nullable oder mit
    Default*. Niemals Spalten/Tabellen löschen, umbenennen oder Typ ändern.
  - Jede Änderung: `schemaVersion` +1 und ein eigener Block `if (from < n)`
    in `onUpgrade` (strikt aufsteigend, alte Blöcke nie ändern).
  - Vor der Änderung das alte Schema als `test/migrations/v<alt>.sql`
    sichern (= `test/schema/current.sql`) und einen Migrationstest
    `v<alt> → v<neu>` mit Bestandsdaten ergänzen.
  - Enums (`intEnum`) nur am Ende erweitern — gespeichert wird der Index.
  - `CategoryKey`-Werte nie umbenennen (Regeln in `insights.dart` hängen dran).
  - Danach: `dart run build_runner build --delete-conflicting-outputs` und
    `UPDATE_SCHEMA=1 flutter test test/schema_contract_test.dart`.
- **Familienserver (`lib/sync/`, Protokoll in `mai-space/app-hub`)** —
  Sammlungsnamen = Tabellennamen, nie umbenennen; Profile heißen dort
  `profile` (gemeinsamer `hub`-Space). Inhalt `d` = `toJson()` ohne `hub_*`;
  neue Spalten brauchen Defaults, damit ältere Stände lesbar bleiben.
  Lokale Änderungen markiert der Trigger aus `hub_triggers.dart`; der
  Abgleich ändert immer eine `hub_*`-Spalte (sonst Ping-Pong). Neue geteilte
  Tabellen: `with HubSynced`, in `hubSyncedTables` und
  `HubRecords.budgetCollections` aufnehmen.
- **Sicherungen (`packages/mai_backup_format`, `backup_service_io.dart`)** —
  ältere Sicherungen müssen wiederherstellbar bleiben (Restore migriert).
  Manifest nur erweitern; `app` bleibt `mai_budget_planer`.
- **Uhr (Wear OS, `android/wear`)** — Pfade/Schlüssel in
  `widget/shared/WatchProtocol.kt` nie ändern (Handy und Uhr können
  verschiedene Versionen haben); der Widget-Stand (`widgetPayload`, v1)
  wird nur erweitert. `widget/shared/` bleibt frei von App-Abhängigkeiten,
  weil das Modul `wear` den Ordner mitkompiliert.
- **Beträge** immer als `int` Cent speichern; Umrechnung auf Monat nur in
  `domain/budget.dart` (`monthlyOf`).
- **Mai Launcher (`SummaryProvider`, Authority `space.mai.mai_budget_planer.summary`, Spalte
  `json`)** — liefert den Widget-Stand nur an `space.mai.*`-Apps mit gleicher
  Signatur. Authority, Spalte und Stand-Format nie ändern (nur erweitern);
  der Launcher kann eine ältere oder neuere Version sein.

## Arbeitsweise

- Rechenlogik und Tipps sind reines Dart (`lib/domain/`) und vollständig
  getestet — neue Regeln immer mit Test in `test/insights_test.dart`.
- Strings: `lib/l10n/parts/<bereich>.<de|en>.json` (neue Schlüssel anhängen),
  dann `python3 tool/merge_arb.py && flutter gen-l10n`.
- Prüfen vor jedem Commit: `flutter analyze` (sauber) und `flutter test`
  (komplett grün); bei Änderungen an `packages/mai_backup_format` dort
  `dart analyze --fatal-infos && dart test`.
- Kein `dart format` auf ganze bestehende Dateien (erzeugt fremde Diffs).
- Kommentare im Code auf Deutsch.

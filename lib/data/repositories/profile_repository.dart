import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../app_database.dart';

const _uuid = Uuid();

/// Nutzerprofile („Für wen?“), gemeinsam mit den anderen Mai-Apps.
class ProfileRepository {
  ProfileRepository(this._db);

  final AppDatabase _db;

  SimpleSelectStatement<$ProfilesTable, Profile> get _active =>
      _db.select(_db.profiles)
        ..where((t) => t.archivedAt.isNull())
        ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]);

  Future<List<Profile>> profiles() => _active.get();

  Stream<List<Profile>> watch() => _active.watch();

  Future<String> add(
    String name, {
    int? colorIndex,
    ProfileKind kind = ProfileKind.adult,
    int? birthYear,
  }) async {
    final now = DateTime.now();
    final count = (await profiles()).length;
    final id = _uuid.v4();
    await _db
        .into(_db.profiles)
        .insert(
          ProfilesCompanion.insert(
            id: id,
            name: name.trim(),
            short: Value(initialsOf(name)),
            colorIndex: Value(colorIndex ?? count),
            kind: Value(kind),
            birthYear: Value(birthYear),
            createdAt: now,
            updatedAt: now,
          ),
        );
    return id;
  }

  Future<void> update(
    String id, {
    required String name,
    required int colorIndex,
    required ProfileKind kind,
    int? birthYear,
  }) => (_db.update(_db.profiles)..where((t) => t.id.equals(id))).write(
    ProfilesCompanion(
      name: Value(name.trim()),
      short: Value(initialsOf(name)),
      colorIndex: Value(colorIndex),
      kind: Value(kind),
      birthYear: Value(birthYear),
      updatedAt: Value(DateTime.now()),
    ),
  );

  /// Archiviert das Profil; Personen verlieren die Verknüpfung.
  Future<void> archive(String id) => _db.transaction(() async {
    await (_db.update(_db.profiles)..where((t) => t.id.equals(id))).write(
      ProfilesCompanion(archivedAt: Value(DateTime.now())),
    );
    await (_db.update(_db.persons)..where((t) => t.profileId.equals(id))).write(
      const PersonsCompanion(profileId: Value(null)),
    );
  });

  /// Eigenes Profil auf diesem Gerät.
  Future<void> setActive(String id) =>
      (_db.update(_db.appSettings)..where((t) => t.id.equals(1))).write(
        AppSettingsCompanion(activeProfileId: Value(id)),
      );

  /// Person mit einem Profil verknüpfen (oder lösen mit `null`). Ein Profil
  /// gehört höchstens zu einer Person.
  Future<void> linkPerson(String personId, String? profileId) =>
      _db.transaction(() async {
        if (profileId != null) {
          await (_db.update(_db.persons)..where(
                (t) =>
                    t.profileId.equals(profileId) & t.id.equals(personId).not(),
              ))
              .write(const PersonsCompanion(profileId: Value(null)));
        }
        await (_db.update(_db.persons)..where((t) => t.id.equals(personId)))
            .write(PersonsCompanion(profileId: Value(profileId)));
      });

  /// Erstes Profil („Ich“) anlegen, falls es keines gibt; mit der ersten
  /// Person verknüpfen. Liefert die Profil-ID.
  Future<String> ensureOwnProfile(String name, {String? personId}) =>
      _db.transaction(() async {
        final settings = await (_db.select(
          _db.appSettings,
        )..where((t) => t.id.equals(1))).getSingle();
        final existing = settings.activeProfileId;
        if (existing != null) return existing;
        final id = await add(name, colorIndex: 0);
        await setActive(id);
        if (personId != null) await linkPerson(personId, id);
        return id;
      });
}

/// Initialen für Avatare („Alex Beispiel“ → „AB“, „Sam“ → „S“).
String initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
  final letters = parts.take(2).map((p) => p.characters.first.toUpperCase());
  return letters.join();
}

extension on String {
  Iterable<String> get characters => runes.map(String.fromCharCode);
}

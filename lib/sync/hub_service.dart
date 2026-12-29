import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:mai_hub_client/mai_hub_client.dart';

import '../data/app_database.dart';
import '../data/hub_triggers.dart';
import 'drift_hub_adapter.dart';

/// App-Namensraum des Budgets auf dem Familienserver (Protokoll § 8).
const hubAppId = 'budget';

enum HubStatus {
  /// Nicht verbunden — die App arbeitet rein lokal.
  off,

  /// Verbunden, nichts zu tun.
  idle,
  syncing,

  /// Verbunden, aber noch kein Schlüssel für einen Space (frisch beigetreten).
  waitingForKeys,

  /// Server nicht erreichbar (Netz).
  offline,
  error,
}

/// Fehler bei der Einrichtung, mit Grund für die Oberfläche.
class HubSetupException implements Exception {
  const HubSetupException(this.reason, [this.detail = '']);

  /// `insecure`, `unreachable`, `incompatible`, `rejected`, `invalidLink`,
  /// `identityMismatch`.
  final String reason;
  final String detail;

  @override
  String toString() => 'HubSetupException($reason: $detail)';
}

/// Verbindung zum Familienserver: Anmeldung, Familie, Abgleich, KI.
///
/// Ohne eingetragenen Server baut die App keinerlei Netzverbindung auf.
/// Verbindungen gehen nur an die vom Nutzer eingetragene Adresse.
class HubService extends ChangeNotifier {
  HubService(this.db, {this.client, this.deviceName = 'Budget'});

  final AppDatabase db;

  /// HTTP-Client (Tests); sonst ein Standard-Client je Anfrage.
  final http.Client? client;
  final String deviceName;

  HubAccount? _account;
  HubApi? _api;
  DriftHubAdapter? _adapter;
  final Hlc clock = Hlc();
  HubConfigData? _config;

  HubStatus status = HubStatus.off;
  String? lastError;
  List<Map<String, dynamic>> families = const [];

  Timer? _periodic;
  Timer? _debounce;
  StreamSubscription<void>? _changes;
  AppLifecycleListener? _lifecycle;
  bool _again = false;
  Completer<void>? _running;

  HubAccount? get account => _account;
  bool get connected => _account != null;
  HubConfigData? get config => _config;
  String? get familyId => _config?.familyId;
  bool get shareWithFamily => _config?.shareWithFamily ?? false;
  bool get aiEnabled => _config?.aiEnabled ?? false;
  DateTime? get lastSyncAt => _config?.lastSyncAt;

  Map<String, dynamic>? get family {
    for (final f in families) {
      if (f['family_id'] == familyId) return f;
    }
    return null;
  }

  bool get isFamilyAdmin => family?['role'] == 'admin';

  /// KI für Budget in der Familie freigegeben (Admin-Einstellung).
  bool get familyAllowsAi {
    final apps = (family?['settings'] as Map?)?['ai_apps'];
    return apps is List && (apps.contains(hubAppId) || apps.contains('*'));
  }

  /// Gespeicherten Stand laden; bei bestehender Anmeldung Abgleich starten.
  Future<void> load() async {
    _config = await _readConfig();
    clock.observe(await DriftHubAdapter.maxStoredHlc(db));
    final raw = _config?.account;
    if (raw != null) {
      try {
        await _attach(await HubAccount.decode(raw));
      } catch (e) {
        debugPrint('Hub-Anmeldung nicht lesbar: $e');
      }
    }
    notifyListeners();
  }

  Future<HubConfigData> _readConfig() async {
    await db.customStatement(
      'INSERT OR IGNORE INTO hub_config (id) VALUES (1)',
    );
    return (db.select(db.hubConfig)..where((t) => t.id.equals(1))).getSingle();
  }

  Future<void> _writeConfig(HubConfigCompanion values) async {
    await (db.update(db.hubConfig)..where((t) => t.id.equals(1))).write(values);
    _config = await _readConfig();
  }

  Future<void> _attach(HubAccount account) async {
    _account = account;
    _api = HubApi(account, client: client);
    _adapter = DriftHubAdapter(
      db,
      clock: clock,
      deviceId: () => account.deviceId,
    );
    status = HubStatus.idle;
    _periodic?.cancel();
    _periodic = Timer.periodic(const Duration(minutes: 15), (_) => sync());
    _changes?.cancel();
    _changes = db
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            for (final t in db.allTables)
              if (hubSyncedTables.contains(t.actualTableName)) t,
          ]),
        )
        .listen((_) => _scheduleSync());
    _lifecycle ??= AppLifecycleListener(onResume: () => sync());
    unawaited(sync());
  }

  Future<void> _saveAccount() =>
      _writeConfig(HubConfigCompanion(account: Value(_account!.encode())));

  /// Nach lokalen Änderungen entprellt abgleichen (~2 s).
  void _scheduleSync() {
    if (!connected) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () async {
      if (await _hasPending()) unawaited(sync());
    });
  }

  Future<bool> _hasPending() async {
    for (final t in hubSyncedTables) {
      final r = await db
          .customSelect(
            'SELECT 1 FROM $t WHERE hub_dirty = 1 OR hub_hlc < 0 LIMIT 1',
          )
          .getSingleOrNull();
      if (r != null) return true;
    }
    return false;
  }

  // --- Einrichtung -----------------------------------------------------------

  /// Adresse normalisieren und prüfen: nur HTTPS (Ausnahme: dieses Gerät /
  /// Emulator für Tests).
  static String normalizeServer(String input) {
    var s = input.trim();
    if (!s.contains('://')) s = 'https://$s';
    final uri = Uri.tryParse(s);
    if (uri == null || uri.host.isEmpty) {
      throw const HubSetupException('unreachable', 'Ungültige Adresse');
    }
    const local = {'localhost', '127.0.0.1', '10.0.2.2'};
    if (uri.scheme != 'https' &&
        !(uri.scheme == 'http' && local.contains(uri.host))) {
      throw const HubSetupException('insecure');
    }
    return s.replaceAll(RegExp(r'/+$'), '');
  }

  /// Serverinfo abrufen und Version prüfen.
  Future<Map<String, dynamic>> checkServer(String server) async {
    final url = normalizeServer(server);
    final Map<String, dynamic> info;
    try {
      info = await HubApi.info(url, client: client);
    } on HubApiException catch (e) {
      throw HubSetupException('rejected', e.message);
    } catch (e) {
      throw HubSetupException('unreachable', '$e');
    }
    final crypto = info['crypto'];
    if (info['protocol'] != 1 ||
        crypto is! List ||
        !crypto.contains('mai-hub-1')) {
      throw const HubSetupException('incompatible');
    }
    return info;
  }

  /// Neues Konto anlegen: als erster Nutzer mit Einrichtungscode, sonst mit
  /// Einladung (Link aus dem QR-Code).
  Future<void> register({
    required String server,
    required String handle,
    String? setupCode,
    String? inviteLink,
  }) async {
    InviteLink? invite;
    if (inviteLink != null && inviteLink.trim().isNotEmpty) {
      final parsed = HubLink.tryParse(inviteLink);
      if (parsed is! InviteLink) throw const HubSetupException('invalidLink');
      invite = parsed;
      server = parsed.server;
    }
    final url = normalizeServer(server);
    await checkServer(url);
    final acc = await HubAccount.create(
      server: url,
      app: hubAppId,
      handle: handle.trim(),
      identity: await Identity.generate(),
    );
    final Map<String, dynamic> out;
    try {
      out = await HubApi.register(
        acc,
        setupCode: setupCode?.trim().isEmpty ?? true ? null : setupCode!.trim(),
        inviteCode: invite?.code,
        deviceName: deviceName,
        client: client,
      );
    } on HubApiException catch (e) {
      throw HubSetupException('rejected', e.message);
    }
    if (invite != null) {
      await _verifyInviter(acc, invite, out['families']);
      if (invite.familyName.isNotEmpty) {
        await _writeConfig(
          HubConfigCompanion(familyName: Value(invite.familyName)),
        );
      }
    }
    await _connected(acc);
  }

  /// Sicherheitscode aus der Einladung gegen die Familienmitglieder prüfen
  /// und den Einladenden als bestätigt merken.
  Future<void> _verifyInviter(
    HubAccount acc,
    InviteLink invite,
    Object? fams,
  ) async {
    if (invite.fingerprint.isEmpty || fams is! List) return;
    for (final f in fams.cast<Map>()) {
      for (final m in ((f['members'] as List?) ?? const []).cast<Map>()) {
        final idJson = m['identity'];
        if (idJson is! Map) continue;
        final id = PublicIdentity.fromJson(idJson.cast<String, dynamic>());
        if ((await id.fingerprint()).replaceAll(' ', '') ==
            invite.fingerprint) {
          acc.pin(m['user_id'] as String, id, verified: true);
          return;
        }
      }
    }
    throw const HubSetupException('identityMismatch');
  }

  /// Einladung mit bestehendem Konto annehmen.
  Future<void> acceptInvite(String link) async {
    final parsed = HubLink.tryParse(link);
    if (parsed is! InviteLink || _api == null) {
      throw const HubSetupException('invalidLink');
    }
    try {
      final fam = await _api!.acceptInvite(parsed.code);
      await _verifyInviter(_account!, parsed, [fam]);
      await _writeConfig(
        HubConfigCompanion(
          familyId: Value(fam['family_id'] as String?),
          familyName: parsed.familyName.isEmpty
              ? const Value.absent()
              : Value(parsed.familyName),
        ),
      );
      await _saveAccount();
    } on HubApiException catch (e) {
      throw HubSetupException('rejected', e.message);
    }
    unawaited(sync());
  }

  /// Mit einem Kopplungs-Link einer anderen Mai-App oder eines anderen
  /// Geräts verbinden (`maihub:1/link?…`).
  Future<void> joinWithDeviceLink(String link) async {
    final parsed = HubLink.tryParse(link);
    if (parsed is! DeviceLink) throw const HubSetupException('invalidLink');
    normalizeServer(parsed.server);
    final Map<String, dynamic> secret;
    try {
      secret = await HubApi.fetchLink(parsed, client: client);
    } on HubApiException catch (e) {
      throw HubSetupException('rejected', e.message);
    } catch (e) {
      throw HubSetupException('unreachable', '$e');
    }
    await _enrollWithSecret(parsed.server, secret);
  }

  /// Wiederherstellung mit dem Wiederherstellungsschlüssel.
  Future<void> recover({
    required String server,
    required String handle,
    required String recoveryKey,
  }) async {
    final url = normalizeServer(server);
    final Map<String, dynamic> secret;
    try {
      secret = await HubApi.recover(
        url,
        handle.trim(),
        recoveryKey,
        client: client,
      );
    } on HubApiException catch (e) {
      throw HubSetupException('rejected', e.message);
    } on FormatException catch (e) {
      throw HubSetupException('rejected', e.message);
    }
    await _enrollWithSecret(url, secret);
  }

  Future<void> _enrollWithSecret(
    String server,
    Map<String, dynamic> secret,
  ) async {
    final acc = await HubAccount.create(
      server: normalizeServer(server),
      app: hubAppId,
      handle: secret['handle'] as String,
      identity: await Identity.fromSecret(secret),
    );
    acc.userId = secret['user_id'] as String;
    try {
      await HubApi.enroll(acc, deviceName: deviceName, client: client);
    } on HubApiException catch (e) {
      throw HubSetupException('rejected', e.message);
    }
    await _connected(acc);
  }

  Future<void> _connected(HubAccount acc) async {
    await _writeConfig(
      HubConfigCompanion(
        account: Value(acc.encode()),
        budgetSpaceId: const Value(null),
        profileSpaceId: const Value(null),
        profilesMerged: const Value(false),
        lastError: const Value(null),
      ),
    );
    await db.delete(db.hubSpaceState).go();
    await _attach(acc);
    notifyListeners();
  }

  /// Wiederherstellungsschlüssel erzeugen (zum Aufschreiben).
  Future<String> setupRecovery() => _api!.setupRecovery();

  /// Link für ein weiteres Gerät oder eine andere Mai-App.
  Future<String> createDeviceLink() async =>
      (await _api!.createDeviceLink()).encode();

  Future<String> fingerprint() async =>
      _account == null ? '' : _account!.identity.public.fingerprint();

  /// Familie gründen (dieses Konto wird admin).
  Future<void> createFamily(String name) async {
    final fam = await _api!.createFamily();
    await _writeConfig(
      HubConfigCompanion(
        familyId: Value(fam['family_id'] as String?),
        familyName: Value(name.trim()),
        familyNameHlc: Value(clock.next()),
        familyNameDirty: const Value(true),
      ),
    );
    await sync();
  }

  /// Einladungs-Link (für den QR-Code), gültig 72 h, einmal nutzbar.
  Future<String> createInvite() async {
    final fid = familyId;
    if (fid == null) throw StateError('Keine Familie');
    final link = await _api!.createInvite(
      fid,
      familyName: _config?.familyName ?? '',
    );
    return link.encode();
  }

  Future<void> setShareWithFamily(bool value) async {
    await _writeConfig(HubConfigCompanion(shareWithFamily: Value(value)));
    notifyListeners();
    await sync();
  }

  Future<void> setAiEnabled(bool value) async {
    await _writeConfig(HubConfigCompanion(aiEnabled: Value(value)));
    notifyListeners();
  }

  /// Admin: KI für Budget in der Familie freigeben oder sperren.
  Future<void> setFamilyAi(bool allow) async {
    final fid = familyId;
    if (fid == null) return;
    final current =
        ((family?['settings'] as Map?)?['ai_apps'] as List? ?? const [])
            .cast<String>()
            .toSet();
    allow ? current.add(hubAppId) : current.remove(hubAppId);
    await _api!.setFamilySettings(fid, aiApps: current.toList()..sort());
    families = await _api!.families();
    notifyListeners();
  }

  /// Vom Server trennen: Anmeldung vergessen, Daten bleiben lokal.
  Future<void> disconnect() async {
    _periodic?.cancel();
    _debounce?.cancel();
    await _changes?.cancel();
    _changes = null;
    _account = null;
    _api = null;
    _adapter = null;
    families = const [];
    await _writeConfig(
      const HubConfigCompanion(
        account: Value(null),
        familyId: Value(null),
        budgetSpaceId: Value(null),
        profileSpaceId: Value(null),
        profilesMerged: Value(false),
        lastSyncAt: Value(null),
        lastError: Value(null),
        familyNameRev: Value(0),
      ),
    );
    await db.delete(db.hubSpaceState).go();
    // Beim nächsten Verbinden alles neu hochladen.
    for (final t in hubSyncedTables) {
      await db.customStatement('UPDATE $t SET hub_rev = 0, hub_dirty = 1');
    }
    status = HubStatus.off;
    lastError = null;
    notifyListeners();
  }

  // --- Abgleich --------------------------------------------------------------

  /// Abholen und hochladen. Läuft schon ein Abgleich, folgt genau einer.
  Future<void> sync() async {
    if (!connected) return;
    if (_running != null) {
      _again = true;
      return _running!.future;
    }
    final done = _running = Completer<void>();
    try {
      do {
        _again = false;
        await _syncOnce();
      } while (_again && connected);
    } finally {
      _running = null;
      done.complete();
    }
  }

  Future<void> _syncOnce() async {
    final api = _api, adapter = _adapter, acc = _account;
    if (api == null || adapter == null || acc == null) return;
    status = HubStatus.syncing;
    notifyListeners();
    try {
      families = await api.families();
      var cfg = _config ?? await _readConfig();
      // Familie: gespeicherte, sonst die erste, in der ich Mitglied bin.
      var fid = cfg.familyId;
      if (fid != null && !families.any((f) => f['family_id'] == fid)) {
        fid = null;
      }
      fid ??= families.isEmpty ? null : families.first['family_id'] as String;
      if (fid != cfg.familyId) {
        await _writeConfig(HubConfigCompanion(familyId: Value(fid)));
      }

      final sync = HubSync(api, adapter, clock: clock);
      final budgetFamily = cfg.shareWithFamily && fid != null;
      final budget = await sync.ensureSpace(
        kind: budgetFamily ? 'family' : 'personal',
        familyId: budgetFamily ? fid : null,
      );
      final hub = await sync.ensureSpace(
        kind: fid != null ? 'family' : 'personal',
        familyId: fid,
        app: 'hub',
      );
      final budgetId = budget['space_id'] as String;
      final hubId = hub['space_id'] as String;
      cfg = _config!;
      if (budgetId != cfg.budgetSpaceId) {
        await _writeConfig(HubConfigCompanion(budgetSpaceId: Value(budgetId)));
        await adapter.resetRole(profiles: false);
      }
      if (hubId != cfg.profileSpaceId) {
        await _writeConfig(HubConfigCompanion(profileSpaceId: Value(hubId)));
        if (cfg.profileSpaceId != null) await adapter.resetRole(profiles: true);
      }

      await adapter.stampPending();
      var waiting = false;
      Future<void> run(Map<String, dynamic> space) async {
        try {
          final s = await sync.maintain(space);
          await sync.syncSpace(s['space_id'] as String);
        } on StateError {
          waiting = true; // noch kein Schlüssel für dieses Konto
        }
      }

      if (!_config!.profilesMerged) {
        // Erst abholen, dann das eigene Profil zusammenführen (CLIENT-GUIDE § 4).
        await db.customStatement(
          'UPDATE profiles SET hub_dirty = 0 WHERE hub_rev = 0 AND hub_dirty = 1',
        );
        await run(hub);
        if (!waiting) {
          await _mergeOwnProfile(acc.userId);
          await _writeConfig(
            const HubConfigCompanion(profilesMerged: Value(true)),
          );
        }
        await db.customUpdate(
          'UPDATE profiles SET hub_dirty = 1, hub_hlc = ? '
          'WHERE hub_rev = 0 AND hub_dirty = 0',
          variables: [Variable.withInt(clock.next())],
        );
        await adapter.stampPending();
      }
      await run(hub);
      await run(budget);
      await _saveAccount(); // TOFU-Stand (gemerkte Identitäten)
      await _writeConfig(
        HubConfigCompanion(
          lastSyncAt: Value(DateTime.now()),
          lastError: const Value(null),
        ),
      );
      lastError = null;
      status = waiting ? HubStatus.waitingForKeys : HubStatus.idle;
    } on IdentityChangedException catch (e) {
      lastError = 'identity:${e.userId}';
      status = HubStatus.error;
    } on HubApiException catch (e) {
      lastError = '${e.status} ${e.code}: ${e.message}';
      status = HubStatus.error;
    } on SocketException catch (e) {
      lastError = e.message;
      status = HubStatus.offline;
    } on TimeoutException {
      lastError = 'timeout';
      status = HubStatus.offline;
    } on http.ClientException catch (e) {
      lastError = e.message;
      status = HubStatus.offline;
    } catch (e) {
      lastError = '$e';
      status = HubStatus.error;
      debugPrint('Hub-Abgleich fehlgeschlagen: $e');
    }
    if (lastError != null) {
      await _writeConfig(HubConfigCompanion(lastError: Value(lastError)));
    }
    notifyListeners();
  }

  /// Gibt es auf dem Server schon ein Profil meines Kontos, übernimmt das
  /// lokale „Ich“ dessen ID; sonst bekommt das lokale Profil meine `user_id`.
  Future<void> _mergeOwnProfile(String userId) async {
    final settings = await (db.select(
      db.appSettings,
    )..where((t) => t.id.equals(1))).getSingle();
    final mine = settings.activeProfileId;
    final remote = await (db.select(
      db.profiles,
    )..where((t) => t.userId.equals(userId) & t.archivedAt.isNull())).get();
    final existing = remote.where((p) => p.id != mine).firstOrNull;
    await db.transaction(() async {
      if (existing != null && mine != null) {
        await (db.update(db.persons)..where((t) => t.profileId.equals(mine)))
            .write(PersonsCompanion(profileId: Value(existing.id)));
        await (db.update(db.appSettings)..where((t) => t.id.equals(1))).write(
          AppSettingsCompanion(activeProfileId: Value(existing.id)),
        );
        final local = await (db.select(
          db.profiles,
        )..where((t) => t.id.equals(mine))).getSingleOrNull();
        // Nie hochgeladen → einfach entfernen.
        if (local != null && (local.hubRev ?? 0) == 0) {
          await (db.delete(db.profiles)..where((t) => t.id.equals(mine))).go();
        }
      } else if (existing != null) {
        await (db.update(db.appSettings)..where((t) => t.id.equals(1))).write(
          AppSettingsCompanion(activeProfileId: Value(existing.id)),
        );
      } else if (mine != null) {
        await (db.update(db.profiles)..where((t) => t.id.equals(mine))).write(
          ProfilesCompanion(userId: Value(userId)),
        );
      }
    });
  }

  // --- KI (Protokoll § 11) ---------------------------------------------------

  /// KI nutzbar: eingeschaltet, verbunden, auf dem Server aktiv und für
  /// Budget freigegeben.
  Future<bool> aiAvailable() async {
    if (!aiEnabled || _api == null) return false;
    try {
      final info = await _api!.aiInfo();
      return info['enabled'] == true && info['allowed'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Anfrage an das Familienmodell; Antwort als Text (bei [format] JSON).
  Future<String> aiChat(
    List<Map<String, dynamic>> messages, {
    Map<String, dynamic>? format,
    double temperature = 0.3,
  }) {
    final api = _api;
    if (api == null || !aiEnabled) throw StateError('KI nicht verfügbar');
    return api.aiChat(
      messages,
      format: format,
      familyId: familyId,
      temperature: temperature,
    );
  }

  @override
  void dispose() {
    _periodic?.cancel();
    _debounce?.cancel();
    _changes?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }
}

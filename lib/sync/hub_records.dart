import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/app_database.dart';
import '../theme/app_theme.dart';

/// Abbildung zwischen lokalen Zeilen und Datensätzen des Familienservers.
///
/// `collection` = Tabellenname (stabil, nie umbenennen), `key` =
/// Primärschlüssel. `d` = Zeile als JSON ohne die `hub_*`-Spalten; Beträge in
/// Cent, Zeiten als Unix-Millis, Enums als Index. Unbekannte Felder werden
/// beim Einlesen ignoriert, fehlende aus dem lokalen Stand bzw. Standards
/// ergänzt (verschiedene App-Versionen).
abstract final class HubRecords {
  /// Sammlungen im Budget-Space (`app = budget`).
  static const budgetCollections = [
    'persons',
    'incomes',
    'accounts',
    'categories',
    'budget_items',
    'app_settings',
  ];

  /// Sammlung im gemeinsamen `hub`-Space (Protokoll § 9).
  static const profileCollection = 'profiles';

  /// Name der Sammlung auf dem Server: Profile heißen dort `profile`.
  static String remoteName(String collection) =>
      collection == profileCollection ? 'profile' : collection;

  static String? localName(String remote, {required bool hubSpace}) {
    if (hubSpace) return remote == 'profile' ? profileCollection : null;
    return budgetCollections.contains(remote) ? remote : null;
  }

  static const _hubKeys = {'hubHlc', 'hubRev', 'hubDirty', 'hubNode'};

  /// Budgetregel und Aufteilung — der Rest der Einstellungen bleibt lokal.
  static const _settingsKeys = {
    'ruleNeeds',
    'ruleWants',
    'ruleSavings',
    'splitMode',
  };

  /// Inhalt `d` einer Zeile.
  static Map<String, dynamic> encode(Object row) {
    switch (row) {
      case Profile p:
        return encodeProfile(p);
      case AppSetting s:
        final j = s.toJson();
        return {for (final k in _settingsKeys) k: j[k]};
      case DataClass d:
        final j = d.toJson()..removeWhere((k, _) => _hubKeys.contains(k));
        return j;
    }
    throw ArgumentError('Unbekannte Zeile: ${row.runtimeType}');
  }

  /// Profil im gemeinsamen Format aller Mai-Apps; unbekannte Felder anderer
  /// Apps (`hubExtra`) bleiben erhalten.
  static Map<String, dynamic> encodeProfile(Profile p) {
    Map<String, dynamic> extra = const {};
    if (p.hubExtra case final raw?) {
      try {
        extra = (jsonDecode(raw) as Map).cast<String, dynamic>();
      } catch (_) {}
    }
    return {
      ...extra,
      'name': p.name,
      'short': p.short,
      'color': colorHex(p.colorIndex),
      'birth_year': p.birthYear,
      'user_id': p.userId,
      'managed_by': extra['managed_by'] ?? const <String>[],
      'kind': p.kind.name,
    };
  }

  /// Zeile aus einem fremden Datensatz bauen. [local] = bisherige Zeile als
  /// JSON (oder `null`). Liefert `null`, wenn Pflichtfelder fehlen.
  static Insertable<Object>? decode(
    AppDatabase db,
    String collection,
    String key,
    Map<String, dynamic> d, {
    required Map<String, dynamic>? local,
    required int hlc,
    required int rev,
    required String node,
    required bool deleted,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final hub = {
      'hubHlc': hlc,
      'hubRev': rev,
      'hubDirty': false,
      'hubNode': node,
    };
    try {
      switch (collection) {
        case 'profiles':
          final kind = ProfileKind.values
              .where((k) => k.name == d['kind'])
              .firstOrNull;
          final j = <String, dynamic>{
            'createdAt': now,
            'updatedAt': now,
            ...?local,
            'id': key,
            'name': (d['name'] as String?) ?? local?['name'],
            'short': d['short'] as String?,
            'colorIndex': colorIndexOf(d['color']),
            'kind': (kind ?? ProfileKind.adult).index,
            'birthYear': (d['birth_year'] as num?)?.toInt(),
            'userId': d['user_id'] as String?,
            'hubExtra': jsonEncode(d),
            ...hub,
          };
          if (deleted) j['archivedAt'] ??= now;
          if (!deleted && local != null) j['archivedAt'] = null;
          if (j['name'] == null) return null;
          return Profile.fromJson(j);
        case 'app_settings':
          final j = <String, dynamic>{
            ...?local,
            for (final k in _settingsKeys)
              if (d[k] is int) k: d[k],
            ...hub,
          };
          if (local == null) return null; // Zeile gibt es immer (id = 1).
          return AppSetting.fromJson(j);
      }
      final j = <String, dynamic>{
        ..._defaults,
        'createdAt': now,
        'updatedAt': now,
        ...?local,
        ...d,
        'id': key,
        ...hub,
      };
      if (deleted) j['archivedAt'] ??= now;
      return switch (collection) {
        'persons' => Person.fromJson(j),
        'incomes' => Income.fromJson(j),
        'accounts' => Account.fromJson(j),
        'categories' => Category.fromJson(j),
        'budget_items' => BudgetItem.fromJson(j),
        _ => null,
      };
    } catch (_) {
      // Unvollständig oder falscher Typ (z. B. neuere App-Version) — überspringen.
      return null;
    }
  }

  /// Standardwerte für Spalten mit Default (falls ein älterer Stand sie nicht
  /// mitschickt).
  static const _defaults = <String, dynamic>{
    'colorIndex': 0,
    'sortOrder': 0,
    'interval': 0,
    'isMain': false,
    'icon': 'category',
  };

  static String colorHex(int index) {
    final c = AppColors.person(index);
    final rgb = c.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  /// Nächste Farbe der Palette zu einem `#RRGGBB`-Wert anderer Apps.
  static int colorIndexOf(Object? hex) {
    if (hex is! String) return 0;
    final v = int.tryParse(hex.replaceFirst('#', ''), radix: 16);
    if (v == null) return 0;
    var best = 0, bestDist = 1 << 30;
    for (var i = 0; i < AppColors.persons.length; i++) {
      final c = AppColors.persons[i].toARGB32();
      int ch(int x, int s) => (x >> s) & 0xFF;
      final dist = [16, 8, 0]
          .map((s) => (ch(c, s) - ch(v, s)) * (ch(c, s) - ch(v, s)))
          .reduce((a, b) => a + b);
      if (dist < bestDist) {
        best = i;
        bestDist = dist;
      }
    }
    return best;
  }
}

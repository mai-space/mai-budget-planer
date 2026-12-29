import 'dart:convert';

import '../data/app_database.dart';
import 'budget.dart';

/// Vorschlag der KI für einen Posten.
class CategorySuggestion {
  const CategorySuggestion(this.category, this.bucket);

  final Category category;

  /// Abweichender Topf, falls die KI einen anderen als den der Kategorie
  /// vorschlägt.
  final BudgetBucket? bucket;
}

/// Monatsrückblick in Worten.
class BudgetReview {
  const BudgetReview(this.summary, this.tips);

  final String summary;
  final List<String> tips;
}

/// Anfragen an das Sprachmodell des Familienservers und Prüfung der
/// Antworten. Gesendet wird nur das Nötigste: keine Personennamen, Notizen,
/// Anbieter-Vertragsnummern oder Telefonnummern (CLIENT-GUIDE § 8).
abstract final class BudgetAi {
  static String _lang(String code) => code == 'de' ? 'Deutsch' : 'English';

  // --- Bereich vorschlagen ---------------------------------------------------

  static const categorySchema = {
    'type': 'object',
    'properties': {
      'category_id': {'type': 'string'},
      'bucket': {
        'type': 'string',
        'enum': ['needs', 'wants', 'savings'],
      },
    },
    'required': ['category_id'],
  };

  static List<Map<String, dynamic>> categoryMessages({
    required String label,
    String? provider,
    required List<Category> categories,
  }) => [
    {
      'role': 'system',
      'content':
          'Du ordnest wiederkehrende Haushaltsposten (Ausgaben, Abos, '
          'Versicherungen, Sparraten) einem Bereich zu. Wähle genau eine '
          'category_id aus der Liste. bucket: needs = Grundbedarf, wants = '
          'Wünsche, savings = Sparen. Antworte nur mit JSON.',
    },
    {
      'role': 'user',
      'content': jsonEncode({
        'item': label.trim(),
        if (provider != null && provider.trim().isNotEmpty)
          'provider': provider.trim(),
        'categories': [
          for (final c in categories)
            {'id': c.id, 'name': c.name, 'bucket': c.bucket.name},
        ],
      }),
    },
  ];

  /// Antwort prüfen: nur bekannte Kategorien und Töpfe.
  static CategorySuggestion? parseCategory(
    String raw,
    List<Category> categories,
  ) {
    final j = _json(raw);
    if (j == null) return null;
    final id = j['category_id'];
    final category = categories.where((c) => c.id == id).firstOrNull;
    if (category == null) return null;
    final bucket = BudgetBucket.values
        .where((b) => b.name == j['bucket'])
        .firstOrNull;
    return CategorySuggestion(
      category,
      bucket == null || bucket == category.bucket ? null : bucket,
    );
  }

  // --- Monatsrückblick -------------------------------------------------------

  static const reviewSchema = {
    'type': 'object',
    'properties': {
      'summary': {'type': 'string'},
      'tips': {
        'type': 'array',
        'items': {'type': 'string'},
        'maxItems': 3,
      },
    },
    'required': ['summary', 'tips'],
  };

  /// Kennzahlen des Haushalts in Euro (gerundet), ohne Namen und Notizen.
  static Map<String, dynamic> reviewFacts(BudgetSnapshot s, DateTime now) {
    int euro(double cents) => (cents / 100).round();
    return {
      'month': now.month,
      'people': s.persons.length,
      'income_net': euro(s.totalIncome),
      'planned': euro(s.totalPlanned),
      'free': euro(s.freeRemainder),
      'monthly_reserve_for_yearly_items': euro(s.annualReserve),
      'rule_percent': {
        'needs': s.settings.ruleNeeds,
        'wants': s.settings.ruleWants,
        'savings': s.settings.ruleSavings,
      },
      'actual_percent': {
        for (final b in BudgetBucket.values)
          b.name: s.shareOf(b) == null ? null : (s.shareOf(b)! * 100).round(),
      },
      'areas': [
        for (final (c, sum) in s.byCategory)
          {'name': c.name, 'bucket': c.bucket.name, 'monthly': euro(sum)},
      ],
      'due_next_3_months': s.dueSoon(now).length,
    };
  }

  static List<Map<String, dynamic>> reviewMessages(
    BudgetSnapshot s, {
    required String languageCode,
    DateTime? now,
  }) => [
    {
      'role': 'system',
      'content':
          'Du bist ein ruhiger, freundlicher Budgetberater für Familien. '
          'Fasse den Monatsplan in 2–4 kurzen Sätzen zusammen und gib '
          'höchstens drei konkrete, umsetzbare Tipps. Keine Finanzprodukte '
          'empfehlen, keine Rechtsberatung. Beträge in Euro. Sprache: '
          '${_lang(languageCode)}. Antworte nur mit JSON.',
    },
    {
      'role': 'user',
      'content': jsonEncode(reviewFacts(s, now ?? DateTime.now())),
    },
  ];

  static BudgetReview? parseReview(String raw) {
    final j = _json(raw);
    final summary = j?['summary'];
    if (summary is! String || summary.trim().isEmpty) return null;
    final tips = [
      for (final t in (j!['tips'] is List ? j['tips'] as List : const []))
        if (t is String && t.trim().isNotEmpty) t.trim(),
    ].take(3).toList();
    return BudgetReview(summary.trim(), tips);
  }

  /// JSON aus der Antwort lesen; Code-Zäune und Vor-/Nachtext tolerieren.
  static Map<String, dynamic>? _json(String raw) {
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final v = jsonDecode(raw.substring(start, end + 1));
      return v is Map<String, dynamic> ? v : null;
    } on FormatException {
      return null;
    }
  }
}

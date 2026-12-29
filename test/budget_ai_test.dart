import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mai_budget_planer/data/app_database.dart';
import 'package:mai_budget_planer/domain/budget.dart';
import 'package:mai_budget_planer/domain/budget_ai.dart';

import 'helpers/builders.dart';

void main() {
  final t = DateTime(2026);
  Category cat(String id, BudgetBucket b) => Category(
    id: id,
    name: id,
    icon: 'category',
    bucket: b,
    sortOrder: 0,
    createdAt: t,
    updatedAt: t,
  );
  final cats = [
    cat('cat_housing', BudgetBucket.needs),
    cat('cat_subscriptions', BudgetBucket.wants),
  ];

  test('category suggestion accepts only known ids and buckets', () {
    final s = BudgetAi.parseCategory(
      '```json\n{"category_id":"cat_subscriptions","bucket":"wants"}\n```',
      cats,
    );
    expect(s?.category.id, 'cat_subscriptions');
    expect(s?.bucket, isNull, reason: 'gleicher Topf wie die Kategorie');
    final other = BudgetAi.parseCategory(
      '{"category_id":"cat_housing","bucket":"wants"}',
      cats,
    );
    expect(other?.bucket, BudgetBucket.wants);
    expect(
      BudgetAi.parseCategory('{"category_id":"cat_unknown"}', cats),
      isNull,
    );
    expect(BudgetAi.parseCategory('kein json', cats), isNull);
  });

  test('category request sends label and areas only', () {
    final msgs = BudgetAi.categoryMessages(
      label: ' Netflix ',
      provider: '',
      categories: cats,
    );
    final user =
        jsonDecode(msgs.last['content'] as String) as Map<String, dynamic>;
    expect(user['item'], 'Netflix');
    expect(user.containsKey('provider'), isFalse);
    expect((user['categories'] as List).length, 2);
  });

  test('monthly review sends totals without names, notes or contracts', () {
    final s = BudgetSnapshot(
      persons: [person('Alex'), person('Sam', color: 1)],
      incomes: [income('Alex', 3000), income('Sam', 2000)],
      accounts: const [],
      categories: cats,
      items: [
        BudgetItem(
          id: 'i1',
          categoryId: 'cat_housing',
          label: 'Miete Hauptstraße',
          amountCents: 120000,
          interval: PayInterval.monthly,
          contractNumber: 'VN-998877',
          notes: 'geheim',
          provider: 'Vermieter GmbH',
          createdAt: t,
          updatedAt: t,
        ),
      ],
      settings: const AppSetting(
        id: 1,
        onboardingCompleted: true,
        appLockEnabled: false,
        ruleNeeds: 50,
        ruleWants: 30,
        ruleSavings: 20,
        splitMode: SplitMode.proportional,
      ),
    );
    final msgs = BudgetAi.reviewMessages(
      s,
      languageCode: 'de',
      now: DateTime(2026, 3),
    );
    final sent = msgs.map((m) => m['content']).join('\n');
    for (final secret in [
      'Alex',
      'Sam',
      'VN-998877',
      'geheim',
      'Hauptstraße',
      'Vermieter',
    ]) {
      expect(sent, isNot(contains(secret)), reason: secret);
    }
    final facts =
        jsonDecode(msgs.last['content'] as String) as Map<String, dynamic>;
    expect(facts['income_net'], 5000);
    expect(facts['planned'], 1200);
    expect(facts['people'], 2);
  });

  test('review answer is validated and trimmed to three tips', () {
    final r = BudgetAi.parseReview(
      '{"summary":" Gut. ","tips":["a","b","","c","d"]}',
    );
    expect(r?.summary, 'Gut.');
    expect(r?.tips, ['a', 'b', 'c']);
    expect(BudgetAi.parseReview('{"tips":[]}'), isNull);
  });
}

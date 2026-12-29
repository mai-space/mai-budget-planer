import 'package:flutter/widgets.dart';

import 'hub_service.dart';

/// Stellt den [HubService] (Familienserver) im Widget-Baum bereit.
class HubScope extends InheritedNotifier<HubService> {
  const HubScope({super.key, required HubService hub, required super.child})
    : super(notifier: hub);

  static HubService of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<HubScope>();
    assert(scope != null, 'HubScope fehlt im Widget-Baum');
    return scope!.notifier!;
  }

  /// `null` ohne Scope (z. B. Widget-Tests mit nacktem MaterialApp).
  static HubService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HubScope>()?.notifier;

  /// Ohne Abhängigkeit (für Aktionen in Callbacks).
  static HubService read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<HubScope>()!.notifier!;
}

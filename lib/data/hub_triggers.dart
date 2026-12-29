/// Tabellen mit Abgleich-Spalten (`HubSynced`), Namen wie in SQLite.
const hubSyncedTables = [
  'persons',
  'incomes',
  'accounts',
  'categories',
  'budget_items',
  'app_settings',
  'profiles',
];

/// Trigger: Jede lokale Änderung einer Zeile setzt sie auf „auszustehend“.
///
/// Der Abgleich selbst ändert immer eine der `hub_*`-Spalten
/// und löst ihn deshalb nicht aus; normale App-Schreibzugriffe lassen diese
/// Spalten unberührt. Neue Zeilen starten über den Standardwert mit
/// `hub_hlc = -1` und `hub_dirty = 1`.
String hubTouchTrigger(String table) {
  return '''
CREATE TRIGGER IF NOT EXISTS hub_touch_$table AFTER UPDATE ON $table
WHEN NEW.hub_hlc IS OLD.hub_hlc AND NEW.hub_rev IS OLD.hub_rev
  AND NEW.hub_dirty IS OLD.hub_dirty AND NEW.hub_node IS OLD.hub_node
BEGIN
  UPDATE $table SET hub_hlc = -1, hub_dirty = 1 WHERE id = NEW.id;
END''';
}

-- schemaVersion 2
---
CREATE TABLE "accounts" ("archived_at" INTEGER NULL, "hub_hlc" INTEGER NULL DEFAULT -1, "hub_rev" INTEGER NULL DEFAULT 0, "hub_dirty" INTEGER NULL DEFAULT 1 CHECK ("hub_dirty" IN (0, 1)), "hub_node" TEXT NULL DEFAULT '', "id" TEXT NOT NULL, "name" TEXT NOT NULL, "kind" INTEGER NOT NULL, "owner_person_id" TEXT NULL REFERENCES persons (id), "is_main" INTEGER NOT NULL DEFAULT 0 CHECK ("is_main" IN (0, 1)), "interest_rate" REAL NULL, "balance_cents" INTEGER NULL, "notes" TEXT NULL, "created_at" INTEGER NOT NULL, "updated_at" INTEGER NOT NULL, PRIMARY KEY ("id"));
---
CREATE TABLE "app_settings" ("hub_hlc" INTEGER NULL DEFAULT -1, "hub_rev" INTEGER NULL DEFAULT 0, "hub_dirty" INTEGER NULL DEFAULT 1 CHECK ("hub_dirty" IN (0, 1)), "hub_node" TEXT NULL DEFAULT '', "id" INTEGER NOT NULL DEFAULT 1, "onboarding_completed" INTEGER NOT NULL DEFAULT 0 CHECK ("onboarding_completed" IN (0, 1)), "app_lock_enabled" INTEGER NOT NULL DEFAULT 0 CHECK ("app_lock_enabled" IN (0, 1)), "rule_needs" INTEGER NOT NULL DEFAULT 50, "rule_wants" INTEGER NOT NULL DEFAULT 30, "rule_savings" INTEGER NOT NULL DEFAULT 20, "split_mode" INTEGER NOT NULL DEFAULT 0, "active_profile_id" TEXT NULL, PRIMARY KEY ("id"));
---
CREATE TABLE "budget_items" ("archived_at" INTEGER NULL, "hub_hlc" INTEGER NULL DEFAULT -1, "hub_rev" INTEGER NULL DEFAULT 0, "hub_dirty" INTEGER NULL DEFAULT 1 CHECK ("hub_dirty" IN (0, 1)), "hub_node" TEXT NULL DEFAULT '', "id" TEXT NOT NULL, "category_id" TEXT NOT NULL REFERENCES categories (id), "label" TEXT NOT NULL, "amount_cents" INTEGER NOT NULL, "interval" INTEGER NOT NULL DEFAULT 0, "payer_person_id" TEXT NULL REFERENCES persons (id), "beneficiary_person_id" TEXT NULL REFERENCES persons (id), "account_id" TEXT NULL REFERENCES accounts (id), "bucket_override" INTEGER NULL, "tag" TEXT NULL, "provider" TEXT NULL, "contract_number" TEXT NULL, "phone" TEXT NULL, "due_month" INTEGER NULL, "savings_potential_cents" INTEGER NULL, "target_cents" INTEGER NULL, "notes" TEXT NULL, "created_at" INTEGER NOT NULL, "updated_at" INTEGER NOT NULL, PRIMARY KEY ("id"));
---
CREATE TABLE "categories" ("archived_at" INTEGER NULL, "hub_hlc" INTEGER NULL DEFAULT -1, "hub_rev" INTEGER NULL DEFAULT 0, "hub_dirty" INTEGER NULL DEFAULT 1 CHECK ("hub_dirty" IN (0, 1)), "hub_node" TEXT NULL DEFAULT '', "id" TEXT NOT NULL, "name" TEXT NOT NULL, "system_key" TEXT NULL, "icon" TEXT NOT NULL DEFAULT 'category', "bucket" INTEGER NOT NULL, "sort_order" INTEGER NOT NULL DEFAULT 0, "created_at" INTEGER NOT NULL, "updated_at" INTEGER NOT NULL, PRIMARY KEY ("id"));
---
CREATE TABLE "hub_config" ("id" INTEGER NOT NULL DEFAULT 1, "account" TEXT NULL, "family_id" TEXT NULL, "share_with_family" INTEGER NOT NULL DEFAULT 0 CHECK ("share_with_family" IN (0, 1)), "budget_space_id" TEXT NULL, "profile_space_id" TEXT NULL, "family_name" TEXT NULL, "family_name_hlc" INTEGER NULL, "family_name_rev" INTEGER NOT NULL DEFAULT 0, "family_name_node" TEXT NULL, "family_name_dirty" INTEGER NOT NULL DEFAULT 0 CHECK ("family_name_dirty" IN (0, 1)), "profiles_merged" INTEGER NOT NULL DEFAULT 0 CHECK ("profiles_merged" IN (0, 1)), "ai_enabled" INTEGER NOT NULL DEFAULT 0 CHECK ("ai_enabled" IN (0, 1)), "last_sync_at" INTEGER NULL, "last_error" TEXT NULL, PRIMARY KEY ("id"));
---
CREATE TABLE "hub_space_state" ("space_id" TEXT NOT NULL, "cursor" INTEGER NOT NULL DEFAULT 0, PRIMARY KEY ("space_id"));
---
CREATE TRIGGER hub_touch_accounts AFTER UPDATE ON accounts
WHEN NEW.hub_hlc IS OLD.hub_hlc AND NEW.hub_rev IS OLD.hub_rev
  AND NEW.hub_dirty IS OLD.hub_dirty AND NEW.hub_node IS OLD.hub_node
BEGIN
  UPDATE accounts SET hub_hlc = -1, hub_dirty = 1 WHERE id = NEW.id;
END;
---
CREATE TRIGGER hub_touch_app_settings AFTER UPDATE ON app_settings
WHEN NEW.hub_hlc IS OLD.hub_hlc AND NEW.hub_rev IS OLD.hub_rev
  AND NEW.hub_dirty IS OLD.hub_dirty AND NEW.hub_node IS OLD.hub_node
BEGIN
  UPDATE app_settings SET hub_hlc = -1, hub_dirty = 1 WHERE id = NEW.id;
END;
---
CREATE TRIGGER hub_touch_budget_items AFTER UPDATE ON budget_items
WHEN NEW.hub_hlc IS OLD.hub_hlc AND NEW.hub_rev IS OLD.hub_rev
  AND NEW.hub_dirty IS OLD.hub_dirty AND NEW.hub_node IS OLD.hub_node
BEGIN
  UPDATE budget_items SET hub_hlc = -1, hub_dirty = 1 WHERE id = NEW.id;
END;
---
CREATE TRIGGER hub_touch_categories AFTER UPDATE ON categories
WHEN NEW.hub_hlc IS OLD.hub_hlc AND NEW.hub_rev IS OLD.hub_rev
  AND NEW.hub_dirty IS OLD.hub_dirty AND NEW.hub_node IS OLD.hub_node
BEGIN
  UPDATE categories SET hub_hlc = -1, hub_dirty = 1 WHERE id = NEW.id;
END;
---
CREATE TRIGGER hub_touch_incomes AFTER UPDATE ON incomes
WHEN NEW.hub_hlc IS OLD.hub_hlc AND NEW.hub_rev IS OLD.hub_rev
  AND NEW.hub_dirty IS OLD.hub_dirty AND NEW.hub_node IS OLD.hub_node
BEGIN
  UPDATE incomes SET hub_hlc = -1, hub_dirty = 1 WHERE id = NEW.id;
END;
---
CREATE TRIGGER hub_touch_persons AFTER UPDATE ON persons
WHEN NEW.hub_hlc IS OLD.hub_hlc AND NEW.hub_rev IS OLD.hub_rev
  AND NEW.hub_dirty IS OLD.hub_dirty AND NEW.hub_node IS OLD.hub_node
BEGIN
  UPDATE persons SET hub_hlc = -1, hub_dirty = 1 WHERE id = NEW.id;
END;
---
CREATE TRIGGER hub_touch_profiles AFTER UPDATE ON profiles
WHEN NEW.hub_hlc IS OLD.hub_hlc AND NEW.hub_rev IS OLD.hub_rev
  AND NEW.hub_dirty IS OLD.hub_dirty AND NEW.hub_node IS OLD.hub_node
BEGIN
  UPDATE profiles SET hub_hlc = -1, hub_dirty = 1 WHERE id = NEW.id;
END;
---
CREATE TABLE "incomes" ("archived_at" INTEGER NULL, "hub_hlc" INTEGER NULL DEFAULT -1, "hub_rev" INTEGER NULL DEFAULT 0, "hub_dirty" INTEGER NULL DEFAULT 1 CHECK ("hub_dirty" IN (0, 1)), "hub_node" TEXT NULL DEFAULT '', "id" TEXT NOT NULL, "person_id" TEXT NOT NULL REFERENCES persons (id), "label" TEXT NOT NULL, "net_cents" INTEGER NOT NULL, "gross_cents" INTEGER NULL, "interval" INTEGER NOT NULL DEFAULT 0, "notes" TEXT NULL, "created_at" INTEGER NOT NULL, "updated_at" INTEGER NOT NULL, PRIMARY KEY ("id"));
---
CREATE TABLE "persons" ("archived_at" INTEGER NULL, "hub_hlc" INTEGER NULL DEFAULT -1, "hub_rev" INTEGER NULL DEFAULT 0, "hub_dirty" INTEGER NULL DEFAULT 1 CHECK ("hub_dirty" IN (0, 1)), "hub_node" TEXT NULL DEFAULT '', "id" TEXT NOT NULL, "name" TEXT NOT NULL, "color_index" INTEGER NOT NULL DEFAULT 0, "sort_order" INTEGER NOT NULL DEFAULT 0, "created_at" INTEGER NOT NULL, "updated_at" INTEGER NOT NULL, "profile_id" TEXT NULL, PRIMARY KEY ("id"));
---
CREATE TABLE "profiles" ("archived_at" INTEGER NULL, "hub_hlc" INTEGER NULL DEFAULT -1, "hub_rev" INTEGER NULL DEFAULT 0, "hub_dirty" INTEGER NULL DEFAULT 1 CHECK ("hub_dirty" IN (0, 1)), "hub_node" TEXT NULL DEFAULT '', "id" TEXT NOT NULL, "name" TEXT NOT NULL, "short" TEXT NULL, "color_index" INTEGER NOT NULL DEFAULT 0, "kind" INTEGER NOT NULL DEFAULT 0, "birth_year" INTEGER NULL, "user_id" TEXT NULL, "hub_extra" TEXT NULL, "created_at" INTEGER NOT NULL, "updated_at" INTEGER NOT NULL, PRIMARY KEY ("id"));

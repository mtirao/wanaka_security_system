-- Add human-readable sensor name column for MQTT auto-registration and UI display.

ALTER TABLE sensors ADD COLUMN name TEXT DEFAULT '' NOT NULL;

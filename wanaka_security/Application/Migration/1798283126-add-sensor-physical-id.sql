-- Add unique physical hardware UUID (sensor_id) to identify each physical ESP32-C6 sensor.

ALTER TABLE sensors ADD COLUMN sensor_id UUID DEFAULT uuid_generate_v4() NOT NULL UNIQUE;

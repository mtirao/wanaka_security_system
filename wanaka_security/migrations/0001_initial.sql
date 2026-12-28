-- Wanaka Security SQLite Schema (Single Source of Truth)
-- Designed for Raspberry Pi Zero 2 W with WAL mode and enforced foreign keys.

CREATE TABLE IF NOT EXISTS tenants (
    id TEXT PRIMARY KEY NOT NULL,
    username TEXT NOT NULL UNIQUE,
    password_hash TEXT NOT NULL,
    role TEXT NOT NULL DEFAULT 'VIEWER' CHECK (role IN ('ADMIN', 'OPERATOR', 'VIEWER')),
    status TEXT NOT NULL DEFAULT 'enabled' CHECK (status IN ('enabled', 'disabled')),
    created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS profiles (
    id TEXT PRIMARY KEY NOT NULL,
    tenant_id TEXT NOT NULL UNIQUE REFERENCES tenants(id) ON DELETE CASCADE,
    cell_phone TEXT NOT NULL,
    email TEXT NOT NULL,
    first_name TEXT NOT NULL,
    last_name TEXT NOT NULL,
    phone TEXT NOT NULL DEFAULT '',
    gender TEXT NOT NULL DEFAULT '',
    address TEXT NOT NULL DEFAULT '',
    city TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS idx_profiles_tenant_id ON profiles(tenant_id);

CREATE TABLE IF NOT EXISTS activities (
    id TEXT PRIMARY KEY NOT NULL,
    content TEXT NOT NULL CHECK (content IN ('ARMED', 'STAY', 'AWAY', 'CUSTOM', 'DISARMED')),
    tenant_id TEXT REFERENCES tenants(id) ON DELETE SET NULL,
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_activities_tenant_id ON activities(tenant_id);
CREATE INDEX IF NOT EXISTS idx_activities_created_at ON activities(created_at);

CREATE TABLE IF NOT EXISTS messages (
    id TEXT PRIMARY KEY NOT NULL,
    content TEXT NOT NULL,
    message_type TEXT NOT NULL CHECK (message_type IN ('INFO', 'FAIL', 'WARN', 'ALERT')),
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_messages_created_at ON messages(created_at);

CREATE TABLE IF NOT EXISTS system_status (
    id TEXT PRIMARY KEY NOT NULL,
    status TEXT NOT NULL,
    created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS zones (
    id TEXT PRIMARY KEY NOT NULL,
    name TEXT NOT NULL,
    state TEXT NOT NULL DEFAULT 'ENABLED' CHECK (state IN ('ENABLED', 'DISABLED')),
    arm_stay INTEGER NOT NULL DEFAULT 0 CHECK (arm_stay IN (0, 1)),
    arm_away INTEGER NOT NULL DEFAULT 1 CHECK (arm_away IN (0, 1)),
    created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sensors (
    id TEXT PRIMARY KEY NOT NULL,
    sensor_id TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL DEFAULT '',
    sensor_type TEXT NOT NULL CHECK (sensor_type IN ('DOOR', 'WINDOW', 'MOTION', 'SMOKE', 'SIREN')),
    location TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'INACTIVE', 'TRIGGERED', 'MALFUNCTIONING')),
    arm_stay INTEGER NOT NULL DEFAULT 0 CHECK (arm_stay IN (0, 1)),
    arm_away INTEGER NOT NULL DEFAULT 1 CHECK (arm_away IN (0, 1)),
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_sensors_sensor_id ON sensors(sensor_id);

CREATE TABLE IF NOT EXISTS zone_sensors (
    id TEXT PRIMARY KEY NOT NULL,
    zone_id TEXT NOT NULL REFERENCES zones(id) ON DELETE CASCADE,
    sensor_id TEXT NOT NULL REFERENCES sensors(id) ON DELETE CASCADE,
    UNIQUE (zone_id, sensor_id)
);
CREATE INDEX IF NOT EXISTS idx_zone_sensors_zone_id ON zone_sensors(zone_id);
CREATE INDEX IF NOT EXISTS idx_zone_sensors_sensor_id ON zone_sensors(sensor_id);

CREATE TABLE IF NOT EXISTS activity_zones (
    id TEXT PRIMARY KEY NOT NULL,
    activity_id TEXT NOT NULL REFERENCES activities(id) ON DELETE CASCADE,
    zone_id TEXT NOT NULL REFERENCES zones(id) ON DELETE CASCADE,
    UNIQUE (activity_id, zone_id)
);
CREATE INDEX IF NOT EXISTS idx_activity_zones_activity_id ON activity_zones(activity_id);
CREATE INDEX IF NOT EXISTS idx_activity_zones_zone_id ON activity_zones(zone_id);

CREATE TABLE IF NOT EXISTS activity_sensors (
    id TEXT PRIMARY KEY NOT NULL,
    activity_id TEXT NOT NULL REFERENCES activities(id) ON DELETE CASCADE,
    sensor_id TEXT NOT NULL REFERENCES sensors(id) ON DELETE CASCADE,
    UNIQUE (activity_id, sensor_id)
);
CREATE INDEX IF NOT EXISTS idx_activity_sensors_activity_id ON activity_sensors(activity_id);
CREATE INDEX IF NOT EXISTS idx_activity_sensors_sensor_id ON activity_sensors(sensor_id);

CREATE TABLE IF NOT EXISTS sensor_events (
    id TEXT PRIMARY KEY NOT NULL,
    sensor_id TEXT REFERENCES sensors(id) ON DELETE SET NULL,
    hardware_sensor_id TEXT,
    sensor_name TEXT NOT NULL DEFAULT '',
    sensor_location TEXT NOT NULL DEFAULT '',
    event_topic TEXT NOT NULL CHECK (event_topic IN ('ALERT', 'WARN', 'FAIL')),
    severity TEXT NOT NULL CHECK (severity IN ('CRITICAL', 'WARNING')),
    content TEXT NOT NULL,
    siren_fired INTEGER NOT NULL DEFAULT 0 CHECK (siren_fired IN (0, 1)),
    acknowledged INTEGER NOT NULL DEFAULT 0 CHECK (acknowledged IN (0, 1)),
    acknowledged_at TEXT,
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_sensor_events_ack_created ON sensor_events(acknowledged, created_at);
CREATE INDEX IF NOT EXISTS idx_sensor_events_sensor_id ON sensor_events(sensor_id);

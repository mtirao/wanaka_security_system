-- Wanaka Security PostgreSQL Schema (IHP Source of Truth)
-- Regenerate Haskell types after editing with: build-generated-code

CREATE TYPE tenant_role AS ENUM (
    'role_admin',
    'role_operator',
    'role_viewer'
);

CREATE TYPE activity_content AS ENUM (
    'activity_armed',
    'activity_stay',
    'activity_away',
    'activity_custom',
    'activity_disarmed'
);

CREATE TYPE message_type AS ENUM (
    'message_info',
    'message_fail',
    'message_warn',
    'message_alert'
);

CREATE TYPE zone_state AS ENUM (
    'zone_enabled',
    'zone_disabled'
);

CREATE TYPE sensor_type AS ENUM (
    'sensor_door',
    'sensor_window',
    'sensor_motion',
    'sensor_smoke',
    'sensor_siren'
);

CREATE TYPE sensor_status AS ENUM (
    'sensor_active',
    'sensor_inactive',
    'sensor_triggered',
    'sensor_malfunctioning'
);

CREATE TYPE sensor_event_topic AS ENUM (
    'event_alert',
    'event_warn',
    'event_fail'
);

CREATE TYPE sensor_event_severity AS ENUM (
    'severity_critical',
    'severity_warning'
);

CREATE TABLE tenants (
    id UUID DEFAULT uuid_generate_v4() PRIMARY KEY NOT NULL,
    username TEXT NOT NULL UNIQUE,
    password_hash TEXT NOT NULL,
    status TEXT DEFAULT 'enabled' NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW() NOT NULL,
    role tenant_role DEFAULT 'role_viewer' NOT NULL
);

CREATE TABLE profiles (
    id UUID DEFAULT uuid_generate_v4() PRIMARY KEY NOT NULL,
    tenant_id UUID NOT NULL UNIQUE,
    cell_phone TEXT NOT NULL,
    email TEXT NOT NULL,
    first_name TEXT NOT NULL,
    last_name TEXT NOT NULL,
    phone TEXT DEFAULT '' NOT NULL,
    gender TEXT DEFAULT '' NOT NULL,
    address TEXT DEFAULT '' NOT NULL,
    city TEXT DEFAULT '' NOT NULL
);
CREATE INDEX profiles_tenant_id_index ON profiles (tenant_id);
ALTER TABLE profiles ADD CONSTRAINT profiles_ref_tenant_id FOREIGN KEY (tenant_id) REFERENCES tenants (id) ON DELETE CASCADE;

CREATE TABLE activities (
    id UUID DEFAULT uuid_generate_v4() PRIMARY KEY NOT NULL,
    content activity_content NOT NULL,
    tenant_id UUID DEFAULT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW() NOT NULL
);
CREATE INDEX activities_tenant_id_index ON activities (tenant_id);
CREATE INDEX activities_created_at_index ON activities (created_at);
ALTER TABLE activities ADD CONSTRAINT activities_ref_tenant_id FOREIGN KEY (tenant_id) REFERENCES tenants (id) ON DELETE SET NULL;

CREATE TABLE messages (
    id UUID DEFAULT uuid_generate_v4() PRIMARY KEY NOT NULL,
    content TEXT NOT NULL,
    message_type message_type NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW() NOT NULL
);
CREATE INDEX messages_created_at_index ON messages (created_at);

CREATE TABLE system_status (
    id UUID DEFAULT uuid_generate_v4() PRIMARY KEY NOT NULL,
    status TEXT NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW() NOT NULL
);

CREATE TABLE zones (
    id UUID DEFAULT uuid_generate_v4() PRIMARY KEY NOT NULL,
    name TEXT NOT NULL,
    state zone_state DEFAULT 'zone_enabled' NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW() NOT NULL,
    arm_stay BOOLEAN DEFAULT false NOT NULL,
    arm_away BOOLEAN DEFAULT true NOT NULL
);

CREATE TABLE sensors (
    id UUID DEFAULT uuid_generate_v4() PRIMARY KEY NOT NULL,
    sensor_type sensor_type NOT NULL,
    location TEXT NOT NULL,
    status sensor_status DEFAULT 'sensor_active' NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW() NOT NULL,
    arm_stay BOOLEAN DEFAULT false NOT NULL,
    arm_away BOOLEAN DEFAULT true NOT NULL,
    sensor_id UUID DEFAULT uuid_generate_v4() NOT NULL UNIQUE,
    name TEXT DEFAULT '' NOT NULL
);

CREATE TABLE zone_sensors (
    id UUID DEFAULT uuid_generate_v4() PRIMARY KEY NOT NULL,
    zone_id UUID NOT NULL,
    sensor_id UUID NOT NULL,
    UNIQUE (zone_id, sensor_id)
);
CREATE INDEX zone_sensors_zone_id_index ON zone_sensors (zone_id);
CREATE INDEX zone_sensors_sensor_id_index ON zone_sensors (sensor_id);
ALTER TABLE zone_sensors ADD CONSTRAINT zone_sensors_ref_zone_id FOREIGN KEY (zone_id) REFERENCES zones (id) ON DELETE CASCADE;
ALTER TABLE zone_sensors ADD CONSTRAINT zone_sensors_ref_sensor_id FOREIGN KEY (sensor_id) REFERENCES sensors (id) ON DELETE CASCADE;

CREATE TABLE activity_zones (
    id UUID DEFAULT uuid_generate_v4() PRIMARY KEY NOT NULL,
    activity_id UUID NOT NULL,
    zone_id UUID NOT NULL,
    UNIQUE (activity_id, zone_id)
);
CREATE INDEX activity_zones_activity_id_index ON activity_zones (activity_id);
CREATE INDEX activity_zones_zone_id_index ON activity_zones (zone_id);
ALTER TABLE activity_zones ADD CONSTRAINT activity_zones_ref_activity_id FOREIGN KEY (activity_id) REFERENCES activities (id) ON DELETE CASCADE;
ALTER TABLE activity_zones ADD CONSTRAINT activity_zones_ref_zone_id FOREIGN KEY (zone_id) REFERENCES zones (id) ON DELETE CASCADE;

CREATE TABLE activity_sensors (
    id UUID DEFAULT uuid_generate_v4() PRIMARY KEY NOT NULL,
    activity_id UUID NOT NULL,
    sensor_id UUID NOT NULL,
    UNIQUE (activity_id, sensor_id)
);
CREATE INDEX activity_sensors_activity_id_index ON activity_sensors (activity_id);
CREATE INDEX activity_sensors_sensor_id_index ON activity_sensors (sensor_id);
ALTER TABLE activity_sensors ADD CONSTRAINT activity_sensors_ref_activity_id FOREIGN KEY (activity_id) REFERENCES activities (id) ON DELETE CASCADE;
ALTER TABLE activity_sensors ADD CONSTRAINT activity_sensors_ref_sensor_id FOREIGN KEY (sensor_id) REFERENCES sensors (id) ON DELETE CASCADE;

CREATE TABLE sensor_events (
    id UUID DEFAULT uuid_generate_v4() PRIMARY KEY NOT NULL,
    sensor_id UUID DEFAULT NULL,
    hardware_sensor_id UUID DEFAULT NULL,
    sensor_name TEXT DEFAULT '' NOT NULL,
    sensor_location TEXT DEFAULT '' NOT NULL,
    event_topic sensor_event_topic NOT NULL,
    severity sensor_event_severity NOT NULL,
    content TEXT NOT NULL,
    siren_fired BOOLEAN DEFAULT false NOT NULL,
    acknowledged BOOLEAN DEFAULT false NOT NULL,
    acknowledged_at TIMESTAMP WITH TIME ZONE DEFAULT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW() NOT NULL
);
CREATE INDEX sensor_events_acknowledged_created_at_index ON sensor_events (acknowledged, created_at);
CREATE INDEX sensor_events_sensor_id_index ON sensor_events (sensor_id);
ALTER TABLE sensor_events ADD CONSTRAINT sensor_events_ref_sensor_id FOREIGN KEY (sensor_id) REFERENCES sensors (id) ON DELETE SET NULL;

-- Add RBAC roles on tenants, Stay/Away arming presets on zones & sensors,
-- and armed zone/sensor snapshot tables for activities.

CREATE TYPE tenant_role AS ENUM (
    'role_admin',
    'role_operator',
    'role_viewer'
);

ALTER TABLE tenants ADD COLUMN role tenant_role DEFAULT 'role_viewer' NOT NULL;

ALTER TABLE zones ADD COLUMN arm_stay BOOLEAN DEFAULT false NOT NULL;
ALTER TABLE zones ADD COLUMN arm_away BOOLEAN DEFAULT true NOT NULL;

ALTER TABLE sensors ADD COLUMN arm_stay BOOLEAN DEFAULT false NOT NULL;
ALTER TABLE sensors ADD COLUMN arm_away BOOLEAN DEFAULT true NOT NULL;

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

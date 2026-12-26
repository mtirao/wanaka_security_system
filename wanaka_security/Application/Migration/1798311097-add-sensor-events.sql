CREATE TYPE sensor_event_topic AS ENUM (
    'event_alert',
    'event_warn',
    'event_fail'
);

CREATE TYPE sensor_event_severity AS ENUM (
    'severity_critical',
    'severity_warning'
);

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

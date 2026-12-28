pub mod accounts;
pub mod activities;
pub mod dashboard;
pub mod messages;
pub mod profiles;
pub mod realtime;
pub mod relations;
pub mod sensors;
pub mod users;
pub mod zones;

use axum::{
    Json, Router,
    extract::State,
    routing::{get, patch, post},
};
use serde_json::json;
use tower_http::{
    cors::{Any, CorsLayer},
    trace::TraceLayer,
};

use crate::state::AppState;

async fn health(State(state): State<AppState>) -> Json<serde_json::Value> {
    Json(json!({
        "status": "ok",
        "service": "wanaka-security",
        "version": env!("CARGO_PKG_VERSION"),
        "mqttConnected": state.is_mqtt_connected(),
    }))
}

pub fn build_router(state: AppState) -> Router {
    let api = Router::new()
        // Health
        .route("/health", get(health))
        // Accounts & Auth
        .route("/accounts/tenant", post(accounts::create_tenant))
        .route("/accounts/login", post(accounts::login))
        .route("/accounts/me", get(accounts::get_me))
        .route("/accounts/password", post(accounts::change_own_password))
        // Profiles
        .route(
            "/profile",
            get(profiles::get_profile)
                .post(profiles::create_profile)
                .put(profiles::update_profile),
        )
        // Dashboard, Arm/Disarm & Sensor Events
        .route("/dashboard", get(dashboard::get_dashboard))
        .route("/arm/status", get(dashboard::arm_status))
        .route("/arm/stay", post(dashboard::arm_stay))
        .route("/arm/away", post(dashboard::arm_away))
        .route("/arm/custom", post(dashboard::arm_custom))
        .route("/arm/dismiss", post(dashboard::dismiss_arm))
        .route("/disarm", post(dashboard::disarm))
        .route("/events", get(dashboard::list_events))
        .route("/events/stream", get(realtime::sse_events))
        .route("/events/clear-all", post(dashboard::clear_events))
        .route("/events/{id}/acknowledge", post(dashboard::acknowledge_event))
        .route("/ws", get(realtime::ws_events))
        // Zones
        .route("/zone", get(zones::list_zones).post(zones::create_zone))
        .route(
            "/zone/{id}",
            patch(zones::update_zone).delete(zones::delete_zone),
        )
        .route(
            "/zone/{id}/sensors/{sensorId}",
            post(zones::attach_sensor).delete(zones::detach_sensor),
        )
        // Sensors & Auto Configuration
        .route(
            "/sensor",
            get(sensors::list_sensors).post(sensors::create_sensor),
        )
        .route(
            "/sensor/auto-configure",
            get(sensors::get_auto_configure).post(sensors::start_auto_configure),
        )
        .route(
            "/sensor/zone/{zoneId}",
            get(sensors::list_sensors_by_zone),
        )
        .route(
            "/sensor/{id}",
            patch(sensors::update_sensor).delete(sensors::delete_sensor),
        )
        // Relations
        .route(
            "/relation",
            get(relations::list_relations).post(relations::create_relation),
        )
        // Activities (Legacy + Direct)
        .route(
            "/activity",
            get(activities::list_activities).post(activities::create_activity),
        )
        .route(
            "/activity/{id}",
            get(activities::get_activity).delete(activities::delete_activity),
        )
        // Messages (Audit / Event Log)
        .route(
            "/message",
            get(messages::list_messages).post(messages::create_message),
        )
        .route("/message/{id}", get(messages::get_message))
        // Users & RBAC (Admin only)
        .route("/users", get(users::list_users).post(users::create_user))
        .route("/users/{id}/role", patch(users::update_user_role))
        .route("/users/{id}/status", patch(users::update_user_status))
        .route("/users/{id}/password", post(users::reset_user_password));

    let cors = CorsLayer::new()
        .allow_origin(Any)
        .allow_methods(Any)
        .allow_headers(Any);

    Router::new()
        .route("/health", get(health))
        .nest("/api/wanaka", api)
        .layer(cors)
        .layer(TraceLayer::new_for_http())
        .with_state(state)
}

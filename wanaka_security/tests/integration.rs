use std::sync::Arc;

use axum::{
    body::Body,
    http::{Method, Request, StatusCode, header},
};
use base64::{Engine as _, engine::general_purpose::STANDARD as BASE64};
use chrono::{Duration, Utc};
use http_body_util::BodyExt;
use serde_json::{Value, json};
use tokio::sync::Mutex;
use tower::ServiceExt;
use uuid::Uuid;
use wanaka_security::{
    api::build_router,
    config::Config,
    db::{ensure_admin_exists, init_pool},
    mqtt::{force_expire_arm_command, handle_mqtt_message, set_discovery_session_for_test},
    state::{AppState, MqttPublisher},
};

struct TestHarness {
    state: AppState,
    app: axum::Router,
    mqtt_log: Arc<Mutex<Vec<(String, String)>>>,
}

async fn setup() -> TestHarness {
    let config = Config::for_testing();
    let pool = init_pool(&config.database_url)
        .await
        .expect("init in-memory sqlite");
    ensure_admin_exists(&pool, &config)
        .await
        .expect("seed admin");
    let (publisher, mqtt_log) = MqttPublisher::mock();
    let state = AppState::new(pool, config, publisher);
    let app = build_router(state.clone());
    TestHarness {
        state,
        app,
        mqtt_log,
    }
}

async fn send_json(
    app: &axum::Router,
    method: Method,
    uri: &str,
    auth: Option<&str>,
    body: Option<Value>,
) -> (StatusCode, Value) {
    let mut builder = Request::builder().method(method).uri(uri);
    if let Some(a) = auth {
        builder = builder.header(header::AUTHORIZATION, a);
    }
    let req = if let Some(b) = body {
        builder = builder.header(header::CONTENT_TYPE, "application/json");
        builder
            .body(Body::from(serde_json::to_vec(&b).unwrap()))
            .unwrap()
    } else {
        builder.body(Body::empty()).unwrap()
    };

    let resp = app.clone().oneshot(req).await.unwrap();
    let status = resp.status();
    let bytes = resp.into_body().collect().await.unwrap().to_bytes();
    let val = if bytes.is_empty() {
        Value::Null
    } else {
        serde_json::from_slice(&bytes).unwrap_or(Value::String(
            String::from_utf8_lossy(&bytes).to_string(),
        ))
    };
    (status, val)
}

async fn login_basic(app: &axum::Router, user: &str, pass: &str) -> String {
    let creds = BASE64.encode(format!("{user}:{pass}"));
    let (st, val) = send_json(
        app,
        Method::POST,
        "/api/wanaka/accounts/login",
        Some(&format!("Basic {creds}")),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "login failed: {val}");
    format!("Bearer {}", val["accesstoken"].as_str().unwrap())
}

#[tokio::test]
async fn health_auth_rbac_and_profile_flow() {
    let h = setup().await;

    // 1. Public health
    let (st, body) = send_json(&h.app, Method::GET, "/api/wanaka/health", None, None).await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(body["status"], "ok");

    // 2. JSON login as seeded admin
    let (st, login_val) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/accounts/login",
        None,
        Some(json!({ "username": "admin", "password": "admin123" })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(login_val["tokentype"], "JWT");
    assert_eq!(login_val["user"]["role"], "ADMIN");
    let admin_bearer = format!("Bearer {}", login_val["accesstoken"].as_str().unwrap());

    // 3. Create viewer tenant via legacy public endpoint
    let (st, _) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/accounts/tenant",
        None,
        Some(json!({ "user": "viewer1", "password": "password123" })),
    )
    .await;
    assert_eq!(st, StatusCode::NO_CONTENT);
    let viewer_bearer = login_basic(&h.app, "viewer1", "password123").await;

    // 4. Viewer can read dashboard & me, but cannot create zones or manage users
    let (st, me) = send_json(
        &h.app,
        Method::GET,
        "/api/wanaka/accounts/me",
        Some(&viewer_bearer),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(me["user"]["role"], "VIEWER");

    let (st, _) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/zone",
        Some(&viewer_bearer),
        Some(json!({ "name": "Perimeter", "state": "ENABLED" })),
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN);

    let (st, _) = send_json(
        &h.app,
        Method::GET,
        "/api/wanaka/users",
        Some(&viewer_bearer),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN);

    // 5. Admin creates operator user, cannot demote or disable last admin
    let (st, op_user) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/users",
        Some(&admin_bearer),
        Some(json!({ "username": "op1", "password": "secret123", "role": "OPERATOR" })),
    )
    .await;
    assert_eq!(st, StatusCode::CREATED);
    assert_eq!(op_user["role"], "OPERATOR");

    let admin_id = login_val["user"]["id"].as_str().unwrap();
    let (st, _) = send_json(
        &h.app,
        Method::PATCH,
        &format!("/api/wanaka/users/{admin_id}/role"),
        Some(&admin_bearer),
        Some(json!({ "role": "OPERATOR" })),
    )
    .await;
    assert_eq!(st, StatusCode::BAD_REQUEST);

    let (st, _) = send_json(
        &h.app,
        Method::PATCH,
        &format!("/api/wanaka/users/{admin_id}/status"),
        Some(&admin_bearer),
        Some(json!({ "status": "disabled" })),
    )
    .await;
    assert_eq!(st, StatusCode::BAD_REQUEST);

    // 6. Profile CRUD
    let (st, _) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/profile",
        Some(&admin_bearer),
        Some(json!({
            "cellphone": "+15550001111",
            "email": "admin@wanaka.local",
            "firstname": "Alice",
            "lastname": "Admin"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::NO_CONTENT);

    let (st, prof) = send_json(
        &h.app,
        Method::GET,
        "/api/wanaka/profile",
        Some(&admin_bearer),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(prof["firstname"], "Alice");

    // 7. Invalid UUID cleanly returns 400
    let (st, _) = send_json(
        &h.app,
        Method::GET,
        "/api/wanaka/activity/not-a-uuid",
        Some(&admin_bearer),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn mqtt_auto_configuration_3h_window_and_upsert() {
    let h = setup().await;
    let admin = login_basic(&h.app, "admin", "admin123").await;

    // Trigger Auto Configuration
    let (st, disc) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/sensor/auto-configure",
        Some(&admin),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(disc["active"], true);
    let req_id = disc["requestId"].as_str().unwrap().to_string();

    // Verify outbound MQTT discover payload on "info"
    {
        let logs = h.mqtt_log.lock().await;
        assert_eq!(logs.len(), 1);
        assert_eq!(logs[0].0, "info");
        let parsed: Value = serde_json::from_str(&logs[0].1).unwrap();
        assert_eq!(parsed["action"], "discover");
        assert_eq!(parsed["requestId"], req_id);
    }

    // Multiple sensors register with the same requestId
    let door_hw = Uuid::new_v4();
    let pir_hw = Uuid::new_v4();
    let reg1 = json!({
        "action": "register",
        "requestId": req_id,
        "id": door_hw,
        "name": "Front Door",
        "type": "DOOR",
        "location": "Entrance"
    });
    let reg2 = json!({
        "action": "register",
        "requestId": req_id,
        "id": pir_hw,
        "name": "Hall PIR",
        "type": "MOTION",
        "location": "Hallway"
    });
    handle_mqtt_message(&h.state, "info", &reg1.to_string())
        .await
        .unwrap();
    handle_mqtt_message(&h.state, "info", &reg2.to_string())
        .await
        .unwrap();

    // Mismatched requestId is rejected
    let rogue_hw = Uuid::new_v4();
    let reg_bad = json!({
        "action": "register",
        "requestId": Uuid::new_v4(),
        "id": rogue_hw,
        "name": "Rogue",
        "type": "DOOR",
        "location": "Backyard"
    });
    let (msg, _) = handle_mqtt_message(&h.state, "info", &reg_bad.to_string())
        .await
        .unwrap();
    assert_eq!(msg.message_type.as_api_str(), "WARN");

    // Verify 2 sensors created with smart STAY defaults (DOOR=true, MOTION=false)
    let (st, sensors) = send_json(&h.app, Method::GET, "/api/wanaka/sensor", Some(&admin), None).await;
    assert_eq!(st, StatusCode::OK);
    let arr = sensors.as_array().unwrap();
    assert_eq!(arr.len(), 2);
    let door = arr
        .iter()
        .find(|s| s["sensorId"] == door_hw.to_string())
        .unwrap();
    let pir = arr
        .iter()
        .find(|s| s["sensorId"] == pir_hw.to_string())
        .unwrap();
    assert_eq!(door["armStay"], true);
    assert_eq!(pir["armStay"], false);

    // Expired discovery session rejects new registrations
    let expired_id = Uuid::new_v4();
    set_discovery_session_for_test(&h.state, expired_id, Utc::now() - Duration::seconds(10)).await;
    let reg_expired = json!({
        "action": "register",
        "requestId": expired_id,
        "id": Uuid::new_v4(),
        "name": "Late Sensor",
        "type": "WINDOW",
        "location": "Kitchen"
    });
    let (msg, _) = handle_mqtt_message(&h.state, "info", &reg_expired.to_string())
        .await
        .unwrap();
    assert_eq!(msg.message_type.as_api_str(), "WARN");
}

#[tokio::test]
async fn arm_ack_flow_alert_siren_fire_and_disarm_silence() {
    let h = setup().await;
    let admin = login_basic(&h.app, "admin", "admin123").await;
    let mut rx = h.state.events_tx.subscribe();

    // Create a STAY zone, a DOOR sensor, and a SIREN sensor
    let (st, zone_val) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/zone",
        Some(&admin),
        Some(json!({ "name": "Perimeter", "state": "ENABLED", "armStay": true, "armAway": true })),
    )
    .await;
    assert_eq!(st, StatusCode::CREATED);
    let zone_id = zone_val["id"].as_str().unwrap();

    let door_hw = Uuid::new_v4();
    let (st, _) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/sensor",
        Some(&admin),
        Some(json!({
            "sensorId": door_hw,
            "name": "Front Door",
            "type": "DOOR",
            "location": "Front Entrance",
            "status": "ACTIVE",
            "armStay": true,
            "armAway": true,
            "zoneIds": [zone_id]
        })),
    )
    .await;
    assert_eq!(st, StatusCode::CREATED);

    let siren_hw = Uuid::new_v4();
    let (st, _) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/sensor",
        Some(&admin),
        Some(json!({
            "sensorId": siren_hw,
            "name": "Main Siren",
            "type": "SIREN",
            "location": "Hallway",
            "status": "ACTIVE",
            "armStay": true,
            "armAway": true,
            "zoneIds": [zone_id]
        })),
    )
    .await;
    assert_eq!(st, StatusCode::CREATED);

    // 1. Alert while DISARMED -> yellow (WARNING), no Siren fired
    let alert_payload = json!({ "id": door_hw, "message": "Front door opened" }).to_string();
    let (_, triggered) = handle_mqtt_message(&h.state, "alert", &alert_payload)
        .await
        .unwrap();
    assert!(!triggered);
    let (_, dash) = send_json(&h.app, Method::GET, "/api/wanaka/dashboard", Some(&admin), None).await;
    assert_eq!(dash["isArmed"], false);
    assert_eq!(dash["sirenActive"], false);
    assert_eq!(dash["activeEvents"][0]["severity"], "WARNING");

    // Clear notice
    let (st, _) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/events/clear-all",
        Some(&admin),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);

    // 2. Arm STAY -> publishes MQTT arm command, stays PENDING until both sensors ACK
    let (st, arm_resp) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/arm/stay",
        Some(&admin),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(arm_resp["state"], "PENDING");
    assert_eq!(arm_resp["totalCount"], 2);
    let req_id = arm_resp["requestId"].as_str().unwrap();

    // First ACK (door) -> still PENDING
    let ack1 = json!({ "action": "ack", "requestId": req_id, "id": door_hw, "status": "ok" });
    handle_mqtt_message(&h.state, "info", &ack1.to_string())
        .await
        .unwrap();
    let (_, status1) = send_json(&h.app, Method::GET, "/api/wanaka/arm/status", Some(&admin), None).await;
    assert_eq!(status1["state"], "PENDING");
    assert_eq!(status1["confirmedCount"], 1);

    // Second ACK (siren) -> COMPLETED & DB armed!
    let ack2 = json!({ "action": "ack", "requestId": req_id, "id": siren_hw, "status": "ok" });
    handle_mqtt_message(&h.state, "info", &ack2.to_string())
        .await
        .unwrap();
    let (_, status2) = send_json(&h.app, Method::GET, "/api/wanaka/arm/status", Some(&admin), None).await;
    assert_eq!(status2["state"], "COMPLETED");
    assert_eq!(status2["confirmedCount"], 2);

    // 3. Alert while ARMED -> CRITICAL, Siren fired on MQTT "info"
    let (_, triggered) = handle_mqtt_message(&h.state, "alert", &alert_payload)
        .await
        .unwrap();
    assert!(triggered);

    {
        let logs = h.mqtt_log.lock().await;
        let last = logs.last().unwrap();
        assert_eq!(last.0, "info");
        let cmd: Value = serde_json::from_str(&last.1).unwrap();
        assert_eq!(cmd["action"], "fire");
        assert_eq!(cmd["sirens"][0], siren_hw.to_string());
    }

    let (_, dash) = send_json(&h.app, Method::GET, "/api/wanaka/dashboard", Some(&admin), None).await;
    assert_eq!(dash["isArmed"], true);
    assert_eq!(dash["mode"], "STAY");
    assert_eq!(dash["sirenActive"], true);
    assert_eq!(dash["activeEvents"][0]["severity"], "CRITICAL");

    // 4. Disarm -> immediately publishes Siren "silence" + "disarm" command
    let (st, disarm_resp) = send_json(&h.app, Method::POST, "/api/wanaka/disarm", Some(&admin), None).await;
    assert_eq!(st, StatusCode::OK);
    let disarm_req_id = Uuid::parse_str(disarm_resp["requestId"].as_str().unwrap()).unwrap();

    // Verify silence was published
    {
        let logs = h.mqtt_log.lock().await;
        let has_silence = logs.iter().any(|(topic, payload)| {
            topic == "info"
                && serde_json::from_str::<Value>(payload)
                    .map(|v| v["action"] == "silence")
                    .unwrap_or(false)
        });
        assert!(has_silence, "Expected silence command on disarm");
    }

    // 5. Simulate timeout on disarm -> still disarms & reports COMPLETED_WITH_ERRORS
    let expired = force_expire_arm_command(&h.state, disarm_req_id)
        .await
        .unwrap();
    assert!(expired);

    let (_, final_status) = send_json(&h.app, Method::GET, "/api/wanaka/arm/status", Some(&admin), None).await;
    assert_eq!(final_status["state"], "COMPLETED_WITH_ERRORS");

    let (_, dash_after) = send_json(&h.app, Method::GET, "/api/wanaka/dashboard", Some(&admin), None).await;
    assert_eq!(dash_after["isArmed"], false);
    assert_eq!(dash_after["mode"], "DISARMED");
    assert_eq!(dash_after["activeEvents"].as_array().unwrap().len(), 0);

    // 6. Verify realtime events were broadcast
    assert!(rx.try_recv().is_ok(), "Expected realtime events on broadcast channel");
}

#[tokio::test]
async fn smoke_24x7_warn_fail_acknowledge_custom_arm_and_legacy_endpoints() {
    let h = setup().await;
    let admin = login_basic(&h.app, "admin", "admin123").await;

    // Create smoke sensor and siren (system is DISARMED)
    let smoke_hw = Uuid::new_v4();
    let (st, smoke_created) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/sensor",
        Some(&admin),
        Some(json!({
            "sensorId": smoke_hw,
            "name": "Kitchen Smoke",
            "type": "SMOKE",
            "location": "Kitchen",
            "status": "ACTIVE"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::CREATED);
    let smoke_db_id = smoke_created["id"].as_str().unwrap();

    let siren_hw = Uuid::new_v4();
    let (st, _) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/sensor",
        Some(&admin),
        Some(json!({
            "sensorId": siren_hw,
            "name": "Siren",
            "type": "SIREN",
            "location": "Hall",
            "status": "ACTIVE"
        })),
    )
    .await;
    assert_eq!(st, StatusCode::CREATED);

    // 1. SMOKE alert while DISARMED still triggers CRITICAL alarm and fires Siren
    let (_, triggered) = handle_mqtt_message(
        &h.state,
        "alert",
        &json!({ "id": smoke_hw, "message": "Smoke detected!" }).to_string(),
    )
    .await
    .unwrap();
    assert!(triggered);

    // 2. WARN and FAIL events
    handle_mqtt_message(
        &h.state,
        "warn",
        &json!({ "id": smoke_hw, "message": "Battery 10%" }).to_string(),
    )
    .await
    .unwrap();
    handle_mqtt_message(
        &h.state,
        "fail",
        &json!({ "id": smoke_hw, "message": "Tamper switch fault" }).to_string(),
    )
    .await
    .unwrap();

    let (_, events) = send_json(&h.app, Method::GET, "/api/wanaka/events", Some(&admin), None).await;
    let arr = events.as_array().unwrap();
    assert_eq!(arr.len(), 3);
    // Critical events sorted before warning events
    assert_eq!(arr[0]["severity"], "CRITICAL");
    assert_eq!(arr[1]["severity"], "CRITICAL");
    assert_eq!(arr[2]["severity"], "WARNING");

    // Acknowledge both critical events -> sensor status restored to ACTIVE
    for ev in &arr[0..2] {
        let ev_id = ev["id"].as_str().unwrap();
        let (st, _) = send_json(
            &h.app,
            Method::POST,
            &format!("/api/wanaka/events/{ev_id}/acknowledge"),
            Some(&admin),
            None,
        )
        .await;
        assert_eq!(st, StatusCode::OK);
    }
    let (_, sensors) = send_json(&h.app, Method::GET, "/api/wanaka/sensor", Some(&admin), None).await;
    let smoke_row = sensors
        .as_array()
        .unwrap()
        .iter()
        .find(|s| s["id"] == smoke_db_id)
        .unwrap();
    assert_eq!(smoke_row["status"], "ACTIVE");

    // 3. CUSTOM arm with sensor error ACK completes with errors
    let (st, custom_arm) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/arm/custom",
        Some(&admin),
        Some(json!({ "zoneIds": [], "sensorIds": [smoke_db_id] })),
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    let req_id = custom_arm["requestId"].as_str().unwrap();
    handle_mqtt_message(
        &h.state,
        "info",
        &json!({ "action": "ack", "requestId": req_id, "id": smoke_hw, "status": "error", "error": "Low voltage" }).to_string(),
    )
    .await
    .unwrap();
    let (_, arm_st) = send_json(&h.app, Method::GET, "/api/wanaka/arm/status", Some(&admin), None).await;
    assert_eq!(arm_st["state"], "COMPLETED_WITH_ERRORS");
    assert_eq!(arm_st["failedCount"], 1);

    // 4. Legacy zone/relation/activity/message endpoints
    let (st, zone_val) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/zone",
        Some(&admin),
        Some(json!({ "name": "Kitchen", "state": "ENABLED" })),
    )
    .await;
    assert_eq!(st, StatusCode::CREATED);
    let zone_id = zone_val["id"].as_str().unwrap();

    let (st, _) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/relation",
        Some(&admin),
        Some(json!({ "zone": zone_id, "sensor": smoke_db_id })),
    )
    .await;
    assert_eq!(st, StatusCode::CREATED);

    let (st, zone_sensors) = send_json(
        &h.app,
        Method::GET,
        &format!("/api/wanaka/sensor/zone/{zone_id}"),
        Some(&admin),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(zone_sensors.as_array().unwrap().len(), 1);

    let (st, msg_created) = send_json(
        &h.app,
        Method::POST,
        "/api/wanaka/message",
        Some(&admin),
        Some(json!({ "messageContent": "Test log", "messageType": "ERROR" })),
    )
    .await;
    assert_eq!(st, StatusCode::CREATED);
    let msg_id = msg_created["success"].as_str().unwrap();
    let (st, msg_fetched) = send_json(
        &h.app,
        Method::GET,
        &format!("/api/wanaka/message/{msg_id}"),
        Some(&admin),
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(msg_fetched["messageType"], "ERROR");

    // 5. SSE stream auth guard (401 without token, 200 with ?token=)
    let req_unauth = Request::builder()
        .method(Method::GET)
        .uri("/api/wanaka/events/stream")
        .body(Body::empty())
        .unwrap();
    let resp_unauth = h.app.clone().oneshot(req_unauth).await.unwrap();
    assert_eq!(resp_unauth.status(), StatusCode::UNAUTHORIZED);

    let raw_jwt = admin.strip_prefix("Bearer ").unwrap();
    let req_auth = Request::builder()
        .method(Method::GET)
        .uri(format!("/api/wanaka/events/stream?token={raw_jwt}"))
        .body(Body::empty())
        .unwrap();
    let resp_auth = h.app.clone().oneshot(req_auth).await.unwrap();
    assert_eq!(resp_auth.status(), StatusCode::OK);
}

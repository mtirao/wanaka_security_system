use std::env;

#[derive(Clone, Debug)]
pub struct Config {
    pub bind_addr: String,
    pub port: u16,
    pub database_url: String,
    pub mqtt_broker_uri: String,
    pub jwt_secret: String,
    pub admin_user: String,
    pub admin_password: Option<String>,
    pub arm_timeout_seconds: u64,
    pub discovery_window_seconds: i64,
    pub mqtt_enabled: bool,
}

impl Config {
    pub fn from_env() -> Self {
        let bind_addr = env::var("BIND_ADDR").unwrap_or_else(|_| "0.0.0.0".to_string());
        let port = env::var("PORT")
            .ok()
            .and_then(|v| v.parse::<u16>().ok())
            .unwrap_or(8000);
        let database_url = env::var("DATABASE_URL")
            .ok()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| "sqlite://data/wanaka.db?mode=rwc".to_string());
        let mqtt_broker_uri = env::var("MQTT_BROKER_URI")
            .ok()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| "mqtt://localhost:1883".to_string());
        let jwt_secret = env::var("WANAKA_JWT_SECRET")
            .ok()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| {
                tracing::warn!(
                    "WANAKA_JWT_SECRET is not set; using development fallback secret (set WANAKA_JWT_SECRET in production)"
                );
                "wanaka-dev-jwt-secret-override-in-production".to_string()
            });
        let admin_user = env::var("WANAKA_ADMIN_USER")
            .ok()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| "admin".to_string());
        let admin_password = env::var("WANAKA_ADMIN_PASSWORD")
            .ok()
            .filter(|s| !s.trim().is_empty());
        let arm_timeout_seconds = env::var("WANAKA_ARM_TIMEOUT_SECONDS")
            .ok()
            .and_then(|v| v.parse::<u64>().ok())
            .filter(|&n| n > 0)
            .unwrap_or(600);
        let discovery_window_seconds = env::var("WANAKA_DISCOVERY_WINDOW_SECONDS")
            .ok()
            .and_then(|v| v.parse::<i64>().ok())
            .filter(|&n| n > 0)
            .unwrap_or(3 * 3600);
        let mqtt_enabled = env::var("WANAKA_MQTT_ENABLED")
            .map(|v| !matches!(v.to_lowercase().as_str(), "0" | "false" | "no"))
            .unwrap_or(true);

        Self {
            bind_addr,
            port,
            database_url,
            mqtt_broker_uri,
            jwt_secret,
            admin_user,
            admin_password,
            arm_timeout_seconds,
            discovery_window_seconds,
            mqtt_enabled,
        }
    }

    pub fn for_testing() -> Self {
        Self {
            bind_addr: "127.0.0.1".to_string(),
            port: 0,
            database_url: "sqlite::memory:".to_string(),
            mqtt_broker_uri: "mqtt://127.0.0.1:1883".to_string(),
            jwt_secret: "test-jwt-secret-key-for-wanaka-security".to_string(),
            admin_user: "admin".to_string(),
            admin_password: Some("admin123".to_string()),
            arm_timeout_seconds: 5,
            discovery_window_seconds: 3 * 3600,
            mqtt_enabled: false,
        }
    }
}

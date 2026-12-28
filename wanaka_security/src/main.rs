use std::net::SocketAddr;

use tokio::net::TcpListener;
use tracing_subscriber::{EnvFilter, fmt};
use wanaka_security::{
    api::build_router,
    config::Config,
    db::{ensure_admin_exists, init_pool},
    mqtt::spawn_mqtt_worker,
    state::{AppState, MqttPublisher},
};

#[tokio::main]
async fn main() {
    let filter = EnvFilter::try_from_default_env()
        .unwrap_or_else(|_| EnvFilter::new("wanaka_security=info,tower_http=info"));
    fmt().with_env_filter(filter).init();

    let config = Config::from_env();
    let pool = init_pool(&config.database_url)
        .await
        .expect("Failed to initialize SQLite database");

    ensure_admin_exists(&pool, &config)
        .await
        .expect("Failed to bootstrap initial Admin user");

    let state = AppState::new(pool.clone(), config.clone(), MqttPublisher::live());
    let mqtt_handle = spawn_mqtt_worker(state.clone());

    let app = build_router(state);
    let addr: SocketAddr = format!("{}:{}", config.bind_addr, config.port)
        .parse()
        .expect("Invalid BIND_ADDR or PORT");

    let listener = TcpListener::bind(addr)
        .await
        .expect("Failed to bind TCP listener");

    tracing::info!(
        %addr,
        db = %config.database_url,
        mqtt = %config.mqtt_broker_uri,
        "Wanaka Security Rust backend listening"
    );

    axum::serve(listener, app)
        .with_graceful_shutdown(shutdown_signal())
        .await
        .expect("HTTP server terminated unexpectedly");

    mqtt_handle.abort();
    pool.close().await;
    tracing::info!("Wanaka Security backend shut down cleanly");
}

async fn shutdown_signal() {
    let ctrl_c = async {
        let _ = tokio::signal::ctrl_c().await;
    };

    #[cfg(unix)]
    let terminate = async {
        if let Ok(mut sig) =
            tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())
        {
            sig.recv().await;
        }
    };

    #[cfg(not(unix))]
    let terminate = std::future::pending::<()>();

    tokio::select! {
        _ = ctrl_c => {},
        _ = terminate => {},
    }
    tracing::info!("Shutdown signal received");
}

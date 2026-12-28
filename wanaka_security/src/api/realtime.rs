use std::{convert::Infallible, time::Duration};

use axum::{
    extract::{
        Query, State,
        ws::{Message as WsMessage, WebSocket, WebSocketUpgrade},
    },
    http::HeaderMap,
    response::{
        IntoResponse,
        sse::{Event, KeepAlive, Sse},
    },
};
use chrono::Utc;
use futures_util::{SinkExt, StreamExt};
use serde::Deserialize;
use tokio_stream::wrappers::BroadcastStream;

use crate::{
    auth::{authenticate_token, extract_bearer_from_headers},
    error::{AppError, AppResult},
    models::RealtimeEvent,
    state::AppState,
};

#[derive(Deserialize)]
pub struct StreamAuthQuery {
    pub token: Option<String>,
}

async fn resolve_stream_auth(
    state: &AppState,
    headers: &HeaderMap,
    query: &StreamAuthQuery,
) -> AppResult<()> {
    let token = extract_bearer_from_headers(headers)
        .or_else(|| query.token.clone().filter(|t| !t.trim().is_empty()))
        .ok_or_else(|| AppError::unauthorized("Unauthorized"))?;
    authenticate_token(state, &token).await?;
    Ok(())
}

/// Server-Sent Events endpoint: `GET /api/wanaka/events/stream`
/// Supports `Authorization: Bearer <jwt>` or `?token=<jwt>`.
pub async fn sse_events(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<StreamAuthQuery>,
) -> AppResult<Sse<impl futures_util::Stream<Item = Result<Event, Infallible>>>> {
    resolve_stream_auth(&state, &headers, &query).await?;

    let initial = RealtimeEvent::Connected {
        server_time: Utc::now(),
        mqtt_connected: state.is_mqtt_connected(),
    };
    let rx = state.events_tx.subscribe();

    let init_stream = futures_util::stream::once(async move {
        let data = serde_json::to_string(&initial).unwrap_or_else(|_| "{}".to_string());
        Ok::<Event, Infallible>(Event::default().event("connected").data(data))
    });

    let live_stream = BroadcastStream::new(rx).filter_map(|res| async move {
        match res {
            Ok(ev) => {
                let data = serde_json::to_string(&ev).ok()?;
                Some(Ok::<Event, Infallible>(
                    Event::default().event("update").data(data),
                ))
            }
            Err(_) => None,
        }
    });

    let combined = init_stream.chain(live_stream);

    Ok(Sse::new(combined).keep_alive(
        KeepAlive::new()
            .interval(Duration::from_secs(20))
            .text("ping"),
    ))
}

/// WebSocket endpoint: `GET /api/wanaka/ws`
/// Supports `Authorization: Bearer <jwt>` or `?token=<jwt>`.
pub async fn ws_events(
    ws: WebSocketUpgrade,
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<StreamAuthQuery>,
) -> AppResult<impl IntoResponse> {
    resolve_stream_auth(&state, &headers, &query).await?;
    Ok(ws.on_upgrade(move |socket| handle_ws_connection(socket, state)))
}

async fn handle_ws_connection(socket: WebSocket, state: AppState) {
    let (mut sender, mut receiver) = socket.split();

    let initial = RealtimeEvent::Connected {
        server_time: Utc::now(),
        mqtt_connected: state.is_mqtt_connected(),
    };
    if let Ok(text) = serde_json::to_string(&initial)
        && sender.send(WsMessage::Text(text.into())).await.is_err()
    {
        return;
    }

    let mut rx = state.events_tx.subscribe();
    let mut ping_interval = tokio::time::interval(Duration::from_secs(25));

    loop {
        tokio::select! {
            _ = ping_interval.tick() => {
                if sender.send(WsMessage::Ping(Vec::new().into())).await.is_err() {
                    break;
                }
            }
            ev = rx.recv() => {
                match ev {
                    Ok(event) => {
                        if let Ok(text) = serde_json::to_string(&event)
                            && sender.send(WsMessage::Text(text.into())).await.is_err()
                        {
                            break;
                        }
                    }
                    Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(tokio::sync::broadcast::error::RecvError::Closed) => break,
                }
            }
            incoming = receiver.next() => {
                match incoming {
                    Some(Ok(WsMessage::Ping(data))) => {
                        if sender.send(WsMessage::Pong(data)).await.is_err() {
                            break;
                        }
                    }
                    Some(Ok(WsMessage::Close(_))) | None => break,
                    Some(Err(_)) => break,
                    _ => {}
                }
            }
        }
    }
}

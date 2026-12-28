use axum::{
    Json,
    extract::{Path, Query, State},
    http::StatusCode,
    response::IntoResponse,
};
use serde::Deserialize;
use serde_json::json;

use crate::{
    auth::{AuthTenant, OperatorTenant},
    db::{insert_message, parse_uuid, row_to_message},
    error::{AppError, AppResult},
    models::{MessageDto, MessageType},
    state::AppState,
};

#[derive(Deserialize)]
pub struct MessagesQuery {
    pub limit: Option<i64>,
    pub offset: Option<i64>,
    #[serde(rename = "type")]
    pub message_type: Option<String>,
}

pub async fn list_messages(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
    Query(q): Query<MessagesQuery>,
) -> AppResult<Json<Vec<MessageDto>>> {
    let limit = q.limit.unwrap_or(100).clamp(1, 500);
    let offset = q.offset.unwrap_or(0).max(0);

    let rows = if let Some(raw_type) = q.message_type.as_deref() {
        let mt = MessageType::parse(raw_type)
            .ok_or_else(|| AppError::bad_request(format!("Unknown message type: {raw_type}")))?;
        sqlx::query(
            "SELECT id, content, message_type, created_at FROM messages
             WHERE message_type = ?
             ORDER BY created_at DESC LIMIT ? OFFSET ?",
        )
        .bind(mt.as_db_str())
        .bind(limit)
        .bind(offset)
        .fetch_all(&state.pool)
        .await?
    } else {
        sqlx::query(
            "SELECT id, content, message_type, created_at FROM messages
             ORDER BY created_at DESC LIMIT ? OFFSET ?",
        )
        .bind(limit)
        .bind(offset)
        .fetch_all(&state.pool)
        .await?
    };

    let msgs: Vec<MessageDto> = rows
        .iter()
        .map(row_to_message)
        .collect::<AppResult<Vec<_>>>()?
        .iter()
        .map(MessageDto::from)
        .collect();

    Ok(Json(msgs))
}

pub async fn get_message(
    State(state): State<AppState>,
    AuthTenant(_tenant): AuthTenant,
    Path(id_raw): Path<String>,
) -> AppResult<Json<MessageDto>> {
    let id = parse_uuid(&id_raw)?;
    let row = sqlx::query(
        "SELECT id, content, message_type, created_at FROM messages WHERE id = ?",
    )
    .bind(id.to_string())
    .fetch_optional(&state.pool)
    .await?
    .ok_or_else(|| AppError::not_found("Message not found"))?;

    let msg = row_to_message(&row)?;
    Ok(Json(MessageDto::from(&msg)))
}

pub async fn create_message(
    State(state): State<AppState>,
    OperatorTenant(_tenant): OperatorTenant,
    Json(payload): Json<MessageDto>,
) -> AppResult<impl IntoResponse> {
    let created = insert_message(
        &state.pool,
        payload.message_type,
        &payload.message_content,
    )
    .await?;

    Ok((
        StatusCode::CREATED,
        Json(json!({ "success": created.id.to_string() })),
    ))
}

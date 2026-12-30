use std::time::Duration;

use axum::body::Bytes;
use axum::extract::{DefaultBodyLimit, Path as AxumPath, State};
use axum::http::{HeaderMap, StatusCode};
use axum::routing::{get, post};
use axum::{Json, Router};
use base64::engine::general_purpose::STANDARD as BASE64;
use base64::Engine;
use idevice::usbmuxd::{UsbmuxdAddr, UsbmuxdConnection};
use isideload::auth::apple_account::TwoFactorCallbackResponse;
use isideload::util::device::IdeviceInfo;
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use crate::install;
use crate::models::{AppState, Job, Responder};
use crate::wireguard::{self, WireGuardInfo};

const MAX_IPA_SIZE: u64 = 512 * 1024 * 1024;

pub fn router(state: AppState) -> Router {
    Router::new()
        .route("/api/status", get(status))
        .route("/api/install", post(start_install))
        .route("/api/install-signed", post(install_signed))
        .route("/api/wireguard/peer", post(register_peer))
        .route("/api/jobs/{id}", get(job_status))
        .route("/api/jobs/{id}/2fa", post(submit_two_factor))
        .route("/api/jobs/{id}/certs", post(submit_certificates))
        .route("/api/jobs/{id}/abort", post(abort_job))
        .layer(DefaultBodyLimit::max(MAX_IPA_SIZE as usize))
        .with_state(state)
}

fn api_error(status: StatusCode, message: impl Into<String>) -> (StatusCode, Json<Value>) {
    (status, Json(json!({ "error": message.into() })))
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct DeviceSummary {
    name: String,
    udid: String,
    version: String,
}

async fn connected_device() -> Option<DeviceSummary> {
    let mut conn = UsbmuxdConnection::default().await.ok()?;
    let devices = conn.get_devices().await.ok()?;
    let device = devices.into_iter().next()?;
    let addr = UsbmuxdAddr::from_env_var().unwrap_or_default();
    let provider = device.to_provider(addr, "sideloom-helper");
    let info = tokio::time::timeout(
        Duration::from_secs(4),
        IdeviceInfo::from_device(&provider),
    )
    .await
    .ok()?
    .ok()?;
    Some(DeviceSummary {
        name: info.name,
        udid: info.udid,
        version: info.version,
    })
}

async fn status(State(state): State<AppState>) -> Json<Value> {
    let device = connected_device().await;
    let wg = state
        .wireguard
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone();
    let wg_info = wireguard::info(&state.data_dir, &wg);
    Json(json!({
        "name": "Sideloom Helper",
        "version": env!("CARGO_PKG_VERSION"),
        "device": device,
        "wireguard": wg_info,
    }))
}

fn header_text(headers: &HeaderMap, name: &str) -> Option<String> {
    headers
        .get(name)
        .and_then(|value| value.to_str().ok())
        .map(|value| value.trim().to_string())
        .filter(|value| !value.is_empty())
}

fn header_base64(headers: &HeaderMap, name: &str) -> Option<String> {
    let raw = header_text(headers, name)?;
    let decoded = BASE64.decode(raw).ok()?;
    String::from_utf8(decoded).ok()
}

async fn start_install(
    State(state): State<AppState>,
    headers: HeaderMap,
    body: Bytes,
) -> Result<Json<Value>, (StatusCode, Json<Value>)> {
    let email = header_base64(&headers, "x-sideloom-email")
        .ok_or_else(|| api_error(StatusCode::BAD_REQUEST, "Не передан Apple ID"))?;
    let password = header_base64(&headers, "x-sideloom-password")
        .ok_or_else(|| api_error(StatusCode::BAD_REQUEST, "Не передан пароль Apple ID"))?;
    let anisette = header_base64(&headers, "x-sideloom-anisette")
        .unwrap_or_else(|| "ani.iloader.app".to_string());

    if body.is_empty() {
        return Err(api_error(StatusCode::BAD_REQUEST, "Пустой IPA"));
    }
    if body.len() as u64 > MAX_IPA_SIZE {
        return Err(api_error(
            StatusCode::PAYLOAD_TOO_LARGE,
            "IPA больше 512 МБ",
        ));
    }

    let id = Uuid::new_v4().to_string();
    let ipa_path = state.data_dir.join(format!("install-{id}.ipa"));
    if let Err(error) = tokio::fs::write(&ipa_path, &body).await {
        return Err(api_error(
            StatusCode::INTERNAL_SERVER_ERROR,
            format!("Не удалось сохранить IPA: {error}"),
        ));
    }

    let job = Job::new(id.clone());
    state
        .jobs
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert(id.clone(), job.clone());
    install::spawn(
        state.clone(),
        job,
        ipa_path,
        email,
        password,
        anisette,
    );
    println!("[job {id}] установка запущена");
    Ok(Json(json!({ "jobId": id })))
}

fn find_job(
    state: &AppState,
    id: &str,
) -> Result<std::sync::Arc<Job>, (StatusCode, Json<Value>)> {
    state
        .jobs
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(id)
        .cloned()
        .ok_or_else(|| api_error(StatusCode::NOT_FOUND, "Задача установки не найдена"))
}

async fn install_signed(
    State(state): State<AppState>,
    body: Bytes,
) -> Result<Json<Value>, (StatusCode, Json<Value>)> {
    if body.is_empty() {
        return Err(api_error(StatusCode::BAD_REQUEST, "Пустой IPA"));
    }

    let id = Uuid::new_v4().to_string();
    let ipa_path = state.data_dir.join(format!("signed-{id}.ipa"));
    tokio::fs::write(&ipa_path, &body)
        .await
        .map_err(|e| api_error(StatusCode::INTERNAL_SERVER_ERROR, format!("Не удалось сохранить IPA: {e}")))?;

    let job = Job::new(id.clone());
    state
        .jobs
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert(id.clone(), job.clone());
    install::spawn_signed(state.clone(), job, ipa_path);

    Ok(Json(json!({ "jobId": id })))
}

async fn job_status(
    State(state): State<AppState>,
    AxumPath(id): AxumPath<String>,
) -> Result<Json<Value>, (StatusCode, Json<Value>)> {
    let job = find_job(&state, &id)?;
    Ok(Json(json!(job.snapshot())))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct TwoFactorSubmission {
    action: String,
    code: Option<String>,
    number_id: Option<u32>,
}

async fn submit_two_factor(
    State(state): State<AppState>,
    AxumPath(id): AxumPath<String>,
    Json(payload): Json<TwoFactorSubmission>,
) -> Result<StatusCode, (StatusCode, Json<Value>)> {
    let job = find_job(&state, &id)?;

    let response = match payload.action.as_str() {
        "code" => {
            let code = payload.code.unwrap_or_default();
            if code.len() != 6 || !code.chars().all(|c| c.is_ascii_digit()) {
                return Err(api_error(
                    StatusCode::BAD_REQUEST,
                    "Код должен состоять из 6 цифр",
                ));
            }
            TwoFactorCallbackResponse::SubmitCode(code)
        }
        "sms" => {
            let number_id = payload.number_id.ok_or_else(|| {
                api_error(StatusCode::BAD_REQUEST, "Не указан номер телефона")
            })?;
            TwoFactorCallbackResponse::SendSms(number_id)
        }
        "devices" => TwoFactorCallbackResponse::SendToDevices,
        "resend" => TwoFactorCallbackResponse::ResendCode,
        "abort" => TwoFactorCallbackResponse::Abort,
        _ => {
            return Err(api_error(
                StatusCode::BAD_REQUEST,
                "Неизвестное действие двухфакторной аутентификации",
            ))
        }
    };

    match job.take_responder() {
        Some(Responder::TwoFactor(sender)) => {
            if sender.send(response).is_err() {
                return Err(api_error(
                    StatusCode::CONFLICT,
                    "Запрос кода уже неактуален, повторите установку",
                ));
            }
            Ok(StatusCode::NO_CONTENT)
        }
        Some(other) => {
            *job.responder.lock().unwrap_or_else(|e| e.into_inner()) = Some(other);
            Err(api_error(
                StatusCode::CONFLICT,
                "Сейчас ожидается другой ответ",
            ))
        }
        None => Err(api_error(
            StatusCode::CONFLICT,
            "Запрос кода уже неактуален, повторите установку",
        )),
    }
}

#[derive(Deserialize)]
struct CertificatesSubmission {
    serials: Vec<String>,
}

async fn submit_certificates(
    State(state): State<AppState>,
    AxumPath(id): AxumPath<String>,
    Json(payload): Json<CertificatesSubmission>,
) -> Result<StatusCode, (StatusCode, Json<Value>)> {
    let job = find_job(&state, &id)?;
    if payload.serials.is_empty() {
        return Err(api_error(
            StatusCode::BAD_REQUEST,
            "Выберите хотя бы один сертификат",
        ));
    }
    match job.take_responder() {
        Some(Responder::Certificates(sender)) => {
            if sender.send(Ok(Some(payload.serials))).is_err() {
                return Err(api_error(
                    StatusCode::CONFLICT,
                    "Запрос сертификатов уже неактуален",
                ));
            }
            Ok(StatusCode::NO_CONTENT)
        }
        Some(other) => {
            *job.responder.lock().unwrap_or_else(|e| e.into_inner()) = Some(other);
            Err(api_error(
                StatusCode::CONFLICT,
                "Сейчас ожидается другой ответ",
            ))
        }
        None => Err(api_error(
            StatusCode::CONFLICT,
            "Запрос сертификатов уже неактуален",
        )),
    }
}

async fn abort_job(
    State(state): State<AppState>,
    AxumPath(id): AxumPath<String>,
) -> Result<StatusCode, (StatusCode, Json<Value>)> {
    let job = find_job(&state, &id)?;
    if let Some(handle) = job
        .abort_handle
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .take()
    {
        handle.abort();
    }
    let snapshot = job.snapshot();
    if snapshot.state != "done" {
        job.finish_err("Установка отменена пользователем");
    }
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct PeerRequest {
    public_key: String,
    preshared_key: String,
    #[serde(default)]
    #[allow(dead_code)]
    device_name: Option<String>,
}

async fn register_peer(
    State(state): State<AppState>,
    Json(payload): Json<PeerRequest>,
) -> Result<Json<WireGuardInfo>, (StatusCode, Json<Value>)> {
    let wg = state
        .wireguard
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone();
    match wireguard::register_peer(
        &state.data_dir,
        &wg,
        &payload.public_key,
        &payload.preshared_key,
    ) {
        Ok(info) => Ok(Json(info)),
        Err(error) => Err(api_error(StatusCode::BAD_REQUEST, error)),
    }
}

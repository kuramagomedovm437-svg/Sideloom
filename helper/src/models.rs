use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use serde::Serialize;
use tokio::sync::oneshot;
use tokio::task::AbortHandle;

use crate::wireguard::WireGuardInner;

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct NumberInfo {
    pub id: u32,
    pub title: String,
    pub push_mode: String,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CertInfo {
    pub serial: String,
    pub machine_name: String,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TwoFactorPromptData {
    pub unknown: bool,
    pub sms: bool,
    pub selected_number_id: Option<u32>,
    pub numbers: Vec<NumberInfo>,
    pub last_error: Option<String>,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CertificatesPromptData {
    pub certificates: Vec<CertInfo>,
}

#[derive(Clone, Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Prompt {
    TwoFactor(TwoFactorPromptData),
    Certificates(CertificatesPromptData),
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct JobSnapshot {
    pub id: String,
    pub state: String,
    pub stage: Option<String>,
    pub message: String,
    pub progress: f32,
    pub error: Option<String>,
    pub prompt: Option<Prompt>,
}

pub enum Responder {
    TwoFactor(oneshot::Sender<isideload::auth::apple_account::TwoFactorCallbackResponse>),
    Certificates(oneshot::Sender<Result<Option<Vec<String>>, String>>),
}

pub struct Job {
    pub snapshot: Mutex<JobSnapshot>,
    pub responder: Mutex<Option<Responder>>,
    pub abort_handle: Mutex<Option<AbortHandle>>,
}

impl Job {
    pub fn new(id: String) -> Arc<Self> {
        Arc::new(Self {
            snapshot: Mutex::new(JobSnapshot {
                id,
                state: "queued".to_string(),
                stage: None,
                message: "В очереди".to_string(),
                progress: 0.0,
                error: None,
                prompt: None,
            }),
            responder: Mutex::new(None),
            abort_handle: Mutex::new(None),
        })
    }

    pub fn snapshot(&self) -> JobSnapshot {
        self.snapshot.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    pub fn update<F: FnOnce(&mut JobSnapshot)>(&self, f: F) {
        let mut s = self.snapshot.lock().unwrap_or_else(|e| e.into_inner());
        f(&mut s);
    }

    pub fn set_running(&self, stage: &str, message: &str, progress: f32) {
        self.update(|s| {
            s.state = "running".to_string();
            s.stage = Some(stage.to_string());
            s.message = message.to_string();
            s.progress = progress;
            s.error = None;
            s.prompt = None;
        });
    }

    pub fn set_prompt(&self, prompt: Prompt, responder: Responder, message: &str) {
        let state = match prompt {
            Prompt::TwoFactor(_) => "needs_2fa",
            Prompt::Certificates(_) => "needs_certs",
        };
        *self.responder.lock().unwrap_or_else(|e| e.into_inner()) = Some(responder);
        self.update(|s| {
            s.state = state.to_string();
            s.message = message.to_string();
            s.prompt = Some(prompt);
        });
    }

    pub fn take_responder(&self) -> Option<Responder> {
        let taken = self.responder.lock().unwrap_or_else(|e| e.into_inner()).take();
        if taken.is_some() {
            self.update(|s| s.prompt = None);
        }
        taken
    }

    pub fn finish_ok(&self, message: &str) {
        self.update(|s| {
            s.state = "done".to_string();
            s.stage = Some("done".to_string());
            s.message = message.to_string();
            s.progress = 1.0;
            s.prompt = None;
            s.error = None;
        });
    }

    pub fn finish_err(&self, error: &str) {
        self.update(|s| {
            s.state = "failed".to_string();
            s.prompt = None;
            s.error = Some(error.to_string());
        });
    }
}

#[derive(Clone)]
pub struct AppState {
    pub jobs: Arc<Mutex<HashMap<String, Arc<Job>>>>,
    pub data_dir: Arc<std::path::PathBuf>,
    pub wireguard: Arc<Mutex<WireGuardInner>>,
}

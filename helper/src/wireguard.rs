use std::net::UdpSocket;
use std::path::{Path, PathBuf};

use base64::engine::general_purpose::STANDARD as BASE64;
use base64::Engine;
use rand::rngs::OsRng;
use serde::{Deserialize, Serialize};
use x25519_dalek::{PublicKey, StaticSecret};

const LISTEN_PORT: u16 = 51820;

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WireGuardInner {
    pub private_key: String,
    pub public_key: String,
    pub listen_port: u16,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WireGuardInfo {
    pub server_public_key: String,
    pub endpoint: String,
    pub port: u16,
    pub server_config_path: Option<String>,
    pub wireguard_installed: Option<bool>,
}

fn identity_path(data_dir: &Path) -> PathBuf {
    data_dir.join("wireguard.json")
}

pub fn server_config_path(data_dir: &Path) -> PathBuf {
    data_dir.join("wireguard-server.conf")
}

/// Загружает постоянную пару ключей сервера WireGuard или создаёт новую.
pub fn load_or_create(data_dir: &Path) -> Result<WireGuardInner, String> {
    let path = identity_path(data_dir);
    if let Ok(text) = std::fs::read_to_string(&path) {
        if let Ok(state) = serde_json::from_str::<WireGuardInner>(&text) {
            if !state.private_key.is_empty() && !state.public_key.is_empty() {
                return Ok(state);
            }
        }
    }

    let secret = StaticSecret::random_from_rng(OsRng);
    let public = PublicKey::from(&secret);
    let state = WireGuardInner {
        private_key: BASE64.encode(secret.to_bytes()),
        public_key: BASE64.encode(public.as_bytes()),
        listen_port: LISTEN_PORT,
    };
    if let Some(parent) = path.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let text = serde_json::to_string_pretty(&state).map_err(|e| e.to_string())?;
    std::fs::write(&path, text).map_err(|e| format!("не удалось сохранить ключи WireGuard: {e}"))?;
    Ok(state)
}

fn local_ip() -> String {
    if let Ok(socket) = UdpSocket::bind("0.0.0.0:0") {
        if socket.connect("8.8.8.8:80").is_ok() {
            if let Ok(addr) = socket.local_addr() {
                return addr.ip().to_string();
            }
        }
    }
    "127.0.0.1".to_string()
}

fn wireguard_installed() -> Option<bool> {
    let candidates = [
        r"C:\Program Files\WireGuard\wireguard.exe",
        r"C:\Program Files (x86)\WireGuard\wireguard.exe",
    ];
    Some(candidates.iter().any(|p| Path::new(p).exists()))
}

pub fn info(data_dir: &Path, state: &WireGuardInner) -> WireGuardInfo {
    WireGuardInfo {
        server_public_key: state.public_key.clone(),
        endpoint: format!("{}:{}", local_ip(), state.listen_port),
        port: state.listen_port,
        server_config_path: Some(server_config_path(data_dir).to_string_lossy().to_string()),
        wireguard_installed: wireguard_installed(),
    }
}

/// Записывает конфиг сервера WireGuard для Windows с единственным пиром-телефоном.
pub fn register_peer(
    data_dir: &Path,
    state: &WireGuardInner,
    phone_public_key: &str,
    preshared_key: &str,
) -> Result<WireGuardInfo, String> {
    if phone_public_key.len() != 44 || preshared_key.len() != 44 {
        return Err("Некорректный формат ключей WireGuard".to_string());
    }
    if BASE64.decode(phone_public_key).map(|b| b.len()).unwrap_or(0) != 32
        || BASE64.decode(preshared_key).map(|b| b.len()).unwrap_or(0) != 32
    {
        return Err("Ключи WireGuard должны быть 32-байтовыми в base64".to_string());
    }

    let config = format!(
        "[Interface]\nPrivateKey = {}\nAddress = 10.7.0.1/24\nListenPort = {}\n\n[Peer]\nPublicKey = {}\nPresharedKey = {}\nAllowedIPs = 10.7.0.2/32\n",
        state.private_key, state.listen_port, phone_public_key, preshared_key
    );
    let path = server_config_path(data_dir);
    std::fs::write(&path, config)
        .map_err(|e| format!("не удалось записать {}: {e}", path.display()))?;
    Ok(info(data_dir, state))
}

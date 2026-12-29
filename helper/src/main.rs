mod install;
mod models;
mod server;
mod storage;
mod wireguard;

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use models::AppState;

const HELP: &str = "\
Sideloom Helper — локальный помощник для приложения Sideloom на iPhone.

Использование:
  sideloom-helper.exe [--port 8787] [--bind 0.0.0.0] [--data-dir <папка>]
  sideloom-helper.exe --version
  sideloom-helper.exe --help

Компьютер и iPhone должны быть в одной сети Wi-Fi; iPhone подключён к ПК по USB.
В приложении Sideloom на iPhone укажите адрес из строки «Адрес для iPhone» ниже.";

fn parse_arg(args: &[String], flag: &str) -> Option<String> {
    args.iter()
        .position(|a| a == flag)
        .and_then(|i| args.get(i + 1).cloned())
}

fn default_data_dir() -> PathBuf {
    if let Ok(local) = std::env::var("LOCALAPPDATA") {
        if !local.is_empty() {
            return PathBuf::from(local).join("Sideloom Helper");
        }
    }
    if let Ok(home) = std::env::var("HOME") {
        if !home.is_empty() {
            return PathBuf::from(home).join(".sideloom-helper");
        }
    }
    std::env::current_dir()
        .unwrap_or_else(|_| PathBuf::from("."))
        .join("sideloom-helper-data")
}

#[tokio::main]
async fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();

    if args.iter().any(|a| a == "--help" || a == "-h") {
        println!("{HELP}");
        return;
    }
    if args.iter().any(|a| a == "--version" || a == "-V") {
        println!("Sideloom Helper {}", env!("CARGO_PKG_VERSION"));
        return;
    }

    let port: u16 = match parse_arg(&args, "--port") {
        Some(value) => match value.parse() {
            Ok(port) => port,
            Err(_) => {
                eprintln!("Некорректный порт: {value}");
                std::process::exit(2);
            }
        },
        None => 8787,
    };
    let bind = parse_arg(&args, "--bind").unwrap_or_else(|| "0.0.0.0".to_string());
    let data_dir = parse_arg(&args, "--data-dir")
        .map(PathBuf::from)
        .unwrap_or_else(default_data_dir);

    if let Err(error) = std::fs::create_dir_all(&data_dir) {
        eprintln!(
            "Не удалось создать папку данных {}: {error}",
            data_dir.display()
        );
        std::process::exit(1);
    }

    let _ = isideload::init();

    // Убираем IPA от прерванных прошлых запусков.
    if let Ok(entries) = std::fs::read_dir(&data_dir) {
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if name.starts_with("install-") && name.ends_with(".ipa") {
                let _ = std::fs::remove_file(entry.path());
            }
        }
    }

    let wireguard_state = match wireguard::load_or_create(&data_dir) {
        Ok(state) => state,
        Err(error) => {
            eprintln!("{error}");
            std::process::exit(1);
        }
    };
    let wg_info = wireguard::info(&data_dir, &wireguard_state);

    let state = AppState {
        jobs: Arc::new(Mutex::new(HashMap::new())),
        data_dir: Arc::new(data_dir.clone()),
        wireguard: Arc::new(Mutex::new(wireguard_state)),
    };

    let app = server::router(state);
    let addr = format!("{bind}:{port}");
    let listener = match tokio::net::TcpListener::bind(&addr).await {
        Ok(listener) => listener,
        Err(error) => {
            eprintln!("Не удалось открыть {addr}: {error}");
            eprintln!("Возможно, порт {port} уже занят другим процессом. Запустите с --port <другой порт>.");
            std::process::exit(1);
        }
    };

    println!("Sideloom Helper {}", env!("CARGO_PKG_VERSION"));
    println!("Локальный API:      http://127.0.0.1:{port}");
    println!("Адрес для iPhone:   http://{}:{}", wg_info.endpoint.rsplit_once(':').map(|(h, _)| h).unwrap_or("127.0.0.1"), port);
    println!("Папка данных:       {}", data_dir.display());
    println!();
    println!("1. Подключите iPhone к этому компьютеру по USB и нажмите «Доверять».");
    println!("2. В Sideloom на iPhone откройте «Настройки → Локальное подключение» и укажите адрес для iPhone.");
    println!("3. Для установки без Wi‑Fi (через WireGuard) скачайте конфиг в приложении и импортируйте");
    println!("   на ПК файл wireguard-server.conf в WireGuard for Windows.");
    println!("Остановить помощник: Ctrl+C. Не закрывайте это окно во время установки.");
    println!();

    if let Err(error) = axum::serve(listener, app)
        .with_graceful_shutdown(shutdown_signal())
        .await
    {
        eprintln!("Сервер остановлен с ошибкой: {error}");
        std::process::exit(1);
    }
}

async fn shutdown_signal() {
    let ctrl_c = async {
        let _ = tokio::signal::ctrl_c().await;
    };

    #[cfg(unix)]
    {
        use tokio::signal::unix::{signal, SignalKind};
        let mut terminate = signal(SignalKind::terminate()).expect("SIGTERM");
        tokio::select! {
            _ = ctrl_c => {},
            _ = terminate.recv() => {},
        }
    }

    #[cfg(not(unix))]
    {
        ctrl_c.await;
    }
}

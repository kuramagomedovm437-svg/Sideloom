use std::path::PathBuf;
use std::pin::Pin;
use std::sync::Arc;

use isideload::anisette::{AnisetteClientInfo, remote_v3::RemoteV3AnisetteProvider};
use isideload::auth::apple_account::{
    AppleAccount, TwoFactorCallbackParams, TwoFactorCallbackResponse,
};
use isideload::dev::certificates::DevelopmentCertificate;
use isideload::dev::developer_session::DeveloperSession;
use isideload::sideload::builder::{
    ExtensionsBehavior, ExtensionsBehaviorSelection, MaxCertsBehavior,
};
use isideload::sideload::{SideloaderBuilder, TeamSelection};
use isideload::util::callbacks::{ExtensionsBehaviorCallbackBox, MaxCertsCallbackFuture};
use rootcause::prelude::*;
use tokio::sync::oneshot;

use crate::models::{
    AppState, CertInfo, CertificatesPromptData, Job, NumberInfo, Prompt, Responder,
    TwoFactorPromptData,
};
use crate::storage::FileStorage;

pub fn spawn(
    state: AppState,
    job: Arc<Job>,
    ipa_path: PathBuf,
    email: String,
    password: String,
    anisette_server: String,
) {
    let job_for_task = job.clone();
    let handle = tokio::spawn(async move {
        run_job(state, job_for_task, ipa_path, email, password, anisette_server).await;
    });
    job.abort_handle
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .replace(handle.abort_handle());
}

async fn run_job(
    state: AppState,
    job: Arc<Job>,
    ipa_path: PathBuf,
    email: String,
    password: String,
    anisette_server: String,
) {
    let result = run_inner(&state, &job, &ipa_path, &email, &password, &anisette_server).await;
    let _ = tokio::fs::remove_file(&ipa_path).await;
    match result {
        Ok(()) => {
            job.finish_ok("Приложение установлено");
            println!("[job {}] готово", job.snapshot().id);
        }
        Err(error) => {
            eprintln!("[job {}] ошибка: {error}", job.snapshot().id);
            job.finish_err(&error);
        }
    }
}

fn get_anisette_provider(
    server: &str,
    data_dir: &std::path::Path,
) -> Result<RemoteV3AnisetteProvider, Report> {
    let server = server.trim();
    let url = if server.is_empty() {
        "https://ani.iloader.app".to_string()
    } else if server.starts_with("http://") || server.starts_with("https://") {
        server.to_string()
    } else {
        format!("https://{server}")
    };
    let storage = FileStorage::new(data_dir.join("anisette-storage.json"));
    Ok(RemoteV3AnisetteProvider::default_provider()?
        .set_url(&url)
        .set_storage(Box::new(storage))
        .set_client_info_override(Some(AnisetteClientInfo {
            client_info: "<MacBookPro17,1> <Mac OS X;27.2.1;26B131> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
                .to_string(),
            user_agent: "akd/1.0 CFNetwork/3896.200.61 Darwin/27.2.0".to_string(),
        })))
}

fn make_two_factor_callback(
    job: Arc<Job>,
) -> impl Fn(
    TwoFactorCallbackParams,
) -> Pin<Box<dyn std::future::Future<Output = Result<TwoFactorCallbackResponse, Report>> + Send>>
+ Send
+ Sync
+ 'static {
    move |params: TwoFactorCallbackParams| {
        let job = job.clone();
        Box::pin(async move {
            let numbers = params
                .numbers
                .iter()
                .map(|n| NumberInfo {
                    id: n.id,
                    title: format!("{} •••• {}", n.number_with_dial_code, n.last_two_digits),
                    push_mode: n.push_mode.clone(),
                })
                .collect();
            let prompt = Prompt::TwoFactor(TwoFactorPromptData {
                unknown: params.unknown,
                sms: params.sms,
                selected_number_id: params.selected_number_id,
                numbers,
                last_error: params.last_error.clone(),
            });
            let (tx, rx) = oneshot::channel::<TwoFactorCallbackResponse>();
            job.set_prompt(prompt, Responder::TwoFactor(tx), "Нужно подтверждение входа в Apple ID");

            match rx.await {
                Ok(response) => Ok(response),
                Err(_) => Ok(TwoFactorCallbackResponse::Abort),
            }
        })
    }
}

fn make_max_certs_callback(
    job: Arc<Job>,
) -> impl Fn(Vec<DevelopmentCertificate>) -> MaxCertsCallbackFuture + Send + Sync + 'static {
    move |certs: Vec<DevelopmentCertificate>| {
        let job = job.clone();
        Box::pin(async move {
            let certificates: Vec<CertInfo> = certs
                .iter()
                .filter_map(|cert| {
                    let serial = cert.serial_number.clone()?;
                    if serial.is_empty() {
                        return None;
                    }
                    let machine_name = cert
                        .machine_name
                        .clone()
                        .or_else(|| cert.name.clone())
                        .unwrap_or_else(|| "Без имени".to_string());
                    Some(CertInfo {
                        serial,
                        machine_name,
                    })
                })
                .collect();
            if certificates.is_empty() {
                return Ok(None);
            }
            let (tx, rx) = oneshot::channel::<Result<Option<Vec<String>>, String>>();
            job.set_prompt(
                Prompt::Certificates(CertificatesPromptData { certificates }),
                Responder::Certificates(tx),
                "Достигнут лимит сертификатов Apple",
            );
            match rx.await {
                Ok(Ok(serials)) => Ok(serials),
                Ok(Err(message)) => bail!("{message}"),
                Err(_) => bail!("отозвать сертификаты не удалось: запрос отменён"),
            }
        })
    }
}

pub(crate) async fn find_device() -> Result<idevice::provider::UsbmuxdProvider, Report> {
    use idevice::usbmuxd::{UsbmuxdAddr, UsbmuxdConnection};

    let mut conn = UsbmuxdConnection::default()
        .await
        .map_err(|e| report!("не удалось подключиться к usbmuxd: {e}"))?;
    let devices = conn
        .get_devices()
        .await
        .map_err(|e| report!("не удалось получить список устройств: {e}"))?;
    let device = devices
        .into_iter()
        .next()
        .ok_or_else(|| report!("iPhone не найден. Подключите его по USB и нажмите «Доверять»"))?;
    let addr = UsbmuxdAddr::from_env_var().unwrap_or_default();
    Ok(device.to_provider(addr, "sideloom-helper"))
}

async fn run_inner(
    state: &AppState,
    job: &Arc<Job>,
    ipa_path: &std::path::Path,
    email: &str,
    password: &str,
    anisette_server: &str,
) -> Result<(), String> {
    job.set_running("auth", "Вход в Apple ID…", 0.02);

    let provider = get_anisette_provider(anisette_server, &state.data_dir)
        .map_err(|e| format!("Не удалось создать провайдер анизетты: {e}"))?;
    let callback = make_two_factor_callback(job.clone());

    let mut account = AppleAccount::builder(&email.to_string())
        .anisette_provider(provider)
        .login(&password.to_string(), callback)
        .await
        .map_err(|e| format!("Не удалось войти в Apple ID: {e}"))?;

    job.set_running("auth", "Получение сессии разработчика…", 0.07);
    let dev_session = DeveloperSession::from_account(&mut account)
        .await
        .map_err(|e| format!("Не удалось получить сессию разработчика: {e}"))?;

    let storage = FileStorage::new(state.data_dir.join("isideload-storage.json"));
    let max_certs = make_max_certs_callback(job.clone());
    let extensions: ExtensionsBehaviorSelection<ExtensionsBehaviorCallbackBox> =
        ExtensionsBehaviorSelection::Fixed(ExtensionsBehavior::RegisterAll);

    let mut sideloader = SideloaderBuilder::new(dev_session, email.to_string())
        .team_selection(TeamSelection::First)
        .max_certs_behavior(MaxCertsBehavior::Prompt(max_certs))
        .extensions_behavior(extensions)
        .storage(Box::new(storage))
        .machine_name("Sideloom Helper".to_string())
        .build();

    job.set_running("signing", "Поиск iPhone…", 0.1);
    let device = find_device()
        .await
        .map_err(|e| format!("iPhone не найден: {e}"))?;

    job.set_running("signing", "Подпись IPA…", 0.12);
    let job_for_progress = job.clone();
    let progress = move |value: f32| {
        let job = job_for_progress.clone();
        async move {
            let value = value.clamp(0.0, 1.0);
            let (stage, message) = if value < 0.72 {
                ("signing", "Подпись IPA…")
            } else {
                ("installing", "Установка на iPhone…")
            };
            job.update(|snapshot| {
                if snapshot.state == "running" {
                    snapshot.stage = Some(stage.to_string());
                    snapshot.message = message.to_string();
                    snapshot.progress = 0.12 + 0.83 * value;
                }
            });
        }
    };

    sideloader
        .install_app(&device, ipa_path.to_path_buf(), Some(progress), None)
        .await
        .map_err(|e| format!("Не удалось подписать или установить IPA: {e}"))?;

    Ok(())
}

/// Установка IPA, уже подписанного на устройстве пользовательским сертификатом.
pub fn spawn_signed(state: AppState, job: Arc<Job>, ipa_path: PathBuf) {
    let job_for_task = job.clone();
    let handle = tokio::spawn(async move {
        job_for_task.set_running("preparing", "Распаковываем подписанный IPA…", 0.03);
        let result = install_signed_ipa(&state, &job_for_task, &ipa_path).await;
        let _ = std::fs::remove_file(&ipa_path);
        match result {
            Ok(()) => job_for_task.finish_ok("Готово! Приложение установлено на iPhone."),
            Err(error) => job_for_task.finish_err(&error),
        }
    });
    job.abort_handle
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .replace(handle.abort_handle());
}

async fn install_signed_ipa(state: &AppState, job: &Arc<Job>, ipa_path: &PathBuf) -> Result<(), String> {
    let extract_root = state
        .data_dir
        .join(format!("signed-app-{}", uuid::Uuid::new_v4()));
    std::fs::create_dir_all(&extract_root)
        .map_err(|e| format!("Не удалось создать временную папку: {e}"))?;

    let app_dir = match extract_app_bundle(ipa_path, &extract_root) {
        Ok(path) => path,
        Err(error) => {
            let _ = std::fs::remove_dir_all(&extract_root);
            return Err(error);
        }
    };

    let result = async {
        let device = find_device()
            .await
            .map_err(|e| format!("{e}"))?;
        job.set_running("installing", "Установка на iPhone…", 0.12);

        let job_for_progress = job.clone();
        isideload::sideload::install::install_app(&device, &app_dir, move |value| {
            let clamped = (value.min(100) as f32) / 100.0;
            job_for_progress.update(|snapshot| {
                if snapshot.state == "running" {
                    snapshot.stage = Some("installing".to_string());
                    snapshot.message = "Установка на iPhone…".to_string();
                    snapshot.progress = 0.12 + 0.85 * clamped;
                }
            });
        })
        .await
        .map_err(|e| format!("Не удалось установить подписанный IPA: {e}"))?;

        Ok::<(), String>(())
    }
    .await;

    let _ = std::fs::remove_dir_all(&extract_root);
    result
}

fn extract_app_bundle(ipa_path: &PathBuf, destination: &PathBuf) -> Result<PathBuf, String> {
    let file = std::fs::File::open(ipa_path).map_err(|e| format!("Не удалось открыть IPA: {e}"))?;
    let mut archive = zip::ZipArchive::new(file).map_err(|e| format!("Повреждённый IPA: {e}"))?;
    archive
        .extract(destination)
        .map_err(|e| format!("Не удалось распаковать IPA: {e}"))?;

    let payload = destination.join("Payload");
    let entries = std::fs::read_dir(&payload)
        .map_err(|_| "В IPA нет папки Payload".to_string())?;
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() && path.extension().and_then(|e| e.to_str()) == Some("app") {
            return Ok(path);
        }
    }
    Err("В IPA не найдено приложение .app".to_string())
}

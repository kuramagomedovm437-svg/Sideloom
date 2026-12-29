use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Mutex;

use isideload::util::storage::SideloadingStorage;
use rootcause::prelude::*;

/// Простое персистентное хранилище isideload (сертификаты и состояние анизетты)
/// в JSON-файле внутри каталога данных помощника.
pub struct FileStorage {
    path: PathBuf,
    inner: Mutex<HashMap<String, String>>,
}

impl FileStorage {
    pub fn new(path: PathBuf) -> Self {
        let map = std::fs::read_to_string(&path)
            .ok()
            .and_then(|text| serde_json::from_str::<HashMap<String, String>>(&text).ok())
            .unwrap_or_default();
        Self {
            path,
            inner: Mutex::new(map),
        }
    }

    fn persist(&self, map: &HashMap<String, String>) -> Result<(), Report> {
        let text = serde_json::to_string_pretty(map)
            .map_err(|e| report!("не удалось сериализовать хранилище: {e}"))?;
        if let Some(parent) = self.path.parent() {
            std::fs::create_dir_all(parent)
                .map_err(|e| report!("не удалось создать каталог хранилища: {e}"))?;
        }
        std::fs::write(&self.path, text)
            .map_err(|e| report!("не удалось записать хранилище: {e}"))?;
        Ok(())
    }
}

impl SideloadingStorage for FileStorage {
    fn store(&self, key: &str, value: &str) -> Result<(), Report> {
        let mut map = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        map.insert(key.to_string(), value.to_string());
        self.persist(&map)
    }

    fn retrieve(&self, key: &str) -> Result<Option<String>, Report> {
        let map = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        Ok(map.get(key).cloned())
    }

    fn delete(&self, key: &str) -> Result<bool, Report> {
        let mut map = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let existed = map.remove(key).is_some();
        if existed {
            self.persist(&map)?;
        }
        Ok(existed)
    }
}

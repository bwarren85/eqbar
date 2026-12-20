//! profiles.json: every device's profile, keyed by device UID. Only Rust writes it. Saves
//! are atomic (temp file, then rename); when to save is up to the control thread, which
//! debounces them.

use super::model::DeviceProfile;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::io::Write;
use std::path::{Path, PathBuf};

const VERSION: u32 = 1;
const FILE_NAME: &str = "profiles.json";

/// `~/Library/Application Support/local.brad.eqbar`, which also holds the instance lock.
pub fn dir() -> Option<PathBuf> {
    Some(dirs::data_dir()?.join("local.brad.eqbar"))
}

pub fn default_path() -> Option<PathBuf> {
    Some(dir()?.join(FILE_NAME))
}

/// The current local time in RFC 3339 with its UTC offset, as `last_seen` is stored.
pub fn now_stamp() -> String {
    jiff::ZonedDateTime::now().strftime("%Y-%m-%dT%H:%M:%S%:z").to_string()
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct DeviceEntry {
    /// The device's own name, or the one the user gave it. Kept so a disconnected device
    /// still shows properly.
    pub name: String,
    /// The user renamed the device, so its own name no longer replaces `name`.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub renamed: bool,
    #[serde(default)]
    pub transport: String,
    #[serde(flatten)]
    pub profile: DeviceProfile,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_seen: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
struct Contents {
    version: u32,
    limiter: bool,
    devices: BTreeMap<String, DeviceEntry>,
}

impl Default for Contents {
    fn default() -> Self {
        Contents { version: VERSION, limiter: true, devices: BTreeMap::new() }
    }
}

pub struct Store {
    path: PathBuf,
    contents: Contents,
    /// Changed since the last save.
    dirty: bool,
    /// A problem met while loading, for the panel to show once.
    notice: Option<String>,
}

impl Store {
    /// Loads the store at `path`. A missing file starts empty. An unreadable one is moved
    /// aside to `profiles.json.bad-<timestamp>`, and the store starts empty with a notice.
    pub fn open(path: PathBuf) -> Store {
        let mut store = Store { path, contents: Contents::default(), dirty: false, notice: None };
        let bytes = match std::fs::read(&store.path) {
            Ok(bytes) => bytes,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return store,
            Err(error) => {
                store.notice = Some(format!("Couldn't read {FILE_NAME} ({error}), so EQ is off for now."));
                return store;
            }
        };
        match serde_json::from_slice::<Contents>(&bytes) {
            Ok(contents) if contents.version == VERSION => {
                store.contents = contents;
                for entry in store.contents.devices.values_mut() {
                    entry.profile = std::mem::take(&mut entry.profile).clamped();
                }
            }
            _ => store.notice = Some(store.set_aside()),
        }
        store
    }

    /// Moves an unreadable file out of the way, and says what happened.
    fn set_aside(&self) -> String {
        let stamp = jiff::ZonedDateTime::now().strftime("%Y%m%d-%H%M%S").to_string();
        let backup = self.path.with_file_name(format!("{FILE_NAME}.bad-{stamp}"));
        match std::fs::rename(&self.path, &backup) {
            Ok(()) => format!(
                "{FILE_NAME} couldn't be read, so EQ Bar started fresh. The old file was kept as {}.",
                backup.file_name().unwrap_or_default().to_string_lossy()
            ),
            Err(error) => format!("{FILE_NAME} couldn't be read or set aside ({error}), so EQ Bar started fresh."),
        }
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn notice(&self) -> Option<&str> {
        self.notice.as_deref()
    }

    pub fn is_dirty(&self) -> bool {
        self.dirty
    }

    pub fn limiter(&self) -> bool {
        self.contents.limiter
    }

    pub fn set_limiter(&mut self, on: bool) {
        if self.contents.limiter != on {
            self.contents.limiter = on;
            self.dirty = true;
        }
    }

    pub fn devices(&self) -> impl Iterator<Item = (&str, &DeviceEntry)> {
        self.contents.devices.iter().map(|(uid, entry)| (uid.as_str(), entry))
    }

    pub fn entry(&self, uid: &str) -> Option<&DeviceEntry> {
        self.contents.devices.get(uid)
    }

    pub fn profile(&self, uid: &str) -> Option<&DeviceProfile> {
        self.entry(uid).map(|entry| &entry.profile)
    }

    /// Records that a device is connected. One seen for the first time is stored Off, with
    /// no bands, so it shows as "Not set up". Returns whether it was new.
    pub fn see_device(&mut self, uid: &str, name: &str, transport: &str, now: &str) -> bool {
        let last_seen = Some(now.to_owned());
        match self.contents.devices.get_mut(uid) {
            Some(entry) => {
                if !entry.renamed {
                    entry.name = name.to_owned();
                }
                entry.transport = transport.to_owned();
                entry.last_seen = last_seen;
                self.dirty = true;
                false
            }
            None => {
                let entry = DeviceEntry {
                    name: name.to_owned(),
                    renamed: false,
                    transport: transport.to_owned(),
                    profile: DeviceProfile::default(),
                    last_seen,
                };
                self.contents.devices.insert(uid.to_owned(), entry);
                self.dirty = true;
                true
            }
        }
    }

    /// Replaces a device's profile. A device not seen yet is added under its UID.
    pub fn set_profile(&mut self, uid: &str, profile: DeviceProfile) {
        let profile = profile.clamped();
        let entry = self.contents.devices.entry(uid.to_owned()).or_insert_with(|| DeviceEntry {
            name: uid.to_owned(),
            renamed: false,
            transport: String::new(),
            profile: DeviceProfile::default(),
            last_seen: None,
        });
        if entry.profile != profile {
            entry.profile = profile;
            self.dirty = true;
        }
    }

    pub fn set_enabled(&mut self, uid: &str, enabled: bool) {
        if let Some(mut profile) = self.profile(uid).cloned() {
            profile.enabled = enabled;
            self.set_profile(uid, profile);
        }
    }

    /// Gives `to` the same profile as `from`. Does nothing if `from` isn't known.
    pub fn copy_profile(&mut self, from: &str, to: &str) {
        if let Some(profile) = self.profile(from).cloned() {
            self.set_profile(to, profile);
        }
    }

    pub fn rename(&mut self, uid: &str, name: &str) {
        if let Some(entry) = self.contents.devices.get_mut(uid) {
            entry.name = name.trim().to_owned();
            entry.renamed = true;
            self.dirty = true;
        }
    }

    /// Forgets a device. If it is still connected, it comes back as a new, Off device.
    pub fn forget(&mut self, uid: &str) {
        if self.contents.devices.remove(uid).is_some() {
            self.dirty = true;
        }
    }

    /// Writes the file atomically: a temporary file next to it, then a rename over it.
    pub fn save(&mut self) -> Result<(), String> {
        let json = serde_json::to_vec_pretty(&self.contents).map_err(|e| e.to_string())?;
        let temp = self.path.with_extension("json.tmp");
        let write = || -> std::io::Result<()> {
            if let Some(parent) = self.path.parent() {
                std::fs::create_dir_all(parent)?;
            }
            let mut file = std::fs::File::create(&temp)?;
            file.write_all(&json)?;
            file.write_all(b"\n")?;
            file.sync_all()?;
            std::fs::rename(&temp, &self.path)
        };
        write().map_err(|error| format!("Couldn't save {FILE_NAME}: {error}"))?;
        self.dirty = false;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::model::{Band, BandKind};

    /// A fresh folder under the system temp folder, removed when dropped.
    pub struct TempDir(PathBuf);

    impl TempDir {
        pub fn new(name: &str) -> TempDir {
            let dir = std::env::temp_dir().join(format!("eqbar-test-{name}-{}", std::process::id()));
            let _ = std::fs::remove_dir_all(&dir);
            std::fs::create_dir_all(&dir).unwrap();
            TempDir(dir)
        }
        pub fn file(&self) -> PathBuf {
            self.0.join(FILE_NAME)
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn sample_profile() -> DeviceProfile {
        DeviceProfile {
            enabled: true,
            preamp_db: -3.5,
            bands: vec![
                Band { kind: BandKind::LowShelf, freq: 105.0, gain: -2.0, q: 0.71, enabled: true },
                Band { kind: BandKind::Peak, freq: 2800.0, gain: 1.5, q: 1.4, enabled: false },
            ],
        }
    }

    #[test]
    fn round_trips_through_the_file() {
        let dir = TempDir::new("round-trip");
        let mut store = Store::open(dir.file());
        assert!(store.see_device("usb:a2", "Audioengine A2+", "usb", "2026-12-20T14:30:00+11:00"));
        store.set_profile("usb:a2", sample_profile());
        store.set_limiter(false);
        store.rename("usb:a2", "Desk speakers");
        store.save().unwrap();
        assert!(!store.is_dirty());

        let again = Store::open(dir.file());
        assert_eq!(again.notice(), None);
        assert!(!again.limiter());
        let entry = again.entry("usb:a2").unwrap();
        assert_eq!(entry.profile, sample_profile());
        assert_eq!(entry.name, "Desk speakers");
        assert_eq!(entry.transport, "usb");
        assert_eq!(entry.last_seen.as_deref(), Some("2026-12-20T14:30:00+11:00"));
    }

    #[test]
    fn writes_the_documented_shape() {
        let dir = TempDir::new("shape");
        let mut store = Store::open(dir.file());
        store.see_device("usb:a2", "Audioengine A2+", "usb", "2026-12-20T14:30:00+11:00");
        store.set_profile("usb:a2", sample_profile());
        store.save().unwrap();
        let json: serde_json::Value = serde_json::from_slice(&std::fs::read(dir.file()).unwrap()).unwrap();
        assert_eq!(json["version"], 1);
        assert_eq!(json["limiter"], true);
        let device = &json["devices"]["usb:a2"];
        assert_eq!(device["name"], "Audioengine A2+");
        assert_eq!(device["enabled"], true);
        assert_eq!(device["bands"][0]["kind"], "low_shelf");
        assert!(device.get("renamed").is_none());
    }

    #[test]
    fn a_new_device_is_stored_off_with_no_bands() {
        let dir = TempDir::new("new-device");
        let mut store = Store::open(dir.file());
        store.see_device("bt:pods", "AirPods", "bluetooth", "now");
        assert_eq!(store.profile("bt:pods"), Some(&DeviceProfile::default()));
        assert!(!store.profile("bt:pods").unwrap().enabled);
        // Seeing it again keeps its profile, and is not "new".
        store.set_enabled("bt:pods", true);
        assert!(!store.see_device("bt:pods", "AirPods", "bluetooth", "later"));
        assert!(store.profile("bt:pods").unwrap().enabled);
    }

    #[test]
    fn a_rename_survives_the_device_being_seen_again() {
        let dir = TempDir::new("rename");
        let mut store = Store::open(dir.file());
        store.see_device("usb:a2", "A2+", "usb", "now");
        store.rename("usb:a2", "Desk");
        store.see_device("usb:a2", "A2+", "usb", "later");
        assert_eq!(store.entry("usb:a2").unwrap().name, "Desk");
    }

    #[test]
    fn a_corrupt_file_is_set_aside_and_the_store_starts_empty() {
        let dir = TempDir::new("corrupt");
        std::fs::write(dir.file(), b"{ not json").unwrap();
        let store = Store::open(dir.file());
        assert_eq!(store.devices().count(), 0);
        assert!(store.limiter());
        assert!(store.notice().unwrap().contains("started fresh"));
        assert!(!dir.file().exists());
        let backups: Vec<_> = std::fs::read_dir(&dir.0)
            .unwrap()
            .filter_map(|e| e.ok()?.file_name().into_string().ok())
            .filter(|name| name.starts_with("profiles.json.bad-"))
            .collect();
        assert_eq!(backups.len(), 1);
        assert_eq!(std::fs::read(dir.0.join(&backups[0])).unwrap(), b"{ not json");
    }

    #[test]
    fn a_file_from_a_newer_version_is_set_aside_not_overwritten() {
        let dir = TempDir::new("newer");
        std::fs::write(dir.file(), br#"{"version":2,"limiter":true,"devices":{}}"#).unwrap();
        let store = Store::open(dir.file());
        assert!(store.notice().is_some());
        assert!(!dir.file().exists());
    }

    #[test]
    fn copy_and_forget() {
        let dir = TempDir::new("copy");
        let mut store = Store::open(dir.file());
        store.see_device("a", "A", "usb", "now");
        store.see_device("b", "B", "usb", "now");
        store.set_profile("a", sample_profile());
        store.copy_profile("a", "b");
        assert_eq!(store.profile("b"), Some(&sample_profile()));
        store.forget("a");
        assert!(store.entry("a").is_none());
    }

    #[test]
    fn last_seen_is_local_time_with_an_offset() {
        // For example 2026-12-20T14:30:00+11:00.
        let stamp = now_stamp();
        let bytes = stamp.as_bytes();
        assert_eq!(stamp.len(), 25, "{stamp}");
        assert_eq!((bytes[10], bytes[22]), (b'T', b':'), "{stamp}");
        assert!(matches!(bytes[19], b'+' | b'-'), "{stamp}");
    }

    #[test]
    fn an_unchanged_profile_does_not_mark_the_store_dirty() {
        let dir = TempDir::new("dirty");
        let mut store = Store::open(dir.file());
        store.set_profile("a", sample_profile());
        store.save().unwrap();
        store.set_profile("a", sample_profile());
        assert!(!store.is_dirty());
    }
}

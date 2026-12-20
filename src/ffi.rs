//! The surface the SwiftUI app calls through UniFFI. Every method returns at once: changes
//! go to the control thread as commands, and reads come from state it publishes.

use crate::core::adapter;
use crate::core::autoeq;
use crate::core::control::{self, Command, Log, OnChange};
use crate::core::lock::{self, InstanceLock};
use crate::core::model::{DeviceProfile, Limits, Meters, Snapshot};
use crate::core::store::{self, Store};
use std::sync::Arc;

#[derive(Debug, uniffi::Error)]
pub enum CoreError {
    /// Another EQ Bar (the app or eqbar-cli) holds the instance lock.
    AlreadyRunning { message: String },
    Failed { message: String },
}

impl std::fmt::Display for CoreError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            CoreError::AlreadyRunning { message } | CoreError::Failed { message } => f.write_str(message),
        }
    }
}

impl std::error::Error for CoreError {}

#[derive(Debug, uniffi::Error)]
pub enum ImportError {
    Invalid { message: String },
}

impl std::fmt::Display for ImportError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let ImportError::Invalid { message } = self;
        f.write_str(message)
    }
}

impl std::error::Error for ImportError {}

/// An imported AutoEq profile, and how many of its filters didn't fit: types this equalizer
/// doesn't have, or more than 16.
#[derive(Debug, PartialEq, uniffi::Record)]
pub struct ImportedProfile {
    pub profile: DeviceProfile,
    pub skipped: u32,
}

/// Bands and preamp from an AutoEq / Equalizer APO `ParametricEQ.txt`. The profile's `enabled`
/// flag means nothing here: an import never turns EQ on or off.
#[uniffi::export]
pub fn parse_autoeq(text: String) -> Result<ImportedProfile, ImportError> {
    let imported = autoeq::parse(&text).map_err(|message| ImportError::Invalid { message })?;
    let skipped = imported.skipped.try_into().unwrap_or(u32::MAX);
    Ok(ImportedProfile { profile: imported.profile, skipped })
}

/// A profile as an AutoEq / Equalizer APO `ParametricEQ.txt`, which `parse_autoeq` reads back.
/// `device_name` goes in a comment at the top.
#[uniffi::export]
pub fn export_autoeq(profile: DeviceProfile, device_name: String) -> String {
    autoeq::write(&profile, &device_name)
}

/// Upstream's ranges for bands, gain and Q, and the band limit.
#[uniffi::export]
pub fn limits() -> Limits {
    Limits::UPSTREAM
}

/// Implemented in Swift. Called on a Rust thread: hop to the main actor before touching UI
/// state, and do nothing else there.
#[uniffi::export(foreign)]
pub trait CoreListener: Send + Sync {
    fn state_changed(&self, snapshot: Snapshot);
}

#[derive(uniffi::Object)]
pub struct Core {
    control: control::Handle,
    _lock: InstanceLock,
}

impl Core {
    /// Starts the core with Rust callbacks: `eqbar-cli` uses this, with `log` for `--watch`.
    pub fn start_with(on_change: OnChange, log: Option<Log>) -> Result<Arc<Core>, CoreError> {
        let dir = store::dir();
        let lock = lock::acquire(dir.as_deref()).map_err(|message| CoreError::AlreadyRunning { message })?;
        let path = store::default_path()
            .ok_or_else(|| CoreError::Failed { message: "No Application Support folder".into() })?;
        let store = Store::open(path);
        let control = control::spawn(store, on_change, log).map_err(|message| CoreError::Failed { message })?;
        Ok(Arc::new(Core { control, _lock: lock }))
    }
}

#[uniffi::export]
impl Core {
    #[uniffi::constructor]
    pub fn start(listener: Arc<dyn CoreListener>) -> Result<Arc<Core>, CoreError> {
        Core::start_with(Box::new(move |snapshot| listener.state_changed(snapshot)), None)
    }

    /// Devices, the active device, engine status and the limiter, as last published.
    pub fn snapshot(&self) -> Snapshot {
        self.control.snapshot()
    }

    pub fn profile(&self, uid: String) -> Option<DeviceProfile> {
        self.control.profile(&uid)
    }

    /// Replaces a device's profile. Applies live if it's the active device; saved shortly after.
    pub fn set_profile(&self, uid: String, profile: DeviceProfile) {
        self.control.send(Command::SetProfile(uid, profile));
    }

    pub fn set_enabled(&self, uid: String, enabled: bool) {
        self.control.send(Command::SetEnabled(uid, enabled));
    }

    pub fn set_limiter(&self, on: bool) {
        self.control.send(Command::SetLimiter(on));
    }

    pub fn copy_profile(&self, from: String, to: String) {
        self.control.send(Command::CopyProfile { from, to });
    }

    pub fn rename_device(&self, uid: String, name: String) {
        self.control.send(Command::Rename(uid, name));
    }

    pub fn forget_device(&self, uid: String) {
        self.control.send(Command::Forget(uid));
    }

    /// The profile's response in dB at `points` frequencies spaced evenly on a log scale from
    /// 20 Hz to 20 kHz, both ends included. Preamp not included.
    pub fn response_db(&self, profile: DeviceProfile, sample_rate: f64, points: u32) -> Vec<f32> {
        adapter::response_db(&profile, sample_rate, points)
    }

    /// Peaks since the last call, and whether the output clipped.
    pub fn meters(&self) -> Meters {
        self.control.meters()
    }

    /// From Swift's NSWorkspace.didWakeNotification: rebuilds the tap and aggregate.
    pub fn system_did_wake(&self) {
        self.control.send(Command::SystemDidWake);
    }

    /// Tries a failed output again now, for the panel's Retry button.
    pub fn retry(&self) {
        self.control.send(Command::Retry);
    }

    /// Drops the engine, restoring normal audio, and saves. Call before quitting.
    pub fn shutdown(&self) {
        self.control.shutdown();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn import_reports_skipped_filters() {
        let text = "Preamp: -6.1 dB\n\
            Filter 1: ON LSC Fc 105 Hz Gain 4.5 dB Q 0.70\n\
            Filter 2: ON PK Fc 2800 Hz Gain -2.0 dB Q 1.4\n\
            Filter 3: ON BP Fc 1000 Hz Gain 1.0 dB Q 1.0\n";
        let imported = parse_autoeq(text.into()).unwrap();
        assert_eq!(imported.skipped, 1);
        assert_eq!(imported.profile.preamp_db, -6.1);
        assert_eq!(imported.profile.bands.len(), 2);
        assert_eq!(imported.profile.bands[0].freq, 105.0);
    }

    #[test]
    fn import_rejects_text_with_no_filters() {
        assert!(matches!(parse_autoeq("hello".into()), Err(ImportError::Invalid { .. })));
    }
}

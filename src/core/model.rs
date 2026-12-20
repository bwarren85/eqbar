//! A device's EQ profile, as the store keeps it and the app edits it.

use crate::state::{MAX_BANDS, MAX_FREQ, MAX_GAIN_DB, MAX_Q, MIN_FREQ, MIN_Q};
use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum)]
#[serde(rename_all = "snake_case")]
pub enum BandKind {
    Peak,
    LowShelf,
    HighShelf,
    LowPass,
    HighPass,
}

impl BandKind {
    /// Pass filters have no gain.
    pub fn has_gain(self) -> bool {
        !matches!(self, BandKind::LowPass | BandKind::HighPass)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, uniffi::Record)]
pub struct Band {
    pub kind: BandKind,
    pub freq: f32,
    pub gain: f32,
    pub q: f32,
    pub enabled: bool,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize, uniffi::Record)]
#[serde(default)]
pub struct DeviceProfile {
    pub enabled: bool,
    pub preamp_db: f32,
    pub bands: Vec<Band>,
}

/// What the engine is doing for the current output.
#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
pub enum EngineStatus {
    /// No EQ: the output's profile is off or missing, or there is no output.
    Off,
    Running,
    /// EQ can't process this output, such as encoded passthrough on HDMI.
    Unsupported { reason: String },
    /// The engine has waited a while without hearing any audio, which usually means the
    /// System Audio Recording permission hasn't been given.
    NoAudioYet,
    Failed { message: String },
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct DeviceInfo {
    pub uid: String,
    pub name: String,
    pub transport: String,
    pub connected: bool,
    /// The nominal rate in Hz, or 0 when it isn't known (a disconnected device).
    pub sample_rate: f64,
    /// Has a profile with bands or EQ turned on, so it isn't "Not set up".
    pub configured: bool,
    pub enabled: bool,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct Snapshot {
    /// Connected devices first, then the rest, each group by name.
    pub devices: Vec<DeviceInfo>,
    /// The default output device.
    pub active_uid: Option<String>,
    pub status: EngineStatus,
    pub limiter: bool,
    /// A one-line problem for the panel, such as an unreadable profiles.json.
    pub notice: Option<String>,
}

impl Default for Snapshot {
    fn default() -> Self {
        Snapshot { devices: Vec::new(), active_uid: None, status: EngineStatus::Off, limiter: true, notice: None }
    }
}

/// Upstream's ranges, for the editor's fields and drag limits.
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct Limits {
    pub max_bands: u32,
    pub min_freq: f32,
    pub max_freq: f32,
    pub max_gain_db: f32,
    pub min_q: f32,
    pub max_q: f32,
}

impl Limits {
    pub const UPSTREAM: Limits = Limits {
        max_bands: MAX_BANDS as u32,
        min_freq: MIN_FREQ,
        max_freq: MAX_FREQ,
        max_gain_db: MAX_GAIN_DB,
        min_q: MIN_Q,
        max_q: MAX_Q,
    };
}

/// Linear peak levels since the last read.
#[derive(Clone, Copy, Debug, Default, PartialEq, uniffi::Record)]
pub struct Meters {
    pub input: f32,
    pub output: f32,
    /// The output reached full scale, so it clipped.
    pub clipped: bool,
}

/// `value` clamped into `min..=max`, or `fallback` if it is not a number at all.
fn clamp_finite(value: f32, min: f32, max: f32, fallback: f32) -> f32 {
    if value.is_finite() { value.clamp(min, max) } else { fallback }
}

impl Band {
    /// Clamps to upstream's ranges, so a bad value can't reach the audio or the file.
    pub fn clamped(self) -> Band {
        Band {
            freq: clamp_finite(self.freq, MIN_FREQ, MAX_FREQ, 1_000.0),
            gain: clamp_finite(self.gain, -MAX_GAIN_DB, MAX_GAIN_DB, 0.0),
            q: clamp_finite(self.q, MIN_Q, MAX_Q, std::f32::consts::FRAC_1_SQRT_2),
            ..self
        }
    }
}

impl DeviceProfile {
    /// Every value in range and at most `MAX_BANDS` bands.
    pub fn clamped(mut self) -> DeviceProfile {
        self.preamp_db = clamp_finite(self.preamp_db, -MAX_GAIN_DB, MAX_GAIN_DB, 0.0);
        self.bands.truncate(MAX_BANDS);
        self.bands = self.bands.into_iter().map(Band::clamped).collect();
        self
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn limits_match_upstream() {
        let limits = Limits::UPSTREAM;
        assert_eq!(limits.max_bands, 16);
        assert_eq!((limits.min_freq, limits.max_freq), (20.0, 20_000.0));
        assert_eq!(limits.max_gain_db, 24.0);
        assert_eq!((limits.min_q, limits.max_q), (0.1, 18.0));
    }

    #[test]
    fn clamping_keeps_values_in_upstreams_ranges() {
        let wild = Band { kind: BandKind::Peak, freq: 5.0, gain: 99.0, q: f32::NAN, enabled: true };
        let profile = DeviceProfile { enabled: true, preamp_db: f32::INFINITY, bands: vec![wild; 20] };
        let profile = profile.clamped();
        assert_eq!(profile.bands.len(), MAX_BANDS);
        assert_eq!(profile.preamp_db, 0.0);
        let band = profile.bands[0];
        assert_eq!((band.freq, band.gain), (MIN_FREQ, MAX_GAIN_DB));
        assert_eq!(band.q, std::f32::consts::FRAC_1_SQRT_2);
    }

    #[test]
    fn kinds_are_stored_in_snake_case() {
        assert_eq!(serde_json::to_string(&BandKind::LowShelf).unwrap(), "\"low_shelf\"");
    }
}

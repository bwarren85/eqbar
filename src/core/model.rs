//! A device's EQ profile, as the store keeps it and the app edits it.

use crate::state::{MAX_BANDS, MAX_FREQ, MAX_GAIN_DB, MAX_Q, MIN_FREQ, MIN_Q};
use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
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

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Band {
    pub kind: BandKind,
    pub freq: f32,
    pub gain: f32,
    pub q: f32,
    pub enabled: bool,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct DeviceProfile {
    pub enabled: bool,
    pub preamp_db: f32,
    pub bands: Vec<Band>,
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

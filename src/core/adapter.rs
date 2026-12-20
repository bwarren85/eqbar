//! Maps a device profile onto upstream's `EqState`, which the frozen engine and DSP take.

use super::model::{Band, BandKind, DeviceProfile};
use crate::dsp::chain::ChainParams;
use crate::dsp::stages::Stages;
use crate::state::{self, EqState, FilterKind, MAX_FREQ, MIN_FREQ, Mode};

fn filter_kind(kind: BandKind) -> FilterKind {
    match kind {
        BandKind::Peak => FilterKind::Peak,
        BandKind::LowShelf => FilterKind::LowShelf,
        BandKind::HighShelf => FilterKind::HighShelf,
        BandKind::LowPass => FilterKind::LowPass,
        BandKind::HighPass => FilterKind::HighPass,
    }
}

fn to_band(band: &Band) -> state::Band {
    state::Band {
        kind: filter_kind(band.kind),
        freq: band.freq,
        gain_db: band.gain,
        q: band.q,
        enabled: true,
    }
}

/// Parametric mode with the profile's enabled bands and preamp. Graphic EQ, bass, treble and
/// balance stay neutral, and the sweep stays off.
pub fn eq_state(profile: &DeviceProfile, limiter: bool) -> EqState {
    EqState {
        mode: Mode::Parametric,
        bands: profile.bands.iter().filter(|b| b.enabled).map(to_band).collect(),
        preamp_db: profile.preamp_db,
        clip_protection: limiter,
        bypass: false,
        ..EqState::default()
    }
}

pub fn chain_params(profile: &DeviceProfile, limiter: bool, sample_rate: f64) -> ChainParams {
    ChainParams::from_state(&eq_state(profile, limiter), sample_rate)
}

/// `points` frequencies spaced evenly on a log scale from 20 Hz to 20 kHz, both included.
pub fn response_freqs(points: u32) -> Vec<f32> {
    let (lo, hi) = ((MIN_FREQ as f64).ln(), (MAX_FREQ as f64).ln());
    let last = points.saturating_sub(1).max(1) as f64;
    (0..points)
        .map(|i| (lo + (hi - lo) * i as f64 / last).exp() as f32)
        .collect()
}

/// The profile's response in dB at each of `response_freqs(points)`, worked out from the same
/// filter coefficients the audio thread runs. The preamp is not included.
pub fn response_db(profile: &DeviceProfile, sample_rate: f64, points: u32) -> Vec<f32> {
    let stages = Stages::new(&eq_state(profile, false), sample_rate);
    response_freqs(points)
        .into_iter()
        .map(|f| stages.magnitude_db(f as f64, sample_rate) as f32)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dsp::response;

    fn band(kind: BandKind, freq: f32, gain: f32, q: f32, enabled: bool) -> Band {
        Band { kind, freq, gain, q, enabled }
    }

    fn profile() -> DeviceProfile {
        DeviceProfile {
            enabled: true,
            preamp_db: -3.5,
            bands: vec![
                band(BandKind::LowShelf, 105.0, -2.0, 0.71, true),
                band(BandKind::Peak, 2800.0, 1.5, 1.4, false),
                band(BandKind::HighShelf, 3000.0, -15.0, 0.71, true),
                band(BandKind::HighPass, 30.0, 0.0, 0.71, true),
                band(BandKind::Peak, 60.0, 6.0, 4.0, true),
            ],
        }
    }

    #[test]
    fn disabled_bands_are_left_out_and_kinds_map_across() {
        let state = eq_state(&profile(), true);
        let kinds: Vec<FilterKind> = state.bands.iter().map(|b| b.kind).collect();
        assert_eq!(
            kinds,
            [FilterKind::LowShelf, FilterKind::HighShelf, FilterKind::HighPass, FilterKind::Peak]
        );
        assert!(state.bands.iter().all(|b| b.enabled));
        assert_eq!((state.bands[0].freq, state.bands[0].gain_db, state.bands[0].q), (105.0, -2.0, 0.71));
    }

    #[test]
    fn everything_else_is_neutral() {
        let state = eq_state(&profile(), true);
        assert_eq!(state.mode, Mode::Parametric);
        assert_eq!(state.preamp_db, -3.5);
        assert!(state.clip_protection);
        assert!(!eq_state(&profile(), false).clip_protection);
        assert!(!state.bypass);
        assert!(!state.sweep.enabled);
        assert_eq!((state.bass_db, state.treble_db, state.balance), (0.0, 0.0, 0.0));
        let params = chain_params(&profile(), true, 48_000.0);
        assert!(params.sweep.is_none());
        assert!(params.limit);
    }

    #[test]
    fn frequencies_run_from_20_hz_to_20_khz_on_a_log_scale() {
        let freqs = response_freqs(4);
        assert_eq!(freqs.len(), 4);
        assert!((freqs[0] - 20.0).abs() < 1e-3);
        assert!((freqs[1] - 200.0).abs() < 1e-2);
        assert!((freqs[3] - 20_000.0).abs() < 1.0);
        assert!(response_freqs(0).is_empty());
        assert_eq!(response_freqs(1).len(), 1);
    }

    /// The drawn curve must be what's processed: compare against upstream's own response for
    /// the same bands, built with upstream's types rather than through the adapter.
    #[test]
    fn response_matches_upstream() {
        for rate in [44_100.0, 48_000.0, 96_000.0] {
            let upstream = EqState {
                bands: vec![
                    state::Band { kind: FilterKind::LowShelf, freq: 105.0, gain_db: -2.0, q: 0.71, enabled: true },
                    state::Band { kind: FilterKind::HighShelf, freq: 3000.0, gain_db: -15.0, q: 0.71, enabled: true },
                    state::Band { kind: FilterKind::HighPass, freq: 30.0, gain_db: 0.0, q: 0.71, enabled: true },
                    state::Band { kind: FilterKind::Peak, freq: 60.0, gain_db: 6.0, q: 4.0, enabled: true },
                ],
                ..EqState::default()
            };
            let ours = response_db(&profile(), rate, 200);
            let theirs = response::total_db(&upstream, &response_freqs(200), rate);
            for (i, (a, b)) in ours.iter().zip(&theirs).enumerate() {
                assert!((a - b).abs() < 1e-4, "at point {i}, {rate} Hz: {a} vs {b}");
            }
        }
    }
}

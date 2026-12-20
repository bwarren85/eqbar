//! EQ Bar's core: upstream's audio engine and DSP, plus the per-device profile store and
//! control thread that the SwiftUI app drives through UniFFI.

// Frozen upstream core (see docs/UPSTREAM.md). Only part of it is used, so dead code is
// allowed rather than editing the files.
#[allow(dead_code)]
mod audio;
#[allow(dead_code)]
mod dsp;
#[allow(dead_code)]
mod state;

pub mod core;
pub mod ffi;

uniffi::setup_scaffolding!("eqcore");

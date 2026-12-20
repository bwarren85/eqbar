//! `eqbar-cli --status`: what EQ Bar would work with, for setup checks and bug reports.
//! Moved from upstream's main.rs.

use crate::audio::devices;

/// Prints the output device and its format. It only reads: no audio is started and no file
/// is changed. Fails if EQ could not run on the output as things are.
pub fn print() -> Result<(), String> {
    println!("EQ Bar {}", env!("CARGO_PKG_VERSION"));
    let mut problems = Vec::new();

    let Some(device) = devices::default_output_device() else {
        return Err("no default output device".into());
    };
    let name = devices::device_name(device).unwrap_or_else(|| "unnamed".into());
    let uid = devices::device_uid(device).map(|u| u.to_string()).unwrap_or_default();
    println!("output: {name} [{uid}]");
    if devices::aggregate_composition(device).is_some() {
        println!("aggregate of: {}", devices::sub_device_names(device).join(", "));
    }
    match devices::sample_rate(device) {
        Some(rate) => println!("sample rate: {rate} Hz"),
        None => problems.push("the output's sample rate can't be read"),
    }
    let formats = devices::output_formats(device);
    let streams: Vec<usize> = formats.iter().map(|f| f.mChannelsPerFrame as usize).collect();
    let channels: usize = streams.iter().sum();
    let float = formats.iter().all(devices::is_float32);
    println!(
        "format: {} stream(s), {channels} channel(s), {}",
        formats.len(),
        if float { "32-bit float" } else { "not 32-bit float" }
    );
    if !float {
        problems.push("the output's format can't be processed");
    }
    let (left, right) = devices::speaker_channels(devices::stereo_channels(device), channels);
    match right {
        Some(right) => println!("speakers: channels {} and {}", left + 1, right + 1),
        None => println!("speakers: channel {} (mono)", left + 1),
    }
    // The stream EQ taps, numbered from 1 here.
    let stream = devices::stream_of_channel(&streams, left).unwrap_or(0);
    println!("tapped: stream {} of {}", stream + 1, streams.len().max(1));
    match problems.is_empty() {
        true => Ok(()),
        false => Err(problems.join("; ")),
    }
}

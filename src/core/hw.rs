//! Core Audio reads the frozen `audio::devices` module doesn't offer: the list of output
//! devices, their transport, and whether they're alive. Its property helpers are private, so
//! the few reads needed are repeated here rather than editing a frozen file.

use crate::audio::devices;
use objc2_core_audio::{
    AudioObjectGetPropertyData, AudioObjectGetPropertyDataSize, AudioObjectID,
    AudioObjectPropertyAddress, AudioObjectPropertyScope, AudioObjectPropertySelector,
    kAudioAggregateDeviceIsPrivateKey, kAudioDevicePropertyDeviceIsAlive,
    kAudioDevicePropertyStreams, kAudioDevicePropertyTransportType, kAudioDeviceTransportTypeAVB,
    kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAirPlay,
    kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
    kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeDisplayPort,
    kAudioDeviceTransportTypeFireWire, kAudioDeviceTransportTypeHDMI,
    kAudioDeviceTransportTypePCI, kAudioDeviceTransportTypeThunderbolt,
    kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeVirtual, kAudioHardwarePropertyDevices,
    kAudioObjectPropertyElementMain, kAudioObjectPropertyScopeGlobal,
    kAudioObjectPropertyScopeOutput,
};
use objc2_foundation::{NSNumber, NSString};
use std::ffi::c_void;
use std::mem::MaybeUninit;
use std::ptr::NonNull;

pub use devices::SYSTEM_OBJECT;

pub fn address(selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress { mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain }
}

/// Reads a fixed-size global property. `T` must match the property's data type exactly.
unsafe fn get<T>(object: AudioObjectID, selector: AudioObjectPropertySelector) -> Option<T> {
    let mut address = address(selector, kAudioObjectPropertyScopeGlobal);
    let mut size = size_of::<T>() as u32;
    let mut value = MaybeUninit::<T>::zeroed();
    let status = unsafe {
        AudioObjectGetPropertyData(
            object,
            NonNull::from(&mut address),
            0,
            std::ptr::null(),
            NonNull::from(&mut size),
            NonNull::new_unchecked(value.as_mut_ptr().cast::<c_void>()),
        )
    };
    (status == 0 && size as usize == size_of::<T>()).then(|| unsafe { value.assume_init() })
}

/// Reads a property that is an array of object IDs.
fn get_ids(object: AudioObjectID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope) -> Vec<AudioObjectID> {
    let mut address = address(selector, scope);
    let mut size = 0u32;
    let status = unsafe {
        AudioObjectGetPropertyDataSize(object, NonNull::from(&mut address), 0, std::ptr::null(), NonNull::from(&mut size))
    };
    let count = size as usize / size_of::<AudioObjectID>();
    if status != 0 || count == 0 {
        return Vec::new();
    }
    let mut ids = vec![0 as AudioObjectID; count];
    let mut size = (count * size_of::<AudioObjectID>()) as u32;
    let status = unsafe {
        AudioObjectGetPropertyData(
            object,
            NonNull::from(&mut address),
            0,
            std::ptr::null(),
            NonNull::from(&mut size),
            NonNull::new_unchecked(ids.as_mut_ptr().cast::<c_void>()),
        )
    };
    if status != 0 {
        return Vec::new();
    }
    // The list may have shrunk between the two calls.
    ids.truncate(size as usize / size_of::<AudioObjectID>());
    ids
}

/// A private aggregate, such as the one our own engine makes. It is never a choice of output.
fn is_private_aggregate(device: AudioObjectID) -> bool {
    let Some(composition) = devices::aggregate_composition(device) else {
        return false;
    };
    let key = NSString::from_str(kAudioAggregateDeviceIsPrivateKey.to_str().unwrap_or_default());
    composition
        .objectForKey(&key)
        .and_then(|value| value.downcast::<NSNumber>().ok())
        .is_some_and(|number| number.boolValue())
}

/// Every device that can play audio, in Core Audio's order, leaving out private aggregates.
pub fn output_devices() -> Vec<AudioObjectID> {
    get_ids(SYSTEM_OBJECT, kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
        .into_iter()
        .filter(|&d| !get_ids(d, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).is_empty())
        .filter(|&d| !is_private_aggregate(d))
        .collect()
}

pub fn is_alive(device: AudioObjectID) -> bool {
    unsafe { get::<u32>(device, kAudioDevicePropertyDeviceIsAlive) }.is_some_and(|alive| alive != 0)
}

/// How a device is connected, as stored in profiles.json: "usb", "bluetooth", "builtin"…
pub fn transport(device: AudioObjectID) -> &'static str {
    transport_name(unsafe { get::<u32>(device, kAudioDevicePropertyTransportType) }.unwrap_or(0))
}

fn transport_name(code: u32) -> &'static str {
    #[allow(non_upper_case_globals)]
    match code {
        kAudioDeviceTransportTypeBuiltIn => "builtin",
        kAudioDeviceTransportTypeUSB => "usb",
        kAudioDeviceTransportTypeBluetooth | kAudioDeviceTransportTypeBluetoothLE => "bluetooth",
        kAudioDeviceTransportTypeHDMI => "hdmi",
        kAudioDeviceTransportTypeDisplayPort => "displayport",
        kAudioDeviceTransportTypeAirPlay => "airplay",
        kAudioDeviceTransportTypeThunderbolt => "thunderbolt",
        kAudioDeviceTransportTypePCI => "pci",
        kAudioDeviceTransportTypeFireWire => "firewire",
        kAudioDeviceTransportTypeAVB => "avb",
        kAudioDeviceTransportTypeAggregate => "aggregate",
        kAudioDeviceTransportTypeVirtual => "virtual",
        _ => "other",
    }
}

pub fn uid(device: AudioObjectID) -> Option<String> {
    devices::device_uid(device).map(|uid| uid.to_string())
}

/// The connected output device with this UID, if there is one.
pub fn device_with_uid(wanted: &str) -> Option<AudioObjectID> {
    output_devices().into_iter().find(|&d| uid(d).as_deref() == Some(wanted))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn transports_have_stable_names() {
        assert_eq!(transport_name(kAudioDeviceTransportTypeUSB), "usb");
        assert_eq!(transport_name(kAudioDeviceTransportTypeBluetoothLE), "bluetooth");
        assert_eq!(transport_name(0), "other");
    }

    /// Needs real hardware: run with `cargo test hw -- --ignored`.
    #[test]
    #[ignore]
    fn lists_the_default_output() {
        let default = devices::default_output_device().unwrap();
        assert!(output_devices().contains(&default));
        assert!(is_alive(default));
        let uid = uid(default).unwrap();
        assert_eq!(device_with_uid(&uid), Some(default));
    }
}

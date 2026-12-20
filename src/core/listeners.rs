//! Core Audio property listeners. Each callback maps the change to an event, hands it to the
//! control thread through `notify`, and returns: no other work happens on Core Audio's thread.

use super::hw::{self, SYSTEM_OBJECT};
use objc2_core_audio::{
    AudioObjectAddPropertyListener, AudioObjectID, AudioObjectPropertyAddress,
    AudioObjectPropertySelector, AudioObjectRemovePropertyListener,
    kAudioDevicePropertyDeviceIsAlive, kAudioDevicePropertyNominalSampleRate,
    kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices,
    kAudioHardwarePropertyServiceRestarted, kAudioObjectPropertyScopeGlobal,
};
use std::ffi::c_void;
use std::ptr::NonNull;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum HwEvent {
    DefaultOutputChanged,
    DevicesChanged,
    ServiceRestarted,
    SampleRateChanged(AudioObjectID),
    DeviceAliveChanged(AudioObjectID),
}

/// The callback passed to Core Audio as client data. A struct around the boxed closure, so a
/// reference to it is a thin pointer that fits in a `*mut c_void`.
struct Client(Box<dyn Fn(HwEvent) + Send + Sync>);

const SYSTEM_SELECTORS: [AudioObjectPropertySelector; 3] = [
    kAudioHardwarePropertyDefaultOutputDevice,
    kAudioHardwarePropertyDevices,
    kAudioHardwarePropertyServiceRestarted,
];
const DEVICE_SELECTORS: [AudioObjectPropertySelector; 2] =
    [kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyDeviceIsAlive];

/// Registered listeners. Dropping it removes them.
pub struct Listeners {
    /// Passed to Core Audio as the client data. Deliberately never freed: Core Audio may still
    /// be delivering a notification while a listener is being removed, so the closure has to
    /// outlive the registration. It is one small allocation per `Listeners`.
    client: &'static Client,
    /// The device whose rate and liveness are watched.
    device: Option<AudioObjectID>,
}

unsafe extern "C-unwind" fn on_change(
    object: AudioObjectID,
    count: u32,
    addresses: NonNull<AudioObjectPropertyAddress>,
    client: *mut c_void,
) -> i32 {
    let notify = unsafe { &(*client.cast::<Client>()).0 };
    let addresses = unsafe { std::slice::from_raw_parts(addresses.as_ptr(), count as usize) };
    for address in addresses {
        #[allow(non_upper_case_globals)]
        let event = match address.mSelector {
            kAudioHardwarePropertyDefaultOutputDevice => HwEvent::DefaultOutputChanged,
            kAudioHardwarePropertyDevices => HwEvent::DevicesChanged,
            kAudioHardwarePropertyServiceRestarted => HwEvent::ServiceRestarted,
            kAudioDevicePropertyNominalSampleRate => HwEvent::SampleRateChanged(object),
            kAudioDevicePropertyDeviceIsAlive => HwEvent::DeviceAliveChanged(object),
            _ => continue,
        };
        notify(event);
    }
    0
}

impl Listeners {
    /// Starts listening to the system object for default output, device list and service
    /// restart changes.
    pub fn new(notify: impl Fn(HwEvent) + Send + Sync + 'static) -> Result<Listeners, String> {
        let client: &'static Client = Box::leak(Box::new(Client(Box::new(notify))));
        let listeners = Listeners { client, device: None };
        for selector in SYSTEM_SELECTORS {
            let status = listeners.add(SYSTEM_OBJECT, selector);
            if status != 0 {
                return Err(format!("Couldn't watch for audio device changes (error {status})"));
            }
        }
        Ok(listeners)
    }

    fn client(&self) -> *mut c_void {
        (self.client as *const Client).cast_mut().cast()
    }

    fn add(&self, object: AudioObjectID, selector: AudioObjectPropertySelector) -> i32 {
        let address = hw::address(selector, kAudioObjectPropertyScopeGlobal);
        unsafe { AudioObjectAddPropertyListener(object, NonNull::from(&address), Some(on_change), self.client()) }
    }

    fn remove(&self, object: AudioObjectID, selector: AudioObjectPropertySelector) {
        let address = hw::address(selector, kAudioObjectPropertyScopeGlobal);
        unsafe { AudioObjectRemovePropertyListener(object, NonNull::from(&address), Some(on_change), self.client()) };
    }

    /// Watches `device`'s sample rate and liveness instead of the previous device's.
    pub fn watch_device(&mut self, device: Option<AudioObjectID>) {
        if self.device == device {
            return;
        }
        if let Some(old) = self.device.take() {
            DEVICE_SELECTORS.iter().for_each(|&s| self.remove(old, s));
        }
        if let Some(new) = device {
            // A device that has just gone away can refuse; the device list change covers it.
            DEVICE_SELECTORS.iter().for_each(|&s| _ = self.add(new, s));
            self.device = Some(new);
        }
    }

    pub fn watched_device(&self) -> Option<AudioObjectID> {
        self.device
    }
}

impl Drop for Listeners {
    fn drop(&mut self) {
        self.watch_device(None);
        SYSTEM_SELECTORS.iter().for_each(|&s| self.remove(SYSTEM_OBJECT, s));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::audio::devices;

    /// Needs real hardware: registers and removes listeners without changing anything.
    #[test]
    #[ignore]
    fn registers_and_removes_listeners() {
        let mut listeners = Listeners::new(|_| {}).unwrap();
        listeners.watch_device(devices::default_output_device());
        assert!(listeners.watched_device().is_some());
        listeners.watch_device(None);
        assert_eq!(listeners.watched_device(), None);
    }
}

//! The control thread. It owns the engine, applies profile changes, follows the default
//! output, and publishes a `Snapshot` whenever what the UI shows changes. Everything else
//! (FFI calls, Core Audio listeners, engine starts) talks to it through `Command`s.

use super::adapter;
use super::hw;
use super::listeners::{HwEvent, Listeners};
use super::model::{DeviceInfo, DeviceProfile, EngineStatus, Meters, Snapshot};
use super::reconcile::{self, Action, Debounce, Output, Slot};
use super::store::{self, Store};
use crate::audio::devices;
use crate::audio::engine::{self, Engine};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

/// Device events arriving within this long of each other are handled once.
const DEVICE_DEBOUNCE: Duration = Duration::from_millis(150);
const SAVE_DELAY: Duration = Duration::from_secs(1);
/// After a failed save, when to try again.
const SAVE_RETRY: Duration = Duration::from_secs(10);
/// How long to wait for any audio before suggesting the permission. From upstream's app.rs.
const SILENCE_HINT_AFTER: Duration = Duration::from_secs(8);
/// While an engine runs, how often to check that it hasn't failed and whether audio arrives.
const WATCH_INTERVAL: Duration = Duration::from_secs(1);
/// When the audio thread's parameter queue was full, how soon to try again.
const PARAMS_RETRY: Duration = Duration::from_millis(20);
/// Upstream's message for an output whose format the IOProc can't write (engine.rs).
const UNSUPPORTED_FORMAT: &str = "EQ can't process this output's audio format. If it passes encoded \
    audio through to a receiver, switch that off in Audio MIDI Setup.";

pub enum Command {
    Hw(HwEvent),
    SystemDidWake,
    Retry,
    SetProfile(String, DeviceProfile),
    SetEnabled(String, bool),
    SetLimiter(bool),
    CopyProfile { from: String, to: String },
    Rename(String, String),
    Forget(String),
    /// An engine start on a starter thread finished.
    Started { generation: u64, output: Output, result: Result<Engine, String> },
    Shutdown(Sender<()>),
}

pub type OnChange = Box<dyn Fn(Snapshot) + Send>;
pub type Log = Box<dyn Fn(&str) + Send>;

/// Peaks gathered from the running engine, shared by the UI's meter reads and the control
/// thread's silence check, so neither steals the other's readings.
#[derive(Default)]
struct MeterHub {
    engine: Option<Arc<engine::Meters>>,
    input: f32,
    output: f32,
    /// Any audio has arrived through a tap since the process started.
    heard: bool,
}

impl MeterHub {
    fn collect(&mut self) {
        if let Some(meters) = &self.engine {
            let (input, output) = meters.take();
            self.input = self.input.max(input);
            self.output = self.output.max(output);
            self.heard |= input > 1e-5;
        }
    }

    fn take(&mut self) -> Meters {
        self.collect();
        let meters = Meters { input: self.input, output: self.output, clipped: self.output >= 1.0 };
        (self.input, self.output) = (0.0, 0.0);
        meters
    }
}

/// State read from other threads. Locks are held only briefly, never across a callback.
pub struct Shared {
    store: Mutex<Store>,
    snapshot: Mutex<Snapshot>,
    meters: Mutex<MeterHub>,
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    // A panic elsewhere leaves the data as it was; carry on with it.
    mutex.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// The other threads' way in. Dropping it shuts the control thread down.
pub struct Handle {
    tx: Sender<Command>,
    shared: Arc<Shared>,
    thread: Mutex<Option<JoinHandle<()>>>,
}

impl Handle {
    pub fn send(&self, command: Command) {
        // Fails only after shutdown, when there is nothing left to do.
        _ = self.tx.send(command);
    }

    pub fn snapshot(&self) -> Snapshot {
        lock(&self.shared.snapshot).clone()
    }

    pub fn profile(&self, uid: &str) -> Option<DeviceProfile> {
        lock(&self.shared.store).profile(uid).cloned()
    }

    pub fn meters(&self) -> Meters {
        lock(&self.shared.meters).take()
    }

    /// Drops the engine, which restores normal audio, and saves. Waits for the control thread.
    pub fn shutdown(&self) {
        let Some(thread) = lock(&self.thread).take() else {
            return;
        };
        let (ack, done) = mpsc::channel();
        if self.tx.send(Command::Shutdown(ack)).is_ok() {
            _ = done.recv_timeout(Duration::from_secs(5));
        }
        _ = thread.join();
    }
}

impl Drop for Handle {
    fn drop(&mut self) {
        self.shutdown();
    }
}

/// Starts the control thread with `store`. `on_change` gets each new snapshot, on the control
/// thread. `log`, if given, gets a line for every event and decision (`--watch`).
pub fn spawn(store: Store, on_change: OnChange, log: Option<Log>) -> Result<Handle, String> {
    let (tx, rx) = mpsc::channel();
    let events = tx.clone();
    let listeners = Listeners::new(move |event| _ = events.send(Command::Hw(event)))?;
    let shared = Arc::new(Shared {
        store: Mutex::new(store),
        snapshot: Mutex::new(Snapshot::default()),
        meters: Mutex::new(MeterHub::default()),
    });
    let control = Control {
        rx,
        tx: tx.clone(),
        shared: shared.clone(),
        on_change,
        log,
        listeners,
        engine: None,
        slot: Slot::Idle,
        generation: 0,
        last_error: String::new(),
        output: None,
        connected: Vec::new(),
        devices: Debounce::new(DEVICE_DEBOUNCE),
        save: Debounce::new(SAVE_DELAY),
        save_error: None,
        rebuild: false,
        waiting_since: None,
        next_watch: None,
        params_pending: false,
        published: None,
    };
    let thread = std::thread::Builder::new()
        .name("eqbar-control".into())
        .spawn(move || control.run())
        .map_err(|e| format!("Couldn't start the control thread: {e}"))?;
    Ok(Handle { tx, shared, thread: Mutex::new(Some(thread)) })
}

struct Control {
    rx: Receiver<Command>,
    /// For starter threads to report back.
    tx: Sender<Command>,
    shared: Arc<Shared>,
    on_change: OnChange,
    log: Option<Log>,
    listeners: Listeners,
    engine: Option<Engine>,
    slot: Slot,
    /// Counts engine starts and stops, so a start that finishes after it stopped mattering
    /// can be recognised and dropped.
    generation: u64,
    last_error: String,
    /// The default output.
    output: Option<Output>,
    /// Connected output devices and their rates, as of the last refresh.
    connected: Vec<(String, f64)>,
    devices: Debounce,
    save: Debounce,
    save_error: Option<String>,
    /// Tear down and rebuild the tap and aggregate at the next reconcile, even on the same
    /// output: after a rate change, wake or service restart, a kept tap can deliver silence.
    rebuild: bool,
    /// When the engine began waiting for its first audio.
    waiting_since: Option<Instant>,
    next_watch: Option<Instant>,
    params_pending: bool,
    published: Option<Snapshot>,
}

impl Control {
    fn log(&self, line: impl FnOnce() -> String) {
        if let Some(log) = &self.log {
            log(&line());
        }
    }

    fn store(&self) -> MutexGuard<'_, Store> {
        lock(&self.shared.store)
    }

    /// A device's profile (empty if it has none) and the limiter setting, for the engine.
    fn settings(&self, uid: &str) -> (DeviceProfile, bool) {
        let store = self.store();
        (store.profile(uid).cloned().unwrap_or_default(), store.limiter())
    }

    fn run(mut self) {
        let now = Instant::now();
        self.refresh();
        self.reconcile(now);
        self.publish();
        loop {
            let now = Instant::now();
            let received = match self.next_deadline(now) {
                Some(deadline) => self.rx.recv_timeout(deadline.saturating_duration_since(now)),
                None => self.rx.recv().map_err(|_| RecvTimeoutError::Disconnected),
            };
            match received {
                Ok(Command::Shutdown(ack)) => {
                    self.finish();
                    _ = ack.send(());
                    return;
                }
                Ok(command) => self.handle(command, Instant::now()),
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => return self.finish(),
            }
            self.timers(Instant::now());
            self.publish();
        }
    }

    /// The soonest time something needs doing, or None to sleep until the next command.
    fn next_deadline(&self, now: Instant) -> Option<Instant> {
        let retry = match &self.slot {
            Slot::Failed { retry_at, .. } => Some(*retry_at),
            _ => None,
        };
        let hint = self.waiting_since.map(|since| since + SILENCE_HINT_AFTER).filter(|&t| t > now);
        let params = self.params_pending.then(|| now + PARAMS_RETRY);
        [self.devices.due(), self.save.due(), retry, hint, self.next_watch, params]
            .into_iter()
            .flatten()
            .min()
    }

    fn handle(&mut self, command: Command, now: Instant) {
        let active = self.output.as_ref().map(|o| o.uid.clone());
        let is_active = |uid: &str| active.as_deref() == Some(uid);
        match command {
            Command::Hw(event) => {
                self.log(|| format!("event: {event:?}"));
                let watched = self.listeners.watched_device();
                match event {
                    HwEvent::ServiceRestarted => self.rebuild = true,
                    HwEvent::SampleRateChanged(id) if Some(id) == watched => self.rebuild = true,
                    _ => {}
                }
                self.devices.poke(now);
            }
            Command::SystemDidWake => {
                self.log(|| "event: system did wake".into());
                self.rebuild = true;
                self.devices.poke(now);
            }
            Command::Retry => {
                self.log(|| "retry requested".into());
                if matches!(self.slot, Slot::Failed { .. }) {
                    self.slot = Slot::Idle;
                }
                self.reconcile(now);
            }
            Command::SetProfile(uid, profile) => {
                self.store().set_profile(&uid, profile);
                if is_active(&uid) {
                    self.reconcile(now);
                }
            }
            Command::SetEnabled(uid, enabled) => {
                self.log(|| format!("{uid}: EQ {}", if enabled { "on" } else { "off" }));
                self.store().set_enabled(&uid, enabled);
                if is_active(&uid) {
                    self.reconcile(now);
                }
            }
            Command::SetLimiter(on) => {
                self.store().set_limiter(on);
                self.reconcile(now);
            }
            Command::CopyProfile { from, to } => {
                self.store().copy_profile(&from, &to);
                if is_active(&to) {
                    self.reconcile(now);
                }
            }
            Command::Rename(uid, name) => self.store().rename(&uid, &name),
            Command::Forget(uid) => {
                self.store().forget(&uid);
                // Still connected, it comes straight back as a new, Off device.
                self.refresh();
                self.reconcile(now);
            }
            Command::Started { generation, output, result } => self.started(generation, output, result, now),
            Command::Shutdown(_) => unreachable!("handled in run"),
        }
        // Each change pushes the save back, so a drag is saved once, after it ends.
        if self.store().is_dirty() {
            self.save.poke(now);
        }
    }

    fn timers(&mut self, now: Instant) {
        if self.devices.fire(now) {
            self.refresh();
            self.reconcile(now);
        }
        if matches!(self.slot, Slot::Failed { retry_at, .. } if now >= retry_at) {
            self.reconcile(now);
        }
        if self.next_watch.is_some_and(|t| now >= t) {
            self.watch(now);
        }
        if self.params_pending {
            self.push();
        }
        if self.save.fire(now) {
            self.save_store(now);
        }
    }

    /// Re-reads the default output and the connected devices, recording each in the store.
    fn refresh(&mut self) {
        let id = devices::default_output_device();
        self.output = id.and_then(|id| Some(Output { id, uid: hw::uid(id)?, rate: devices::sample_rate(id) }));
        let seen_at = store::now_stamp();
        let connected: Vec<(String, String, &'static str, f64)> = hw::output_devices()
            .into_iter()
            .filter_map(|d| {
                let name = devices::device_name(d).unwrap_or_else(|| "Output".into());
                Some((hw::uid(d)?, name, hw::transport(d), devices::sample_rate(d).unwrap_or(0.0)))
            })
            .collect();
        let mut store = self.store();
        for (uid, name, transport, _) in &connected {
            if store.see_device(uid, name, transport, &seen_at) {
                self.log(|| format!("new device: {name} [{uid}] ({transport}), stored Off"));
            }
        }
        let dirty = store.is_dirty();
        drop(store);
        if dirty && self.save.due().is_none() {
            self.save.poke(Instant::now());
        }
        self.connected = connected.into_iter().map(|(uid, _, _, rate)| (uid, rate)).collect();
        self.listeners.watch_device(id);
        self.log(|| match &self.output {
            Some(o) => format!("default output: {} [{}] at {:?} Hz", self.name_of(&o.uid), o.uid, o.rate),
            None => "default output: none".into(),
        });
    }

    fn name_of(&self, uid: &str) -> String {
        self.store().entry(uid).map_or_else(|| uid.to_owned(), |e| e.name.clone())
    }

    fn reconcile(&mut self, now: Instant) {
        if std::mem::take(&mut self.rebuild) && self.slot != Slot::Idle {
            self.log(|| "rebuilding the tap and aggregate".into());
            self.stop_engine();
        }
        let enabled = self
            .output
            .as_ref()
            .and_then(|o| self.store().profile(&o.uid).map(|p| p.enabled))
            .unwrap_or(false);
        let action = reconcile::decide(self.output.as_ref(), enabled, &self.slot, now);
        if action != Action::Push {
            self.log(|| format!("reconcile: {action:?} (EQ {}, engine {:?})", if enabled { "on" } else { "off" }, self.slot));
        }
        match action {
            Action::Keep | Action::WaitUntil(_) => {}
            Action::Stop => self.stop_engine(),
            Action::Push => self.push(),
            Action::Start => {
                self.stop_engine();
                if let Some(output) = self.output.clone() {
                    self.start(output, now);
                }
            }
        }
    }

    fn start(&mut self, output: Output, now: Instant) {
        // The engine refuses these too, but only after it has made a tap and an aggregate.
        if !devices::output_formats(output.id).iter().all(devices::is_float32) {
            self.log(|| format!("unsupported: {UNSUPPORTED_FORMAT}"));
            self.slot = Slot::Unsupported(output);
            return;
        }
        let (profile, limiter) = self.settings(&output.uid);
        self.generation += 1;
        let generation = self.generation;
        let tx = self.tx.clone();
        let device = output.id;
        let for_thread = output.clone();
        // Engine::start can wait until something plays or the permission prompt is answered,
        // so it runs on its own thread.
        let spawned = std::thread::Builder::new().name("eqbar-start".into()).spawn(move || {
            let result = Engine::start(device, |rate| adapter::chain_params(&profile, limiter, rate));
            _ = tx.send(Command::Started { generation, output: for_thread, result });
        });
        match spawned {
            Ok(_) => {
                self.log(|| format!("starting the engine on {}", output.uid));
                self.slot = Slot::Starting(output);
                if !lock(&self.shared.meters).heard {
                    self.waiting_since.get_or_insert(now);
                }
                self.next_watch = Some(now + WATCH_INTERVAL);
            }
            Err(error) => self.fail(output, format!("Couldn't start audio processing: {error}"), now),
        }
    }

    fn started(&mut self, generation: u64, output: Output, result: Result<Engine, String>, now: Instant) {
        if generation != self.generation {
            self.log(|| format!("dropping a start for {} that is no longer wanted", output.uid));
            return;
        }
        match result {
            Ok(engine) => {
                self.log(|| format!("running on {} at {} Hz", output.uid, engine.sample_rate));
                lock(&self.shared.meters).engine = Some(engine.meters.clone());
                self.engine = Some(engine);
                self.slot = Slot::Running(output);
                // The profile may have changed while the engine was starting.
                self.params_pending = true;
                self.next_watch = Some(now + WATCH_INTERVAL);
            }
            Err(error) => self.fail(output, error, now),
        }
    }

    fn fail(&mut self, output: Output, error: String, now: Instant) {
        self.slot = reconcile::failed(&self.slot, output, now);
        self.log(|| format!("failed: {error} ({:?})", self.slot));
        self.last_error = error;
    }

    /// Drops the engine, which restores normal audio, and forgets any start in progress.
    fn stop_engine(&mut self) {
        if self.engine.take().is_some() {
            self.log(|| "engine stopped".into());
        }
        lock(&self.shared.meters).engine = None;
        self.generation += 1;
        self.slot = Slot::Idle;
        self.waiting_since = None;
        self.next_watch = None;
        self.params_pending = false;
    }

    /// Sends the active profile's parameters to the running engine.
    fn push(&mut self) {
        let Some(output) = &self.output else {
            return;
        };
        let (profile, limiter) = self.settings(&output.uid);
        if let Some(engine) = &mut self.engine {
            let params = adapter::chain_params(&profile, limiter, engine.sample_rate);
            self.params_pending = !engine.send(params);
        }
    }

    /// Checks on a running engine: whether it failed, and whether audio has arrived yet.
    fn watch(&mut self, now: Instant) {
        let heard = {
            let mut hub = lock(&self.shared.meters);
            hub.collect();
            hub.heard
        };
        if heard && self.waiting_since.take().is_some() {
            self.log(|| "audio is arriving through the tap".into());
        }
        let failed = self.engine.as_ref().is_some_and(|e| e.meters.failed());
        if failed && let Slot::Running(output) = self.slot.clone() {
            self.stop_engine();
            self.fail(output, "Audio processing stopped unexpectedly".into(), now);
        }
        let watching = matches!(self.slot, Slot::Starting(_) | Slot::Running(_));
        self.next_watch = watching.then(|| now + WATCH_INTERVAL);
    }

    fn save_store(&mut self, now: Instant) {
        let result = self.store().save();
        match result {
            Ok(()) => self.save_error = None,
            Err(error) => {
                self.log(|| error.clone());
                self.save_error = Some(error);
                self.save.poke_after(now, SAVE_RETRY);
            }
        }
    }

    fn status(&self) -> EngineStatus {
        match &self.slot {
            Slot::Idle => EngineStatus::Off,
            Slot::Unsupported(_) => EngineStatus::Unsupported { reason: UNSUPPORTED_FORMAT.into() },
            Slot::Failed { .. } => EngineStatus::Failed { message: self.last_error.clone() },
            Slot::Starting(_) | Slot::Running(_) => {
                let quiet = self.waiting_since.is_some_and(|since| since.elapsed() >= SILENCE_HINT_AFTER);
                if quiet { EngineStatus::NoAudioYet } else { EngineStatus::Running }
            }
        }
    }

    fn snapshot(&self) -> Snapshot {
        let store = self.store();
        let rate_of = |uid: &str| self.connected.iter().find(|(u, _)| u == uid).map(|(_, rate)| *rate);
        let mut devices: Vec<DeviceInfo> = store
            .devices()
            .map(|(uid, entry)| {
                let rate = rate_of(uid);
                DeviceInfo {
                    uid: uid.to_owned(),
                    name: entry.name.clone(),
                    transport: entry.transport.clone(),
                    connected: rate.is_some(),
                    sample_rate: rate.unwrap_or(0.0),
                    configured: entry.profile.enabled || !entry.profile.bands.is_empty(),
                    enabled: entry.profile.enabled,
                }
            })
            .collect();
        devices.sort_by_cached_key(|d| (!d.connected, d.name.to_lowercase()));
        Snapshot {
            devices,
            active_uid: self.output.as_ref().map(|o| o.uid.clone()),
            status: self.status(),
            limiter: store.limiter(),
            notice: self.save_error.clone().or_else(|| store.notice().map(str::to_owned)),
        }
    }

    /// Hands the snapshot to the listener, if it changed.
    fn publish(&mut self) {
        let snapshot = self.snapshot();
        if self.published.as_ref() == Some(&snapshot) {
            return;
        }
        self.log(|| format!("status: {:?}", snapshot.status));
        *lock(&self.shared.snapshot) = snapshot.clone();
        self.published = Some(snapshot.clone());
        (self.on_change)(snapshot);
    }

    fn finish(&mut self) {
        self.stop_engine();
        if self.store().is_dirty() {
            self.save_store(Instant::now());
        }
        self.log(|| "shut down; audio is back to normal".into());
    }
}

//! What the control thread should do with the engine, decided without touching hardware so it
//! can be tested on its own.

use objc2_core_audio::AudioObjectID;
use std::time::{Duration, Instant};

/// Pauses before retrying an output that would not start: the first, doubling to the last.
/// From upstream's app.rs.
pub const RETRY_FIRST: Duration = Duration::from_secs(1);
pub const RETRY_MAX: Duration = Duration::from_secs(60);

/// An output as the engine sees it. A change of sample rate makes it a different output,
/// which needs a fresh tap and aggregate.
#[derive(Clone, Debug, PartialEq)]
pub struct Output {
    pub id: AudioObjectID,
    pub uid: String,
    pub rate: Option<f64>,
}

/// The engine's state, minus the engine itself.
#[derive(Clone, Debug, PartialEq)]
pub enum Slot {
    Idle,
    Starting(Output),
    Running(Output),
    /// EQ can't process this output as it is. Not retried until the output changes.
    Unsupported(Output),
    /// Starting or running failed. Retried at `retry_at`.
    Failed { output: Output, count: u32, retry_at: Instant },
}

impl Slot {
    pub fn output(&self) -> Option<&Output> {
        match self {
            Slot::Idle => None,
            Slot::Starting(o) | Slot::Running(o) | Slot::Unsupported(o) => Some(o),
            Slot::Failed { output, .. } => Some(output),
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Action {
    /// Leave things as they are.
    Keep,
    /// Drop the engine: audio goes back to normal.
    Stop,
    /// Drop whatever is there, then start an engine on the output.
    Start,
    /// The engine already runs on the output: send it the profile's new parameters.
    Push,
    /// The output failed recently: decide again at this time.
    WaitUntil(Instant),
}

/// What to do, given the default output (if any), whether its profile is on, and the engine.
pub fn decide(output: Option<&Output>, enabled: bool, slot: &Slot, now: Instant) -> Action {
    let Some(output) = output.filter(|_| enabled) else {
        return if *slot == Slot::Idle { Action::Keep } else { Action::Stop };
    };
    match slot {
        Slot::Running(o) if o == output => Action::Push,
        // The parameters are sent once the start finishes.
        Slot::Starting(o) | Slot::Unsupported(o) if o == output => Action::Keep,
        Slot::Failed { output: o, retry_at, .. } if o == output && now < *retry_at => Action::WaitUntil(*retry_at),
        _ => Action::Start,
    }
}

/// The slot after a failure on `output`, retried later each time it fails in a row.
pub fn failed(previous: &Slot, output: Output, now: Instant) -> Slot {
    let count = match previous {
        Slot::Failed { output: o, count, .. } if *o == output => count + 1,
        _ => 1,
    };
    let delay = RETRY_FIRST.saturating_mul(1 << (count - 1).min(6)).min(RETRY_MAX);
    Slot::Failed { output, count, retry_at: now + delay }
}

/// A trailing debounce: fires `delay` after the last poke.
#[derive(Debug)]
pub struct Debounce {
    delay: Duration,
    due: Option<Instant>,
}

impl Debounce {
    pub fn new(delay: Duration) -> Debounce {
        Debounce { delay, due: None }
    }

    pub fn poke(&mut self, now: Instant) {
        self.due = Some(now + self.delay);
    }

    /// Fires after a set time instead, such as a retry after a failed save.
    pub fn poke_after(&mut self, now: Instant, delay: Duration) {
        self.due = Some(now + delay);
    }

    pub fn due(&self) -> Option<Instant> {
        self.due
    }

    /// True once, when the time has come.
    pub fn fire(&mut self, now: Instant) -> bool {
        let ready = self.due.is_some_and(|due| now >= due);
        if ready {
            self.due = None;
        }
        ready
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn output(id: AudioObjectID, rate: f64) -> Output {
        Output { id, uid: format!("dev-{id}"), rate: Some(rate) }
    }

    #[test]
    fn decisions() {
        let now = Instant::now();
        let later = now + Duration::from_secs(5);
        let speakers = output(1, 48_000.0);
        let speakers_96k = output(1, 96_000.0);
        let usb = output(2, 48_000.0);
        let failed_speakers = Slot::Failed { output: speakers.clone(), count: 1, retry_at: later };

        // Name, default output, its profile on, engine slot, time, expected action.
        type Case<'a> = (&'a str, Option<&'a Output>, bool, Slot, Instant, Action);
        #[rustfmt::skip]
        let cases: Vec<Case> = vec![
            ("no output, idle",              None,            true,  Slot::Idle,                          now,   Action::Keep),
            ("no output, running",           None,            true,  Slot::Running(speakers.clone()),     now,   Action::Stop),
            ("unknown or off device, idle",  Some(&speakers), false, Slot::Idle,                          now,   Action::Keep),
            ("off device, running",          Some(&speakers), false, Slot::Running(speakers.clone()),     now,   Action::Stop),
            ("off device, failed",           Some(&speakers), false, failed_speakers.clone(),             now,   Action::Stop),
            ("on device, idle",              Some(&speakers), true,  Slot::Idle,                          now,   Action::Start),
            ("on, running here",             Some(&speakers), true,  Slot::Running(speakers.clone()),     now,   Action::Push),
            ("on, running elsewhere",        Some(&usb),      true,  Slot::Running(speakers.clone()),     now,   Action::Start),
            ("on, rate changed",             Some(&speakers_96k), true, Slot::Running(speakers.clone()),  now,   Action::Start),
            ("on, starting here",            Some(&speakers), true,  Slot::Starting(speakers.clone()),    now,   Action::Keep),
            ("on, starting elsewhere",       Some(&usb),      true,  Slot::Starting(speakers.clone()),    now,   Action::Start),
            ("on, unsupported here",         Some(&speakers), true,  Slot::Unsupported(speakers.clone()), now,   Action::Keep),
            ("on, unsupported elsewhere",    Some(&usb),      true,  Slot::Unsupported(speakers.clone()), now,   Action::Start),
            ("on, failed, before retry",     Some(&speakers), true,  failed_speakers.clone(),             now,   Action::WaitUntil(later)),
            ("on, failed, retry due",        Some(&speakers), true,  failed_speakers.clone(),             later, Action::Start),
            ("on, failed elsewhere",         Some(&usb),      true,  failed_speakers.clone(),             now,   Action::Start),
        ];
        for (name, output, enabled, slot, at, expected) in cases {
            assert_eq!(decide(output, enabled, &slot, at), expected, "{name}");
        }
    }

    #[test]
    fn retries_back_off_up_to_a_minute() {
        let now = Instant::now();
        let speakers = output(1, 48_000.0);
        let mut slot = Slot::Idle;
        let mut delays = Vec::new();
        for _ in 0..9 {
            slot = failed(&slot, speakers.clone(), now);
            let Slot::Failed { retry_at, .. } = slot else { unreachable!() };
            delays.push((retry_at - now).as_secs());
        }
        assert_eq!(delays, [1, 2, 4, 8, 16, 32, 60, 60, 60]);
        // A failure on another output starts counting again.
        let Slot::Failed { count, .. } = failed(&slot, output(2, 48_000.0), now) else { unreachable!() };
        assert_eq!(count, 1);
    }

    #[test]
    fn a_burst_of_events_fires_once_after_the_last() {
        let start = Instant::now();
        let ms = |n| start + Duration::from_millis(n);
        let mut debounce = Debounce::new(Duration::from_millis(150));
        assert!(!debounce.fire(start));
        for t in [0, 40, 90, 120] {
            debounce.poke(ms(t));
            assert!(!debounce.fire(ms(t)));
        }
        assert_eq!(debounce.due(), Some(ms(270)));
        assert!(!debounce.fire(ms(269)));
        assert!(debounce.fire(ms(270)));
        assert!(!debounce.fire(ms(400)), "fires only once");
    }
}

//! `eqbar-cli`: EQ Bar's command-line front end, for checks and for running without the app.

use eqcore::core::autoeq;
use eqcore::core::model::{DeviceProfile, EngineStatus, Snapshot};
use eqcore::core::status;
use eqcore::ffi::Core;
use std::io::BufRead;
use std::sync::Arc;
use std::sync::mpsc;

const USAGE: &str = "\
Usage: eqbar-cli <option>

Options:
  --headless [--watch]  Run EQ Bar without the app until Ctrl-C or `quit`. --watch logs
                        every device event and reconcile decision. Type `help` while it
                        runs for commands.
  --status              Print the output device and its format, then exit; status 1 means
                        EQ could not run on it as things are
  --version             Print the version
  --help                Print this message
";

const COMMANDS: &str = "\
Commands (they apply to the current output device):
  list              Every device EQ Bar knows, * marks the current one
  status            What the engine is doing
  on | off          Turn EQ on or off for the current device
  import <path>     Replace its bands and preamp with an AutoEq ParametricEQ.txt
  limiter on|off    Turn the clip protection limiter on or off
  retry             Try a failed output again now
  quit              Stop, restoring normal audio
";

fn exit_with(result: Result<(), String>) {
    if let Err(error) = result {
        eprintln!("error: {error}");
        std::process::exit(1);
    }
}

fn describe(status: &EngineStatus) -> String {
    match status {
        EngineStatus::Off => "off".into(),
        EngineStatus::Running => "running".into(),
        EngineStatus::Unsupported { reason } => format!("unsupported: {reason}"),
        EngineStatus::NoAudioYet => {
            "no audio yet: allow System Audio Recording for this terminal app if nothing plays".into()
        }
        EngineStatus::Failed { message } => format!("failed: {message}"),
    }
}

fn list(snapshot: &Snapshot) {
    for device in &snapshot.devices {
        let current = if snapshot.active_uid.as_ref() == Some(&device.uid) { "*" } else { " " };
        let state = match (device.enabled, device.configured) {
            (true, _) => "EQ on",
            (false, true) => "off",
            (false, false) => "not set up",
        };
        let link = if device.connected { format!("{} Hz", device.sample_rate) } else { "disconnected".into() };
        println!("{current} {}  [{}]  {}, {link}, {state}", device.name, device.uid, device.transport);
    }
    if let Some(notice) = &snapshot.notice {
        println!("notice: {notice}");
    }
}

/// Runs one typed command. Returns false to quit.
fn run_command(core: &Core, line: &str) -> bool {
    let mut words = line.split_whitespace();
    let command = words.next().unwrap_or_default();
    let rest = line.trim_start().get(command.len()..).unwrap_or_default().trim();
    let snapshot = core.snapshot();
    let active = snapshot.active_uid.clone();
    let with_active = |f: &dyn Fn(String)| match &active {
        Some(uid) => f(uid.clone()),
        None => println!("there is no output device"),
    };
    match command {
        "" => {}
        "help" => print!("{COMMANDS}"),
        "list" => list(&snapshot),
        "status" => println!("status: {}", describe(&snapshot.status)),
        "on" | "off" => with_active(&|uid| core.set_enabled(uid, command == "on")),
        "import" if !rest.is_empty() => with_active(&|uid| match autoeq::read(std::path::Path::new(rest)) {
            Ok(imported) => {
                let enabled = core.profile(uid.clone()).is_some_and(|p| p.enabled);
                let profile = DeviceProfile { enabled, ..imported.profile };
                println!(
                    "imported {} bands, preamp {} dB{}{}",
                    profile.bands.len(),
                    profile.preamp_db,
                    if imported.skipped > 0 { format!(", skipped {}", imported.skipped) } else { String::new() },
                    if enabled { "" } else { " (EQ is off for this device: type `on`)" },
                );
                core.set_profile(uid, profile);
            }
            Err(error) => println!("couldn't import: {error}"),
        }),
        "limiter" if matches!(rest, "on" | "off") => core.set_limiter(rest == "on"),
        "retry" => core.retry(),
        "quit" | "exit" => return false,
        _ => println!("unknown command; type `help`"),
    }
    true
}

fn headless(watch: bool) -> Result<(), String> {
    let log = watch.then(|| Box::new(|line: &str| println!("[watch] {line}")) as Box<dyn Fn(&str) + Send>);
    // Without --watch, a short line whenever the status changes.
    let on_change = Box::new(move |snapshot: Snapshot| {
        if !watch {
            println!("status: {}", describe(&snapshot.status));
        }
    });
    let core: Arc<Core> = Core::start_with(on_change, log).map_err(|e| e.to_string())?;
    println!("EQ Bar is running. Type `help` for commands, `quit` or Ctrl-C to stop.");

    let (done, finished) = mpsc::channel::<()>();
    let on_interrupt = done.clone();
    ctrlc::set_handler(move || _ = on_interrupt.send(())).map_err(|e| e.to_string())?;
    let typed = core.clone();
    std::thread::spawn(move || {
        for line in std::io::stdin().lock().lines() {
            let Ok(line) = line else { break };
            if !run_command(&typed, &line) {
                _ = done.send(());
                return;
            }
        }
        // Input closed (not a terminal): keep running until Ctrl-C.
    });
    _ = finished.recv();
    core.shutdown();
    Ok(())
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(String::as_str) {
        Some("--version" | "-V") => println!("eqbar-cli {}", env!("CARGO_PKG_VERSION")),
        Some("--status") => exit_with(status::print()),
        Some("--headless") => exit_with(headless(args.get(2).is_some_and(|a| a == "--watch"))),
        Some("--help" | "-h") | None => print!("{USAGE}"),
        Some(other) => {
            eprint!("unknown option {other}\n\n{USAGE}");
            std::process::exit(2);
        }
    }
}

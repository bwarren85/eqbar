//! `eqbar-cli`: EQ Bar's command-line front end, for checks and for running without the app.

use eqcore::core::status;

const USAGE: &str = "\
Usage: eqbar-cli <option>

Options:
  --status     Print the output device and its format, then exit; status 1 means EQ could
               not run on it as things are
  --version    Print the version
  --help       Print this message
";

fn exit_with(result: Result<(), String>) {
    if let Err(error) = result {
        eprintln!("error: {error}");
        std::process::exit(1);
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(String::as_str) {
        Some("--version" | "-V") => println!("eqbar-cli {}", env!("CARGO_PKG_VERSION")),
        Some("--status") => exit_with(status::print()),
        Some("--help" | "-h") | None => print!("{USAGE}"),
        Some(other) => {
            eprint!("unknown option {other}\n\n{USAGE}");
            std::process::exit(2);
        }
    }
}

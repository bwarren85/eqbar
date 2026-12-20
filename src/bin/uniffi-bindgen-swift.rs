//! Generates the Swift bindings for libeqcore.a. Run by scripts/build-core.sh.

fn main() {
    uniffi::uniffi_bindgen_swift()
}

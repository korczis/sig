//! The fixture's core.
//! port: App.Worker

pub mod fmt;

pub fn init(state: &str) -> String {
    fmt::format(state)
}

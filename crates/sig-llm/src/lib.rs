//! SIG's LLM access, ported from the Elixir `Sig.LLM.*` modules and the circuit breakers
//! (ADR-0005). Pure: no I/O, no clock, no randomness, no key. The same requests give the same
//! answers natively, in wasm32 and in a test; the host (`sig llm` in sig-cli) sends the
//! requests and reads keys from the environment at run time.
//!
//! * [`spec`]: backends as data (`share/llm/backends/<name>.yaml`).
//! * [`model`]: the provider-neutral context, configuration, response and health.
//! * [`request`] / [`response`]: a prompt to an HTTP request, an answer to a response or an
//!   error, through a backend's spec.
//! * [`http`]: the request value and the transport seam; the key stays a reference.
//! * [`error`]: errors by code, and the classifier (`classify_llm_error`).
//! * [`breaker`]: circuit breakers as a state machine.
//! * [`retry`]: retry policies as data.
//! * [`cost`]: usage cost and estimates.
//! * [`testing`]: the test backend, answering in-core.
//! * [`client`]: the client every caller goes through.
//! * [`task`]: a call with a deadline (native).
//! * [`ops`]: the `llm.*` JSON operations sig-core's `eval` routes here.

pub mod breaker;
pub mod client;
pub mod cost;
pub mod error;
pub mod http;
pub mod model;
pub mod ops;
pub mod path;
pub mod request;
pub mod response;
pub mod retry;
pub mod spec;
pub mod task;
pub mod testing;

pub use error::Error;

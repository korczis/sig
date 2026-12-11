//! SIG's agents, ported from the Elixir `Sig.Agents.*`, `Sig.Traits.Engine` and `Sig.Chat`
//! modules (ADR-0003, ADR-0005, ADR-0023).
//!
//! Pure: no I/O, no clock, no randomness. The caller gives the time and the ids; the LLM is
//! reached through [`sig_llm`]'s host trait; tasks live on [`sig_blackboard`].
//!
//! * [`traits`]: the trait catalogue (data) and an agent's trait profile.
//! * [`registry`]: agents composed of capabilities and traits; templates (data).
//! * [`engine`]: the coordination engine: requirements, agent selection, plans by strategy,
//!   announcements, conflicts.
//! * [`lifecycle`]: a coordination's tasks on the Blackboard, claimed, completed or failed.
//! * [`chat`]: channels, messages, direct messages, presence, the LLM in its channels.
//! * [`ops`]: everything behind one JSON request (`agents.*`), for sig-core's `eval`.

pub mod chat;
pub mod engine;
pub mod lifecycle;
pub mod ops;
pub mod osint_agents;
pub mod prompts;
pub mod registry;
pub mod society;
pub mod traits;

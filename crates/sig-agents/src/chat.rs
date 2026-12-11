//! The chat: channels, messages, direct messages, agent presence, and the LLM that answers
//! in its channels (through [`sig_llm`]). Pure: the caller gives the time and the ids and
//! keeps the [`Chat`] value; the LLM call goes through the caller's [`sig_llm::client::Host`].
//! A process tied to an agent's presence is a session id here: when the session ends, the
//! agent it holds goes offline.
//!
//! The vocabulary (default channels, which backend answers in which channel, the prompts) is
//! data: `share/agents/chat.yaml`.
//!
//! port: Sig.Chat, Sig.Chat.Server

use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use sig_llm::breaker::Breakers;
use sig_llm::client::{Client, Host};
use sig_llm::model::Context;
use sig_llm::testing::Options as TestOptions;
use std::collections::{BTreeMap, BTreeSet};

pub const SPEC: &str = include_str!("../../../share/agents/chat.yaml");

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct LlmRequest {
    pub max_tokens: u64,
    pub temperature: f64,
    pub timeout_ms: u64,
    /// The model to ask for; the backend's configured model when absent.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Spec {
    pub schema: String,
    pub default_channels: Vec<String>,
    pub llm_channels: BTreeMap<String, String>,
    pub assistant_suffix: String,
    pub history_messages: usize,
    pub history_in_prompt: usize,
    pub llm_request: LlmRequest,
    pub channel_prompt: String,
    pub dm_prompt: String,
}

impl Spec {
    pub fn from_yaml(text: &str) -> Result<Spec, String> {
        let s: Spec = serde_yaml::from_str(text).map_err(|e| e.to_string())?;
        if s.schema != "sig.agents.chat/v1" {
            return Err(format!("unknown chat schema {}", s.schema));
        }
        Ok(s)
    }

    pub fn builtin() -> Spec {
        Spec::from_yaml(SPEC).expect("share/agents/chat.yaml is valid")
    }

    /// `get_channel_llm_backend/1`.
    pub fn channel_backend(&self, channel: &str) -> Option<&str> {
        self.llm_channels.get(channel).map(String::as_str)
    }
}

/// `send_message/4`'s options.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct SendOpts {
    #[serde(default, rename = "type")]
    pub kind: Option<String>,
    #[serde(default)]
    pub llm_backend: Option<String>,
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub processing_time: Option<u64>,
    #[serde(default)]
    pub tokens_used: Option<u64>,
    #[serde(default)]
    pub recipient: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Message {
    pub id: String,
    pub sender: String,
    pub content: String,
    pub channel: String,
    /// Unix milliseconds.
    pub timestamp: i64,
    #[serde(rename = "type")]
    pub kind: String,
    pub llm_backend: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub recipient: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub metadata: Option<Value>,
}

/// `determine_message_type/2`.
pub fn message_type(content: &str, opts: &SendOpts) -> String {
    if let Some(k) = &opts.kind {
        k.clone()
    } else if opts.llm_backend.is_some() {
        "llm_response".into()
    } else if content.starts_with('/') {
        "command".into()
    } else if content.contains('@') {
        "mention".into()
    } else {
        "message".into()
    }
}

/// `process_message/4`: the message a send publishes.
pub fn process_message(
    id: &str,
    sender: &str,
    content: &str,
    channel: &str,
    opts: &SendOpts,
    now: i64,
) -> Message {
    Message {
        id: id.into(),
        sender: sender.into(),
        content: content.into(),
        channel: channel.into(),
        timestamp: now,
        kind: message_type(content, opts),
        llm_backend: opts.llm_backend.clone(),
        recipient: opts.recipient.clone(),
        metadata: opts.llm_backend.as_ref().map(|b| {
            json!({"backend": b, "model": opts.model, "processing_time": opts.processing_time,
                   "tokens_used": opts.tokens_used})
        }),
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Presence {
    pub status: String,
    pub meta: Map<String, Value>,
    pub last_seen: i64,
}

/// A presence change, as the chat broadcasts it (`{:agent_status, name, status}`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct StatusEvent {
    pub name: String,
    pub status: String,
}

/// The chat's state.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct Chat {
    /// Channel and when it was created.
    pub channels: BTreeMap<String, i64>,
    /// In publication order.
    pub messages: Vec<Message>,
    pub agents: BTreeMap<String, Presence>,
    /// Session and the agent name it holds.
    pub sessions: BTreeMap<String, String>,
    /// Channel and the agents that joined it (`Sig.Chat.Server`).
    pub members: BTreeMap<String, BTreeSet<String>>,
}

/// `create_dm_channel_id/2`: `dm:` and the two names, sorted.
pub fn dm_channel(a: &str, b: &str) -> String {
    let mut v = [a, b];
    v.sort();
    format!("dm:{}:{}", v[0], v[1])
}

pub fn is_dm(channel: &str) -> bool {
    channel.starts_with("dm:")
}

pub fn dm_participants(channel: &str) -> Vec<String> {
    channel
        .trim_start_matches("dm:")
        .split(':')
        .map(String::from)
        .collect()
}

/// `HH:MM` (UTC) of a Unix-millisecond time.
fn hhmm(ms: i64) -> String {
    let mins = ms.div_euclid(60_000).rem_euclid(24 * 60);
    format!("{:02}:{:02}", mins / 60, mins % 60)
}

impl Chat {
    /// The chat with the default channels, created now.
    pub fn new(spec: &Spec, now: i64) -> Chat {
        Chat {
            channels: spec
                .default_channels
                .iter()
                .map(|c| (c.clone(), now))
                .collect(),
            ..Default::default()
        }
    }

    fn publish(&mut self, m: Message) -> Message {
        self.messages.push(m.clone());
        m
    }

    /// `send_message/4`: published; a send alone creates no channel.
    pub fn send_message(
        &mut self,
        id: &str,
        sender: &str,
        content: &str,
        channel: &str,
        opts: &SendOpts,
        now: i64,
    ) -> Message {
        self.publish(process_message(id, sender, content, channel, opts, now))
    }

    /// `send_direct_message/4`.
    pub fn send_direct_message(
        &mut self,
        id: &str,
        sender: &str,
        recipient: &str,
        content: &str,
        now: i64,
    ) -> Message {
        let opts = SendOpts {
            kind: Some("direct_message".into()),
            recipient: Some(recipient.into()),
            ..Default::default()
        };
        self.send_message(
            id,
            sender,
            content,
            &dm_channel(sender, recipient),
            &opts,
            now,
        )
    }

    /// `get_messages/2`: the channel's latest `limit`, oldest first.
    pub fn messages(&self, channel: &str, limit: usize) -> Vec<&Message> {
        let mut m: Vec<&Message> = self
            .messages
            .iter()
            .filter(|m| m.channel == channel)
            .collect();
        m.sort_by_key(|m| m.timestamp);
        let skip = m.len().saturating_sub(limit);
        m.split_off(skip)
    }

    /// `list_channels/0`: sorted.
    pub fn list_channels(&self) -> Vec<&String> {
        self.channels.keys().collect()
    }

    /// `join_channel/2`: creates the channel once; joining again leaves it as it was.
    pub fn join_channel(&mut self, user: &str, channel: &str, now: i64) {
        self.channels.entry(channel.into()).or_insert(now);
        self.members
            .entry(channel.into())
            .or_default()
            .insert(user.into());
    }

    /// `agent_status/3`. With a session, the agent is tied to it: a session moving to a new
    /// name takes the previous name offline.
    pub fn agent_status(
        &mut self,
        name: &str,
        status: &str,
        meta: Map<String, Value>,
        session: Option<&str>,
        now: i64,
    ) -> Vec<StatusEvent> {
        let mut events = vec![self.put_status(name, status, meta, now)];
        if let Some(s) = session {
            match self.sessions.get(s).cloned() {
                Some(prev) if prev == name => {}
                Some(prev) => {
                    events.push(self.put_status(&prev, "offline", Map::new(), now));
                    self.sessions.insert(s.into(), name.into());
                }
                None => {
                    self.sessions.insert(s.into(), name.into());
                }
            }
        }
        events
    }

    /// The tied session ended: the name it holds goes offline.
    pub fn session_ended(&mut self, session: &str, now: i64) -> Vec<StatusEvent> {
        match self.sessions.remove(session) {
            Some(name) => vec![self.put_status(&name, "offline", Map::new(), now)],
            None => vec![],
        }
    }

    fn put_status(
        &mut self,
        name: &str,
        status: &str,
        meta: Map<String, Value>,
        now: i64,
    ) -> StatusEvent {
        self.agents.insert(
            name.into(),
            Presence {
                status: status.into(),
                meta,
                last_seen: now,
            },
        );
        StatusEvent {
            name: name.into(),
            status: status.into(),
        }
    }

    fn agent_rows(&self, only_online: bool) -> Vec<Value> {
        self.agents
            .iter()
            .filter(|(_, p)| !only_online || p.status == "online")
            .map(|(n, p)| json!({"name": n, "status": p.status, "meta": p.meta, "last_seen": p.last_seen}))
            .collect()
    }

    /// `list_agents/0`: sorted by name.
    pub fn list_agents(&self) -> Vec<Value> {
        self.agent_rows(false)
    }

    /// `get_online_agents/0`: sorted by name.
    pub fn online_agents(&self) -> Vec<Value> {
        self.agent_rows(true)
    }

    /// `list_dm_conversations/1`: the user's direct-message channels, latest first.
    pub fn dm_conversations(&self, user: &str) -> Vec<Value> {
        let mut by: BTreeMap<&str, Vec<&Message>> = BTreeMap::new();
        for m in &self.messages {
            if is_dm(&m.channel) && dm_participants(&m.channel).iter().any(|p| p == user) {
                by.entry(&m.channel).or_default().push(m);
            }
        }
        let mut rows: Vec<(i64, Value)> = by
            .into_iter()
            .map(|(channel, msgs)| {
                let latest = msgs.iter().max_by_key(|m| m.timestamp).unwrap();
                let participants = dm_participants(channel);
                let other = participants.iter().find(|p| *p != user).cloned();
                (
                    latest.timestamp,
                    json!({"channel": channel, "participants": participants,
                           "other_participant": other, "latest_message": latest,
                           "message_count": msgs.len(), "unread_count": 0}),
                )
            })
            .collect();
        rows.sort_by(|a, b| b.0.cmp(&a.0));
        rows.into_iter().map(|(_, v)| v).collect()
    }

    /// `should_trigger_llm_response?/3`: the backend that answers this message, if any.
    pub fn answering_backend<'a>(
        &self,
        spec: &'a Spec,
        channel: &str,
        sender: &str,
        opts: &SendOpts,
    ) -> Option<&'a str> {
        spec.channel_backend(channel)
            .filter(|_| !sender.ends_with(&spec.assistant_suffix) && opts.llm_backend.is_none())
    }

    fn history(&self, spec: &Spec, channel: &str) -> String {
        let recent = self.messages(channel, spec.history_messages);
        let skip = recent.len().saturating_sub(spec.history_in_prompt);
        recent[skip..]
            .iter()
            .map(|m| format!("[{}] {}: {}", hhmm(m.timestamp), m.sender, m.content))
            .collect::<Vec<_>>()
            .join("\n")
    }

    /// `format_llm_context/3`.
    pub fn channel_prompt(&self, spec: &Spec, channel: &str, message: &str) -> String {
        spec.channel_prompt
            .replace("{channel}", channel)
            .replace("{history}", &self.history(spec, channel))
            .replace("{message}", message)
    }

    /// `format_dm_llm_context/3`.
    pub fn dm_prompt(&self, spec: &Spec, channel: &str, user: &str, message: &str) -> String {
        spec.dm_prompt
            .replace("{user}", user)
            .replace("{history}", &self.history(spec, channel))
            .replace("{message}", message)
    }

    #[allow(clippy::too_many_arguments)]
    fn llm_call<H: Host>(
        &mut self,
        spec: &Spec,
        client: &Client,
        host: &mut H,
        breakers: &mut Breakers,
        backend: &str,
        channel: &str,
        prompt: String,
        agent_id: String,
        reply: (&str, &str),
        base: SendOpts,
        reply_id: &str,
    ) -> Result<Message, sig_llm::Error> {
        let ctx = Context {
            backend: Some(backend.into()),
            model: spec.llm_request.model.clone(),
            agent_id: Some(agent_id),
            max_tokens: Some(spec.llm_request.max_tokens),
            temperature: Some(spec.llm_request.temperature),
            timeout_ms: Some(spec.llm_request.timeout_ms),
            ..Default::default()
        };
        let started = host.now_ms();
        let sender = format!("{backend}{}", spec.assistant_suffix);
        let result = client.generate(
            host,
            breakers,
            &json!(prompt),
            &ctx,
            &TestOptions::default(),
            None,
        );
        let now = host.now_ms() as i64;
        match result {
            Ok(done) => {
                let opts = SendOpts {
                    llm_backend: Some(backend.into()),
                    model: Some(done.response.metadata.model.clone()),
                    processing_time: Some(host.now_ms().saturating_sub(started)),
                    tokens_used: Some(done.response.metadata.tokens_used),
                    kind: Some(reply.0.into()),
                    ..base
                };
                Ok(self.send_message(
                    reply_id,
                    &sender,
                    &done.response.content,
                    channel,
                    &opts,
                    now,
                ))
            }
            Err(e) => {
                let opts = SendOpts {
                    llm_backend: Some(backend.into()),
                    kind: Some(reply.1.into()),
                    ..base
                };
                let text = format!("Sorry, I encountered an error: {e}");
                self.send_message(reply_id, &sender, &text, channel, &opts, now);
                Err(e)
            }
        }
    }

    /// `chat_with_llm/4`: the user's message is published, then the backend answers it with
    /// the channel's recent history; an error is published as the assistant's apology.
    #[allow(clippy::too_many_arguments)]
    pub fn chat_with_llm<H: Host>(
        &mut self,
        spec: &Spec,
        client: &Client,
        host: &mut H,
        breakers: &mut Breakers,
        ids: (&str, &str),
        user_message: &str,
        channel: &str,
        backend: &str,
        user: &str,
    ) -> Result<Message, sig_llm::Error> {
        let now = host.now_ms() as i64;
        let opts = SendOpts {
            kind: Some("user_message".into()),
            ..Default::default()
        };
        self.send_message(ids.0, user, user_message, channel, &opts, now);
        let prompt = self.channel_prompt(spec, channel, user_message);
        self.llm_call(
            spec,
            client,
            host,
            breakers,
            backend,
            channel,
            prompt,
            format!("chat_{channel}_{backend}"),
            ("llm_response", "error"),
            SendOpts::default(),
            ids.1,
        )
    }

    /// `dm_with_llm/4`: a direct conversation with `<backend>-assistant`.
    #[allow(clippy::too_many_arguments)]
    pub fn dm_with_llm<H: Host>(
        &mut self,
        spec: &Spec,
        client: &Client,
        host: &mut H,
        breakers: &mut Breakers,
        ids: (&str, &str),
        user_message: &str,
        user: &str,
        backend: &str,
    ) -> Result<Message, sig_llm::Error> {
        let now = host.now_ms() as i64;
        let recipient = format!("{backend}{}", spec.assistant_suffix);
        let channel = dm_channel(user, &recipient);
        let base = SendOpts {
            recipient: Some(recipient),
            ..Default::default()
        };
        let opts = SendOpts {
            kind: Some("direct_message".into()),
            ..base.clone()
        };
        self.send_message(ids.0, user, user_message, &channel, &opts, now);
        let prompt = self.dm_prompt(spec, &channel, user, user_message);
        self.llm_call(
            spec,
            client,
            host,
            breakers,
            backend,
            &channel,
            prompt,
            format!("dm_{backend}_{user}"),
            ("direct_message_llm_response", "direct_message_error"),
            base,
            ids.1,
        )
    }
}

/// The agents' channel interface (`Sig.Chat.Server`): joining, sending, leaving, members
/// and history, on a [`Chat`].
pub mod server {
    use super::{Chat, Message, SendOpts};

    pub fn join_channel(chat: &mut Chat, channel: &str, agent: &str, now: i64) -> String {
        chat.join_channel(agent, channel, now);
        format!("joined_{channel}_{agent}")
    }

    pub fn send_message(
        chat: &mut Chat,
        id: &str,
        channel: &str,
        sender: &str,
        text: &str,
        now: i64,
    ) -> String {
        chat.send_message(id, sender, text, channel, &SendOpts::default(), now);
        format!("sent_{channel}_{sender}_{}", text.len())
    }

    pub fn leave_channel(chat: &mut Chat, channel: &str, agent: &str) -> String {
        if let Some(m) = chat.members.get_mut(channel) {
            m.remove(agent);
        }
        format!("left_{channel}_{agent}")
    }

    pub fn channel_members(chat: &Chat, channel: &str) -> Vec<String> {
        chat.members
            .get(channel)
            .map(|m| m.iter().cloned().collect())
            .unwrap_or_default()
    }

    pub fn message_history<'a>(chat: &'a Chat, channel: &str, limit: usize) -> Vec<&'a Message> {
        chat.messages(channel, limit)
    }
}

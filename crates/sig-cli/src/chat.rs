//! `sig chat`: the chat ([`sig_agents::chat`]) on the owner's machine, the port of the
//! Phoenix chat surfaces: the channels with their IRC commands (`SigWeb.ChatLive`), the
//! direct messages with users and AI assistants (`SigWeb.DirectMessageLive`) and the LLM
//! management overview (`SigWeb.LLMManagementLive`). The chat is kept in
//! `$SIG_HOME/chat/chat.json`, written under a lock; an LLM answers through `sig llm`'s
//! host (keys from the environment at the moment of the request, `SIG_LLM_REPLAY` for
//! recorded replies).
//!
//! ```text
//! sig chat channels                          the channels
//! sig chat history [<channel>] [--limit N]   a channel's latest messages (#general, 50)
//! sig chat send <channel> <text> [--as NICK] a message, or an IRC command (/help, /join,
//!                                            /nick, /me, /agents, /clear, /channels); in
//!                                            an LLM channel (#claude, ...) the LLM answers
//! sig chat ask <channel> <text> --backend B [--as NICK]   the LLM answers in any channel
//! sig chat dm [<recipient> [<text>]] [--as NICK]  the conversations, one, or a message; a
//!                                            recipient <backend>-assistant is an LLM
//! sig chat agents                            who is online
//! sig chat backends [--backend B] [--test]   each backend's health, breaker and a test call
//! sig chat repl [--channel C] [--as NICK]    a line-mode session: text in, messages out
//! ```
//!
//! A channel name is matched without its leading `#` and case-insensitively; a new one
//! (`/join`) is letters, digits, `_` and `-`, at most 50. A `repl` session is the presence a
//! LiveView's process was: its nickname is online while it runs and offline when its input
//! ends. Before an LLM is asked, [`crate::llm::guard`] decides whether the request may leave
//! the machine: never without the backend's key in the environment.
//!
//! Dropped with the Phoenix runtime: the styling (colours, avatars), the flash and the
//! push of other sessions' messages (a `repl` prints what arrived when it reads its next
//! line), the auto-refreshing dashboard (`backends` answers once), and the random user
//! name (`--as`, default `owner`).
//!
//! port: SigWeb.ChatLive, SigWeb.DirectMessageLive, SigWeb.LLMManagementLive

use crate::llm::{self, Cli};
use serde_json::{json, Map, Value};
use sig_agents::chat::{self, Chat, Message, SendOpts, Spec};
use sig_llm::client::{Client, ClientConfig, Host};
use sig_llm::model::{Context, Health};
use sig_llm::testing::Options as TestOptions;
use std::collections::{BTreeMap, BTreeSet};
use std::io::{BufRead, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Instant;

const USAGE: &str = "usage: sig chat <channels|history|send|ask|dm|agents|backends|repl> \
[--as NICK] [--backend B] [--limit N] [--channel C] [--test] (see crates/sig-cli/src/chat.rs)";

pub const DEFAULT_CHANNEL: &str = "#general";
pub const MESSAGE_LIMIT: usize = 50;

/// What `/help` lists: usage and description.
pub const COMMANDS: &[(&str, &str)] = &[
    ("/help", "Show this help"),
    (
        "/join <channel>",
        "Join or create a channel, e.g. /join debug",
    ),
    ("/nick <nickname>", "Change your nickname"),
    (
        "/me <action>",
        "Send an action message, e.g. /me waves hello",
    ),
    ("/agents", "List the agents online"),
    ("/clear", "Clear the chat history in this view"),
    ("/channels", "List the channels"),
];

/// The backends the "Ask AI" buttons name (`ask --backend`), and the in-core test backend.
pub const ASK_BACKENDS: &[&str] = &["anthropic", "openai", "ollama", "lm_studio", "test"];

/// The test prompt of the management view's "test" button.
pub const TEST_PROMPT: &str = "Hello! This is a test message. Please respond briefly.";

#[derive(Default)]
struct Args {
    positional: Vec<String>,
    nick: Option<String>,
    backend: Option<String>,
    limit: Option<usize>,
    channel: Option<String>,
    test: bool,
}

fn parse(args: &[String]) -> Result<Args, String> {
    let mut a = Args::default();
    let mut it = args.iter();
    while let Some(arg) = it.next() {
        let mut val = |n: &str| it.next().cloned().ok_or(format!("{n} needs a value"));
        match arg.as_str() {
            "--as" => a.nick = Some(val("--as")?),
            "--backend" => a.backend = Some(val("--backend")?),
            "--channel" => a.channel = Some(val("--channel")?),
            "--limit" => a.limit = Some(val("--limit")?.parse().map_err(|_| "--limit: a number")?),
            "--test" => a.test = true,
            s if s.starts_with("--") => return Err(format!("unknown option {s}\n{USAGE}")),
            _ => a.positional.push(arg.clone()),
        }
    }
    Ok(a)
}

// ---------------------------------------------------------------------------------------
// The store

fn store(home: &Path) -> PathBuf {
    home.join("chat/chat.json")
}

/// The chat as stored, or a new one with the default channels.
pub fn load(home: &Path, spec: &Spec) -> Result<Chat, String> {
    let p = store(home);
    match std::fs::read_to_string(&p) {
        Ok(t) => serde_json::from_str(&t).map_err(|e| format!("{}: {e}", p.display())),
        Err(_) => Ok(Chat::new(spec, crate::agents::now_ms())),
    }
}

fn save(home: &Path, c: &Chat) -> Result<(), String> {
    let p = store(home);
    let tmp = p.with_extension("json.tmp");
    std::fs::write(&tmp, serde_json::to_vec_pretty(c).unwrap()).map_err(|e| e.to_string())?;
    std::fs::rename(&tmp, &p).map_err(|e| e.to_string())
}

/// Change the chat under its lock.
pub fn update<T>(home: &Path, spec: &Spec, f: impl FnOnce(&mut Chat) -> T) -> Result<T, String> {
    let p = store(home);
    std::fs::create_dir_all(p.parent().unwrap()).map_err(|e| e.to_string())?;
    let _lock = crate::bb::Lock::take(&p)?;
    let mut c = load(home, spec)?;
    let out = f(&mut c);
    save(home, &c)?;
    Ok(out)
}

/// A message id: the time and the process in base 36, then the process's counter.
pub fn next_id() -> String {
    static COUNTER: AtomicU64 = AtomicU64::new(0);
    let n = COUNTER.fetch_add(1, Ordering::Relaxed) + 1;
    format!(
        "msg_{}{}_{n}",
        sig_blackboard::base36(crate::agents::now_ms().max(0) as u64),
        sig_blackboard::base36(std::process::id() as u64)
    )
}

// ---------------------------------------------------------------------------------------
// Channel names (`find_channel/2`, `new_channel/1`, `channel_name/1`)

/// `#` and the name in lower case.
pub fn channel_name(name: &str) -> String {
    format!("#{}", name.trim_start_matches('#').to_lowercase())
}

/// The existing channel a name means, with its own spelling.
pub fn find_channel(c: &Chat, name: &str) -> Option<String> {
    let wanted = channel_name(name);
    c.channels
        .keys()
        .find(|k| channel_name(k) == wanted)
        .cloned()
}

/// A name a new channel may have: letters, digits, `_` and `-`, at most 50, first a letter
/// or digit.
pub fn new_channel(name: &str) -> Option<String> {
    let ch = channel_name(name);
    let bare = &ch[1..];
    let ok = !bare.is_empty()
        && bare.chars().count() <= 50
        && bare
            .chars()
            .next()
            .is_some_and(|c| c.is_ascii_lowercase() || c.is_ascii_digit())
        && bare
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_' || c == '-');
    ok.then_some(ch)
}

/// The channel a name opens: an existing one, else its normalised name (not created).
fn open_channel(c: &Chat, name: &str) -> String {
    find_channel(c, name).unwrap_or_else(|| channel_name(name))
}

/// `get_ai_backend_from_name/1`: the backend an assistant's name means.
pub fn assistant_backend(name: &str) -> Option<&'static str> {
    match name.strip_suffix("-assistant")? {
        "anthropic" | "claude" => Some("anthropic"),
        "openai" | "gpt" => Some("openai"),
        "ollama" => Some("ollama"),
        "lm_studio" => Some("lm_studio"),
        "test" => Some("test"),
        _ => None,
    }
}

fn online(c: &Chat) -> Vec<String> {
    c.agents
        .iter()
        .filter(|(_, p)| p.status == "online")
        .map(|(n, _)| n.clone())
        .collect()
}

// ---------------------------------------------------------------------------------------
// The LLM

/// The backends and the client configuration, as `sig llm` reads them.
pub struct Llm {
    pub specs: BTreeMap<String, sig_llm::spec::Spec>,
    pub config: ClientConfig,
}

impl Llm {
    pub fn load(home: &Path, share: &Path) -> Result<Llm, String> {
        Ok(Llm {
            specs: llm::backends(home, share)?,
            config: llm::client_config(home)?,
        })
    }

    pub fn client(&self) -> Client<'_> {
        Client::new(&self.specs, &self.config)
    }
}

/// Who asks, where: a channel (`chat_with_llm/4`) or a direct conversation with
/// `<backend>-assistant` (`dm_with_llm/4`).
pub enum Ask<'a> {
    Channel(&'a str),
    Direct,
}

/// Ask a backend; the question and the answer (or the apology) are posted. The outer error
/// is the host's (the store), the inner one the LLM's, after [`llm::guard`] let it go.
pub fn ask(
    home: &Path,
    share: &Path,
    spec: &Spec,
    to: Ask,
    backend: &str,
    user: &str,
    text: &str,
) -> Result<Result<Message, sig_llm::Error>, String> {
    let l = Llm::load(home, share)?;
    let client = l.client();
    llm::with_host(|host: &mut Cli| {
        if let Err(e) = llm::guard(&client, Some(backend), host) {
            return Ok(Err(e));
        }
        let mut breakers = llm::load_breakers(home);
        let (q, a) = (next_id(), next_id());
        // The call runs on a snapshot, outside the lock; what it posted is appended after.
        let mut snap = load(home, spec)?;
        let known: BTreeSet<String> = snap.messages.iter().map(|m| m.id.clone()).collect();
        let r = match to {
            Ask::Channel(ch) => snap.chat_with_llm(
                spec,
                &client,
                host,
                &mut breakers,
                (&q, &a),
                text,
                ch,
                backend,
                user,
            ),
            Ask::Direct => snap.dm_with_llm(
                spec,
                &client,
                host,
                &mut breakers,
                (&q, &a),
                text,
                user,
                backend,
            ),
        };
        llm::save_breakers(home, &breakers)?;
        let posted: Vec<Message> = snap
            .messages
            .into_iter()
            .filter(|m| !known.contains(&m.id))
            .collect();
        update(home, spec, |c| c.messages.extend(posted))?;
        Ok(r)
    })?
}

/// What a failed LLM call tells its caller: the classification and the error.
pub fn llm_failure(e: &sig_llm::Error) -> Value {
    json!({"error": e, "classified": e.classify()})
}

// ---------------------------------------------------------------------------------------
// A session: one user in one channel, a line at a time (`handle_event("send_message")`)

pub struct Session {
    pub nick: String,
    pub channel: String,
    /// The presence this session holds (`repl`), none for a one-shot `send`.
    pub presence: Option<String>,
}

fn flash(kind: &str, text: impl Into<String>) -> Value {
    json!({"kind": kind, "text": text.into()})
}

impl Session {
    /// One line: an IRC command, or a message (answered by the LLM in an LLM channel).
    pub fn line(
        &mut self,
        home: &Path,
        share: &Path,
        spec: &Spec,
        text: &str,
    ) -> Result<Value, String> {
        let mut out = json!({"channel": self.channel});
        if text.trim().is_empty() {
            out["ignored"] = json!(true);
            return Ok(out);
        }
        if let Some(command) = text.strip_prefix('/') {
            self.command(home, spec, command, &mut out)?;
        } else if let Some(backend) = spec.channel_backend(&self.channel) {
            let backend = backend.to_string();
            self.ask(home, share, spec, &backend, text, &mut out)?;
        } else {
            let now = crate::agents::now_ms();
            let id = next_id();
            let (nick, ch) = (&self.nick, &self.channel);
            let m = update(home, spec, |c| {
                c.send_message(&id, nick, text, ch, &SendOpts::default(), now)
            })?;
            out["posted"] = json!([m]);
        }
        out["channel"] = json!(self.channel);
        out["nick"] = json!(self.nick);
        Ok(out)
    }

    fn ask(
        &mut self,
        home: &Path,
        share: &Path,
        spec: &Spec,
        backend: &str,
        text: &str,
        out: &mut Value,
    ) -> Result<(), String> {
        let r = ask(
            home,
            share,
            spec,
            Ask::Channel(&self.channel),
            backend,
            &self.nick,
            text,
        )?;
        match r {
            Ok(reply) => out["reply"] = json!(reply),
            Err(e) => {
                out["flash"] = flash("error", "The assistant could not answer");
                out["failure"] = llm_failure(&e);
            }
        }
        Ok(())
    }

    fn command(
        &mut self,
        home: &Path,
        spec: &Spec,
        command: &str,
        out: &mut Value,
    ) -> Result<(), String> {
        let words: Vec<&str> = command.split_whitespace().collect();
        let (name, args) = match words.split_first() {
            Some((n, rest)) => (n.to_lowercase(), rest.to_vec()),
            None => (String::new(), vec![]),
        };
        out["command"] = json!(name);
        let now = crate::agents::now_ms();
        match name.as_str() {
            "help" => {
                out["help"] = COMMANDS
                    .iter()
                    .map(|(u, d)| json!({"usage": u, "description": d}))
                    .collect();
            }
            "join" => match args.as_slice() {
                [name] => {
                    let user = self.nick.clone();
                    let joined = update(home, spec, |c| {
                        let ch = find_channel(c, name).or_else(|| new_channel(name))?;
                        c.join_channel(&user, &ch, now);
                        Some(ch)
                    })?;
                    match joined {
                        Some(ch) => {
                            out["flash"] = flash("info", format!("Joined {ch}"));
                            self.channel = ch;
                        }
                        None => {
                            out["flash"] = flash(
                                "error",
                                format!(
                                    "Invalid channel name: {name}. Use letters, digits, _ and - \
                                     (at most 50)."
                                ),
                            )
                        }
                    }
                }
                _ => out["flash"] = flash("error", "Usage: /join <channel>"),
            },
            "nick" => match args.first() {
                Some(new) => self.nick(home, spec, new, now, out)?,
                None => out["flash"] = flash("error", "Usage: /nick <new_nickname>"),
            },
            "me" if args.is_empty() => out["flash"] = flash("error", "Usage: /me <action>"),
            "me" => {
                let action = args.join(" ");
                let id = next_id();
                let opts = SendOpts {
                    kind: Some("action".into()),
                    ..Default::default()
                };
                let (nick, ch) = (&self.nick, &self.channel);
                let m = update(home, spec, |c| {
                    c.send_message(&id, nick, &action, ch, &opts, now)
                })?;
                out["posted"] = json!([m]);
            }
            "agents" => {
                let names = online(&load(home, spec)?);
                out["flash"] = if names.is_empty() {
                    flash("info", "No agents currently online.")
                } else {
                    flash("info", format!("Online Agents: {}", names.join(", ")))
                };
            }
            "clear" => {
                out["cleared"] = json!(true);
                out["flash"] = flash("info", "Chat history cleared locally");
            }
            "channels" => {
                let c = load(home, spec)?;
                let names: Vec<&String> = c.list_channels();
                let names: Vec<&str> = names.iter().map(|s| s.as_str()).collect();
                out["flash"] = flash("info", format!("Available Channels: {}", names.join(", ")));
            }
            unknown => {
                out["flash"] = flash(
                    "error",
                    format!("Unknown command: /{unknown}. Type /help for available commands."),
                )
            }
        }
        Ok(())
    }

    /// `change_nick/2`: refused when another online agent has the name; the session's
    /// presence moves to the new name and the channel is told.
    fn nick(
        &mut self,
        home: &Path,
        spec: &Spec,
        new: &str,
        now: i64,
        out: &mut Value,
    ) -> Result<(), String> {
        let old = self.nick.clone();
        let id = next_id();
        let (ch, presence) = (self.channel.clone(), self.presence.clone());
        let changed = update(home, spec, |c| {
            if new != old && online(c).iter().any(|n| n == new) {
                return false;
            }
            c.agent_status(new, "online", Map::new(), presence.as_deref(), now);
            let opts = SendOpts {
                kind: Some("system".into()),
                ..Default::default()
            };
            let text = format!("{old} is now known as {new}");
            c.send_message(&id, "system", &text, &ch, &opts, now);
            true
        })?;
        if changed {
            self.nick = new.to_string();
            out["flash"] = flash("info", format!("Nickname changed to {new}"));
        } else {
            out["flash"] = flash("error", format!("Nickname {new} is already in use"));
        }
        Ok(())
    }
}

// ---------------------------------------------------------------------------------------
// The LLM management overview (`SigWeb.LLMManagementLive`)

/// Each backend (or one): its health (asked only when the request may leave the machine),
/// the time the check took, its breaker, and with `test` the answer to the test prompt.
pub fn backends(
    home: &Path,
    share: &Path,
    only: Option<&str>,
    test: bool,
) -> Result<Value, String> {
    let l = Llm::load(home, share)?;
    if let Some(b) = only {
        if !l.specs.contains_key(b) {
            return Ok(
                json!({"outcome": "failed", "error": {"code": "unknown_backend", "detail": b}}),
            );
        }
    }
    let client = l.client();
    let mut breakers = llm::load_breakers(home);
    let mut rows = vec![];
    llm::with_host(|host: &mut Cli| -> Result<(), String> {
        for (name, spec) in &l.specs {
            if only.is_some_and(|b| b != name) {
                continue;
            }
            let started = Instant::now();
            let health = match llm::guard(&client, Some(name), host) {
                Err(e) => Health::Error { reason: e.code },
                Ok(()) => client
                    .health_check(host, Some(name))
                    .unwrap_or_else(|e| Health::Error { reason: e.code }),
            };
            let ms = started.elapsed().as_millis() as u64;
            let breaker = client.circuit_breaker_state(&mut breakers, Some(name), host.now_ms());
            let mut row = json!({"name": name, "title": spec.title, "kind": spec.kind,
                "key_env": spec.auth.as_ref().map(|a| a.env.clone()),
                "key_present": spec.auth.as_ref().map(|a| host.key(&a.env).is_some_and(|k| !k.is_empty())),
                "health": health, "response_time_ms": ms, "circuit_breaker": breaker});
            if test {
                row["test"] = run_test(&client, host, &mut breakers, name);
            }
            rows.push(row);
        }
        Ok(())
    })??;
    llm::save_breakers(home, &breakers)?;
    Ok(json!({"backends": rows, "default_backend": l.config.default_backend}))
}

/// `run_backend_test/2`: the test prompt with at most 50 tokens.
fn run_test(
    client: &Client,
    host: &mut Cli,
    breakers: &mut sig_llm::breaker::Breakers,
    backend: &str,
) -> Value {
    let started = Instant::now();
    let ctx = Context {
        backend: Some(backend.into()),
        max_tokens: Some(50),
        ..Default::default()
    };
    let r = llm::guard(client, Some(backend), host).and_then(|()| {
        client.generate(
            host,
            breakers,
            &json!(TEST_PROMPT),
            &ctx,
            &TestOptions::default(),
            None,
        )
    });
    let ms = started.elapsed().as_millis() as u64;
    match r {
        Ok(done) => json!({"status": "success", "response": done.response.content,
            "duration_ms": ms, "tokens_used": done.response.metadata.tokens_used,
            "model": done.response.metadata.model}),
        Err(e) => json!({"status": "error", "error": e, "duration_ms": ms}),
    }
}

// ---------------------------------------------------------------------------------------
// The commands

fn text_arg(a: &Args, i: usize, what: &str) -> Result<String, String> {
    a.positional
        .get(i)
        .cloned()
        .ok_or(format!("{what} needed\n{USAGE}"))
}

pub fn main(home: &Path, share: &Path, args: &[String]) -> Result<Option<Value>, String> {
    let a = parse(args)?;
    let cmd = a.positional.first().map(String::as_str).ok_or(USAGE)?;
    let spec = Spec::builtin();
    let nick = a.nick.clone().unwrap_or_else(|| "owner".into());
    let limit = a.limit.unwrap_or(MESSAGE_LIMIT);
    let answer = match cmd {
        "channels" => {
            let c = load(home, &spec)?;
            json!({"channels": c.list_channels(), "default": DEFAULT_CHANNEL,
                   "llm_channels": spec.llm_channels})
        }
        "history" => {
            let c = load(home, &spec)?;
            let name = a.positional.get(1).map_or(DEFAULT_CHANNEL, String::as_str);
            let ch = open_channel(&c, name);
            json!({"channel": ch, "messages": c.messages(&ch, limit)})
        }
        "send" => {
            let name = text_arg(&a, 1, "a channel")?;
            let text = text_arg(&a, 2, "a message")?;
            let channel = open_channel(&load(home, &spec)?, &name);
            let mut s = Session {
                nick,
                channel,
                presence: None,
            };
            s.line(home, share, &spec, &text)?
        }
        "ask" => {
            let name = text_arg(&a, 1, "a channel")?;
            let text = text_arg(&a, 2, "a message")?;
            let backend = a
                .backend
                .clone()
                .ok_or(format!("--backend needed\n{USAGE}"))?;
            if !ASK_BACKENDS.contains(&backend.as_str()) {
                return Err(format!(
                    "unknown backend {backend}; one of {}",
                    ASK_BACKENDS.join(", ")
                ));
            }
            let channel = open_channel(&load(home, &spec)?, &name);
            match ask(
                home,
                share,
                &spec,
                Ask::Channel(&channel),
                &backend,
                &nick,
                &text,
            )? {
                Ok(reply) => json!({"channel": channel, "reply": reply}),
                Err(e) => {
                    let mut v = llm_failure(&e);
                    v["outcome"] = json!("failed");
                    v["channel"] = json!(channel);
                    v
                }
            }
        }
        "dm" => dm(home, share, &spec, &a, &nick, limit)?,
        "agents" => {
            let c = load(home, &spec)?;
            json!({"agents": c.list_agents(), "online": online(&c)})
        }
        "backends" => backends(home, share, a.backend.as_deref(), a.test)?,
        "repl" => {
            let stdin = std::io::stdin();
            let name = a.channel.as_deref().unwrap_or(DEFAULT_CHANNEL);
            repl(
                home,
                share,
                &nick,
                name,
                stdin.lock(),
                std::io::stdout().lock(),
            )?;
            return Ok(None);
        }
        _ => return Err(USAGE.into()),
    };
    Ok(Some(answer))
}

/// `SigWeb.DirectMessageLive`: the list, one conversation, or a message in it.
fn dm(
    home: &Path,
    share: &Path,
    spec: &Spec,
    a: &Args,
    user: &str,
    limit: usize,
) -> Result<Value, String> {
    let Some(recipient) = a.positional.get(1) else {
        let c = load(home, spec)?;
        return Ok(json!({"user": user, "conversations": c.dm_conversations(user)}));
    };
    let channel = chat::dm_channel(user, recipient);
    let backend = assistant_backend(recipient);
    if recipient.ends_with(&spec.assistant_suffix) && backend.is_none() {
        return Err(format!(
            "unknown assistant {recipient}; one of anthropic-, claude-, openai-, gpt-, ollama-, \
             lm_studio-, test-assistant"
        ));
    }
    let Some(text) = a.positional.get(2) else {
        let c = load(home, spec)?;
        return Ok(
            json!({"channel": channel, "recipient": recipient, "backend": backend,
                         "messages": c.messages(&channel, limit)}),
        );
    };
    match backend {
        Some(b) => {
            // `dm_with_llm/4` talks to `<backend>-assistant`: `claude-assistant` is anthropic's
            let channel = chat::dm_channel(user, &format!("{b}{}", spec.assistant_suffix));
            Ok(match ask(home, share, spec, Ask::Direct, b, user, text)? {
                Ok(reply) => json!({"channel": channel, "backend": b, "reply": reply}),
                Err(e) => {
                    let mut v = llm_failure(&e);
                    v["outcome"] = json!("failed");
                    v["channel"] = json!(channel);
                    v
                }
            })
        }
        None => {
            let id = next_id();
            let now = crate::agents::now_ms();
            let m = update(home, spec, |c| {
                c.send_direct_message(&id, user, recipient, text, now)
            })?;
            Ok(json!({"channel": channel, "posted": [m]}))
        }
    }
}

/// One message as a line of text.
pub fn render(m: &Message) -> String {
    let at = {
        let mins = m.timestamp.div_euclid(60_000).rem_euclid(24 * 60);
        format!("{:02}:{:02}", mins / 60, mins % 60)
    };
    match m.kind.as_str() {
        "action" => format!("[{at}] * {} {}", m.sender, m.content),
        "system" => format!("[{at}] -- {}", m.content),
        _ => format!("[{at}] <{}> {}", m.sender, m.content),
    }
}

/// A line-mode session: the channel's history, then per input line its outcome and every
/// message that arrived in the channel since. The session's nickname is online while it
/// runs.
pub fn repl(
    home: &Path,
    share: &Path,
    nick: &str,
    channel: &str,
    input: impl BufRead,
    mut out: impl Write,
) -> Result<(), String> {
    let spec = Spec::builtin();
    let presence = format!("session-{}", std::process::id());
    let now = crate::agents::now_ms();
    let channel = open_channel(&load(home, &spec)?, channel);
    update(home, &spec, |c| {
        c.agent_status(nick, "online", Map::new(), Some(&presence), now)
    })?;
    let mut s = Session {
        nick: nick.into(),
        channel,
        presence: Some(presence.clone()),
    };
    let io = |e: std::io::Error| e.to_string();
    let mut seen = show(home, &spec, &s.channel, None, &mut out)?;
    writeln!(
        out,
        "-- {} in {} (/help lists the commands)",
        s.nick, s.channel
    )
    .map_err(io)?;
    let result = (|| -> Result<(), String> {
        for line in input.lines() {
            let line = line.map_err(io)?;
            let before = s.channel.clone();
            let v = s.line(home, share, &spec, &line)?;
            if let Some(help) = v["help"].as_array() {
                for h in help {
                    writeln!(
                        out,
                        "  {:<18} {}",
                        h["usage"].as_str().unwrap_or_default(),
                        h["description"].as_str().unwrap_or_default()
                    )
                    .map_err(io)?;
                }
            }
            if let Some(f) = v.get("flash") {
                writeln!(
                    out,
                    "-- {}: {}",
                    f["kind"].as_str().unwrap_or_default(),
                    f["text"].as_str().unwrap_or_default()
                )
                .map_err(io)?;
            }
            if let Some(f) = v.get("failure") {
                writeln!(
                    out,
                    "-- error: {}",
                    f["error"]["code"].as_str().unwrap_or_default()
                )
                .map_err(io)?;
            }
            if v["cleared"] == json!(true) {
                seen = load(home, &spec)?.messages.len();
            }
            seen = if s.channel != before {
                show(home, &spec, &s.channel, None, &mut out)?
            } else {
                show(home, &spec, &s.channel, Some(seen), &mut out)?
            };
        }
        Ok(())
    })();
    update(home, &spec, |c| {
        c.session_ended(&presence, crate::agents::now_ms())
    })?;
    writeln!(out, "-- {} left", s.nick).map_err(io)?;
    result
}

/// Print the channel's messages after `seen` (or its latest [`MESSAGE_LIMIT`]); answers how
/// many messages the chat holds.
fn show(
    home: &Path,
    spec: &Spec,
    channel: &str,
    seen: Option<usize>,
    out: &mut impl Write,
) -> Result<usize, String> {
    let c = load(home, spec)?;
    let lines: Vec<&Message> = match seen {
        None => c.messages(channel, MESSAGE_LIMIT),
        Some(n) => c
            .messages
            .iter()
            .skip(n)
            .filter(|m| m.channel == channel)
            .collect(),
    };
    for m in lines {
        writeln!(out, "{}", render(m)).map_err(|e| e.to_string())?;
    }
    Ok(c.messages.len())
}

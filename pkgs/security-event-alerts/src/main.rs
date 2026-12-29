mod audit;
mod journal;

use std::collections::HashMap;
use std::env;
use std::io;
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::UnixDatagram;
use std::path::Path;
use std::process::Command;
use std::sync::mpsc::{self, SyncSender, TrySendError};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const INPUT: &str = "/run/security-event-alerts/input.sock";
const WINDOW: Duration = Duration::from_secs(30);
const MAX_KEYS: usize = 1024;
const QUEUE_SIZE: usize = 128;

#[derive(Clone, Debug)]
pub struct Alert {
    pub category: &'static str,
    pub target: String,
    pub actor: Option<String>,
    pub severity: &'static str,
}

fn clean(s: &str) -> String {
    s.chars().take(160).map(|c| {
        if c.is_ascii_alphanumeric() || " /._-@:".contains(c) { c } else { '?' }
    }).collect()
}

fn emit(socket: &UnixDatagram, alert: Alert) {
    let msg = format!("{}\t{}\t{}\t{}", clean(alert.category), clean(alert.severity), clean(&alert.target), clean(alert.actor.as_deref().unwrap_or("")));
    if let Err(e) = socket.send_to(msg.as_bytes(), INPUT) {
        eprintln!("security alert input dropped: {e}");
    }
}

fn sender() -> io::Result<UnixDatagram> {
    let socket = UnixDatagram::unbound()?;
    socket.set_nonblocking(true)?;
    Ok(socket)
}

#[derive(Debug)]
struct Message { category: String, severity: String, target: String, actor: String, timestamp: u64, repeats: u64 }

fn parse(bytes: &[u8]) -> Option<Message> {
    let text = std::str::from_utf8(bytes).ok()?;
    let mut fields = text.split('\t');
    let category = clean(fields.next()?);
    let severity = clean(fields.next()?);
    let target = clean(fields.next()?);
    let actor = clean(fields.next()?);
    if fields.next().is_some() || category.is_empty() || target.is_empty() || !matches!(severity.as_str(), "warning" | "critical" | "info") { return None; }
    let timestamp = SystemTime::now().duration_since(UNIX_EPOCH).ok()?.as_secs();
    Some(Message { category, severity, target, actor, timestamp, repeats: 0 })
}

fn format_message(m: &Message) -> String {
    let actor = if m.actor.is_empty() { String::new() } else { format!("; actor {}", m.actor) };
    let repeats = if m.repeats == 0 { String::new() } else { format!("; {} additional events", m.repeats) };
    format!("{}: {}{}{}; time {} UTC", m.category, m.target, actor, repeats, m.timestamp)
}

fn enqueue(tx: &SyncSender<Message>, msg: Message) {
    match tx.try_send(msg) {
        Ok(()) => (),
        Err(TrySendError::Full(_)) => eprintln!("security alert delivery queue full; alert dropped"),
        Err(TrySendError::Disconnected(_)) => eprintln!("security alert delivery worker stopped; alert dropped"),
    }
}

fn deliver(rx: mpsc::Receiver<Message>, uid: &str, timeout: &str, helper: &str) {
    let desktop = format!("/run/user/{uid}/security-event-alerts.sock");
    let socket = match sender() { Ok(s) => s, Err(e) => { eprintln!("desktop notification socket: {e}"); return; } };
    for msg in rx {
        let (desktop_result, push_result) = deliver_one(&socket, &desktop, timeout, helper, &msg);
        if let Err(e) = desktop_result { eprintln!("desktop notification unavailable: {e}"); }
        match push_result {
            Ok(status) if status.success() => (),
            Ok(status) => eprintln!("security push notification failed: {status}"),
            Err(e) => eprintln!("security push notification failed: {e}"),
        }
    }
}

fn deliver_one(socket: &UnixDatagram, desktop: &str, timeout: &str, helper: &str, msg: &Message) -> (io::Result<usize>, io::Result<std::process::ExitStatus>) {
    let body = format_message(msg);
    let desktop_result = socket.send_to(body.as_bytes(), desktop);
    let push_result = Command::new(timeout).args(["10s", helper, "security", &msg.severity, &body])
        .env("SYSTEM_NOTIFY_FAIL_ON_ERROR", "1").status();
    (desktop_result, push_result)
}

struct Seen { first: Instant, message: Message, repeats: u64 }

fn flush_expired(seen: &mut HashMap<(String, String, String), Seen>, tx: &SyncSender<Message>, now: Instant) {
    seen.retain(|_, entry| {
        if now.duration_since(entry.first) < WINDOW { return true; }
        if entry.repeats != 0 {
            let mut summary = Message { category: entry.message.category.clone(), severity: entry.message.severity.clone(), target: entry.message.target.clone(), actor: entry.message.actor.clone(), timestamp: entry.message.timestamp, repeats: entry.repeats };
            summary.timestamp = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs();
            enqueue(tx, summary);
        }
        false
    });
}

fn record(seen: &mut HashMap<(String, String, String), Seen>, tx: &SyncSender<Message>, msg: Message) {
    let key = (msg.category.clone(), msg.target.clone(), msg.severity.clone());
    if let Some(entry) = seen.get_mut(&key) {
        entry.repeats = entry.repeats.saturating_add(1);
    } else if seen.len() < MAX_KEYS {
        let copy = Message { category: msg.category.clone(), severity: msg.severity.clone(), target: msg.target.clone(), actor: msg.actor.clone(), timestamp: msg.timestamp, repeats: 0 };
        seen.insert(key, Seen { first: Instant::now(), message: copy, repeats: 0 });
        enqueue(tx, msg);
    } else {
        eprintln!("security alert deduplication table full; alert dropped");
    }
}

fn daemon(uid: &str, timeout: &str, helper: &str) -> io::Result<()> {
    let path = Path::new(INPUT);
    if path.exists() { std::fs::remove_file(path)?; }
    let socket = UnixDatagram::bind(path)?;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
    let (tx, rx) = mpsc::sync_channel(QUEUE_SIZE);
    let (uid, timeout, helper) = (uid.to_owned(), timeout.to_owned(), helper.to_owned());
    thread::spawn(move || deliver(rx, &uid, &timeout, &helper));
    let mut seen: HashMap<(String, String, String), Seen> = HashMap::new();
    let mut buffer = [0; 1024];
    loop {
        let now = Instant::now();
        flush_expired(&mut seen, &tx, now);
        let timeout = seen.values().map(|entry| (entry.first + WINDOW).saturating_duration_since(now)).min();
        socket.set_read_timeout(timeout.map(|duration| duration.max(Duration::from_millis(1))))?;
        match socket.recv(&mut buffer) {
            Ok(n) => if let Some(msg) = parse(&buffer[..n]) {
                record(&mut seen, &tx, msg);
            },
            Err(e) if matches!(e.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut | io::ErrorKind::Interrupted) => (),
            Err(e) => return Err(e),
        }
    }
}

fn desktop(notify: &str, timeout: &str) -> io::Result<()> {
    let dir = env::var_os("XDG_RUNTIME_DIR").ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "XDG_RUNTIME_DIR is not set"))?;
    let path = Path::new(&dir).join("security-event-alerts.sock");
    if path.exists() { std::fs::remove_file(&path)?; }
    let socket = UnixDatagram::bind(&path)?;
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?;
    let mut buffer = [0; 1024];
    loop {
        let n = socket.recv(&mut buffer)?;
        let text = clean(std::str::from_utf8(&buffer[..n]).unwrap_or("invalid alert"));
        match Command::new(timeout).args(["5s", notify, "Security alert", &text]).status() {
            Ok(s) if s.success() => (),
            Ok(s) => eprintln!("desktop notification failed: {s}"),
            Err(e) => eprintln!("desktop notification failed: {e}"),
        }
    }
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let result: Result<(), String> = match args.get(1).map(String::as_str) {
        Some("audit") => sender().map_err(|e| e.to_string()).map(|socket| audit::run(io::BufReader::new(io::stdin()), &mut |a| emit(&socket, a))),
        Some("journal") => sender().map_err(|e| e.to_string()).and_then(|socket| journal::run(&mut |a| emit(&socket, a))),
        Some("daemon") if args.len() == 5 => daemon(&args[2], &args[3], &args[4]).map_err(|e| e.to_string()),
        Some("desktop") if args.len() == 4 => desktop(&args[2], &args[3]).map_err(|e| e.to_string()),
        _ => Err("usage: security-event-alerts {audit|journal|daemon UID TIMEOUT HELPER|desktop NOTIFY TIMEOUT}".into()),
    };
    if let Err(e) = result { eprintln!("security-event-alerts: {e}"); std::process::exit(1); }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sanitizes_and_rejects_invalid_wire_data() {
        assert_eq!(clean("a\n\tb"), "a??b");
        assert_eq!(clean(&"x".repeat(500)).len(), 160);
        assert!(parse(b"test\twarning\tpath\tuser").is_some());
        assert!(parse(b"test\tbad\tpath\tuser").is_none());
        assert!(parse(b"test\twarning\tpath\tuser\textra").is_none());
    }
    #[test]
    fn bounded_queue_drops_without_blocking() {
        let (tx, rx) = mpsc::sync_channel(1);
        let msg = || parse(b"test\twarning\tpath\t").unwrap();
        enqueue(&tx, msg());
        enqueue(&tx, msg());
        assert!(rx.try_recv().is_ok());
        assert!(rx.try_recv().is_err());
    }

    #[test]
    fn repeated_events_are_coalesced_and_counted() {
        let (tx, rx) = mpsc::sync_channel(4);
        let mut seen = HashMap::new();
        for _ in 0..3 {
            record(&mut seen, &tx, parse(b"test\twarning\tpath\tuid 1001").unwrap());
        }
        assert_eq!(rx.try_recv().unwrap().repeats, 0);
        assert!(rx.try_recv().is_err());
        for value in seen.values_mut() { value.first = Instant::now() - WINDOW; }
        flush_expired(&mut seen, &tx, Instant::now());
        assert_eq!(rx.try_recv().unwrap().repeats, 2);
        assert!(seen.is_empty());
    }

    #[test]
    fn reports_unavailable_delivery_endpoints() {
        let socket = sender().unwrap();
        let msg = parse(b"test\twarning\tpath\t").unwrap();
        let (desktop, push) = deliver_one(&socket, "/no-such-directory/desktop.sock", "/no-such-executable", "/unused", &msg);
        assert!(desktop.is_err());
        assert!(push.is_err());
    }
}

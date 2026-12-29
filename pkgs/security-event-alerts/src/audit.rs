use std::collections::{BTreeMap, HashSet, VecDeque};
use std::io::BufRead;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{mpsc, Arc};
use std::thread;
use std::time::{Duration, Instant};

const MAX_LINE: usize = 16 * 1024;
const MAX_EVENTS: usize = 256;
const MAX_PATHS: usize = 16;
const MAX_PATH: usize = 512;
const MAX_AGE: Duration = Duration::from_secs(2);
const INPUT_QUEUE: usize = 1024;

#[derive(Default)]
struct Event {
    key: Option<&'static str>,
    paths: Vec<String>,
    paths_seen: bool,
    cwd: Option<String>,
    auid: Option<String>,
    uid: Option<String>,
    failed: bool,
}

struct Pending {
    event: Event,
    started: Instant,
    sequence: u64,
}

/// Consume the audit dispatcher stream. The callback must not block on delivery.
/// A dedicated reader keeps draining stdin even if correlation or delivery stalls;
/// queue overflow drops input rather than blocking the audit dispatcher.
pub fn run<R: BufRead + Send + 'static>(reader: R, emit: &mut dyn FnMut(crate::Alert)) {
    let (sender, receiver) = mpsc::sync_channel::<Vec<u8>>(INPUT_QUEUE);
    let dropped = Arc::new(AtomicUsize::new(0));
    let reader_dropped = Arc::clone(&dropped);
    thread::spawn(move || read_lines(reader, sender, &reader_dropped));

    let mut events = BTreeMap::<u64, Pending>::new();
    let mut closed = HashSet::new();
    let mut closed_order = VecDeque::new();
    let mut sequence = 0u64;
    loop {
        let received = if let Some(timeout) = events.values()
            .map(|p| MAX_AGE.saturating_sub(p.started.elapsed())).min()
        {
            receiver.recv_timeout(timeout)
        } else {
            receiver.recv().map_err(|_| mpsc::RecvTimeoutError::Disconnected)
        };
        let lost = dropped.swap(0, Ordering::Relaxed);
        if lost != 0 {
            eprintln!("security-event-alerts: dropped {lost} audit input lines");
            // Do not reconstruct an event across a gap in the input.
            for (serial, _) in std::mem::take(&mut events) {
                remember_closed(serial, &mut closed, &mut closed_order);
            }
        }
        expire(&mut events, &mut closed, &mut closed_order, emit);
        match received {
            Ok(line) => {
                if let Ok(text) = std::str::from_utf8(&line) {
                    process(text, &mut events, &mut closed, &mut closed_order, &mut sequence, emit);
                }
            }
            Err(mpsc::RecvTimeoutError::Timeout) => {}
            Err(mpsc::RecvTimeoutError::Disconnected) => break,
        }
    }
    for (_, pending) in events {
        finish(pending.event, emit);
    }
}

fn read_lines<R: BufRead>(mut reader: R, sender: mpsc::SyncSender<Vec<u8>>, dropped: &AtomicUsize) {
    let mut line = Vec::new();
    let mut oversized = false;
    loop {
        let (consumed, ended, eof) = match reader.fill_buf() {
            Ok([]) => (0, false, true),
            Err(_) => {
                eprintln!("security-event-alerts: audit input read failed");
                (0, false, true)
            }
            Ok(buf) => {
                let count = buf.iter().position(|&b| b == b'\n').map_or(buf.len(), |n| n + 1);
                let ended = buf[count - 1] == b'\n';
                if !oversized {
                    if line.len() + count <= MAX_LINE {
                        line.extend_from_slice(&buf[..count]);
                    } else {
                        line.clear();
                        oversized = true;
                    }
                }
                (count, ended, false)
            }
        };
        reader.consume(consumed);
        if ended || eof {
            if oversized {
                dropped.fetch_add(1, Ordering::Relaxed);
            } else if !line.is_empty() {
                match sender.try_send(std::mem::take(&mut line)) {
                    Ok(()) => {}
                    Err(mpsc::TrySendError::Full(_)) => { dropped.fetch_add(1, Ordering::Relaxed); }
                    Err(mpsc::TrySendError::Disconnected(_)) => return,
                }
            }
            line.clear();
            oversized = false;
        }
        if eof { break; }
    }
}

fn remember_closed(serial: u64, closed: &mut HashSet<u64>, order: &mut VecDeque<u64>) {
    if closed.insert(serial) {
        order.push_back(serial);
        if order.len() > MAX_EVENTS * 2 {
            if let Some(oldest) = order.pop_front() {
                closed.remove(&oldest);
            }
        }
    }
}

fn expire(events: &mut BTreeMap<u64, Pending>, closed: &mut HashSet<u64>, closed_order: &mut VecDeque<u64>, emit: &mut dyn FnMut(crate::Alert)) {
    let now = Instant::now();
    let expired: Vec<u64> = events.iter().filter_map(|(&serial, p)|
        (now.duration_since(p.started) >= MAX_AGE).then_some(serial)).collect();
    for serial in expired {
        if let Some(p) = events.remove(&serial) {
            remember_closed(serial, closed, closed_order);
            finish(p.event, emit);
        }
    }
}

fn process(line: &str, events: &mut BTreeMap<u64, Pending>, closed: &mut HashSet<u64>, closed_order: &mut VecDeque<u64>, sequence: &mut u64, emit: &mut dyn FnMut(crate::Alert)) {
    let now = Instant::now();
    let Some(serial) = serial(line) else { return };
    if closed.contains(&serial) { return; }
    if field(line, "type").map(|(v, _)| v) == Some("EOE") {
        if let Some(p) = events.remove(&serial) {
            remember_closed(serial, closed, closed_order);
            finish(p.event, emit);
        }
        return;
    }
    if !events.contains_key(&serial) && events.len() == MAX_EVENTS {
        if let Some(oldest) = events.iter().min_by_key(|(_, p)| p.sequence).map(|(&id, _)| id) {
            if let Some(p) = events.remove(&oldest) {
                remember_closed(oldest, closed, closed_order);
                finish(p.event, emit);
            }
        }
    }
    *sequence = sequence.wrapping_add(1);
    let event = &mut events.entry(serial).or_insert_with(|| Pending {
        event: Event::default(), started: now, sequence: *sequence,
    }).event;
    match field(line, "type").map(|(v, _)| v) {
        Some("SYSCALL") => {
            if let Some((key, _)) = field(line, "key") {
                event.key = match key {
                    "user_units" => Some("user_units"),
                    "runtime_units" => Some("runtime_units"),
                    "ssh_persistence" => Some("ssh_persistence"),
                    "account_change" => Some("account_change"),
                    _ => event.key,
                };
            }
            if field(line, "success").map(|(v, _)| v) == Some("no") {
                event.failed = true;
            }
            if let Some((value, _)) = field(line, "auid") {
                event.auid = numeric_id(value).or_else(|| event.auid.take());
            }
            if let Some((value, _)) = field(line, "uid") {
                event.uid = numeric_id(value).or_else(|| event.uid.take());
            }
        }
        Some("PATH") => {
            event.paths_seen = true;
            if event.paths.len() < MAX_PATHS {
                if let Some((value, quoted)) = field(line, "name") {
                    if let Some(path) = safe_path(value, quoted) {
                        event.paths.push(path);
                    }
                }
            }
        }
        Some("CWD") => {
            if let Some((value, quoted)) = field(line, "cwd") {
                event.cwd = safe_path(value, quoted);
            }
        }
        _ => {}
    }
}

fn serial(line: &str) -> Option<u64> {
    let start = line.find("msg=audit(")? + "msg=audit(".len();
    let stamp = line[start..].split_once(')')?.0;
    let (time, serial) = stamp.rsplit_once(':')?;
    if time.is_empty() || !time.bytes().all(|b| b.is_ascii_digit() || b == b'.') {
        return None;
    }
    serial.parse().ok()
}

// Audit fields are space-separated, with quoted values or hex-encoded paths.
fn field<'a>(line: &'a str, wanted: &str) -> Option<(&'a str, bool)> {
    let bytes = line.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        while i < bytes.len() && bytes[i].is_ascii_whitespace() { i += 1; }
        let start = i;
        while i < bytes.len() && !bytes[i].is_ascii_whitespace() && bytes[i] != b'=' { i += 1; }
        if i == bytes.len() { break; }
        if bytes[i] != b'=' {
            while i < bytes.len() && !bytes[i].is_ascii_whitespace() { i += 1; }
            continue;
        }
        let key = &line[start..i];
        i += 1;
        let quoted = i < bytes.len() && bytes[i] == b'"';
        if quoted { i += 1; }
        let value = i;
        if quoted {
            while i < bytes.len() && bytes[i] != b'"' { i += 1; }
            if i == bytes.len() { return None; }
        } else {
            while i < bytes.len() && !bytes[i].is_ascii_whitespace() { i += 1; }
        }
        if key == wanted { return Some((&line[value..i], quoted)); }
        if quoted { i += 1; }
    }
    None
}

fn numeric_id(value: &str) -> Option<String> {
    if value.is_empty() || value.len() > 10 || !value.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let id: u32 = value.parse().ok()?;
    (id != u32::MAX).then(|| id.to_string())
}

fn safe_path(value: &str, quoted: bool) -> Option<String> {
    let decoded;
    let path = if !quoted && value.len() % 2 == 0 && value.bytes().all(|b| b.is_ascii_hexdigit()) {
        if value.len() > MAX_PATH * 2 { return None; }
        decoded = (0..value.len()).step_by(2).map(|i| u8::from_str_radix(&value[i..i + 2], 16)).collect::<Result<Vec<_>, _>>().ok()?;
        std::str::from_utf8(&decoded).ok()?
    } else {
        value
    };
    if path.is_empty() || path.len() > MAX_PATH || !path.bytes().all(|b|
        b.is_ascii_alphanumeric() || matches!(b, b'/' | b'.' | b'_' | b'-' | b'@' | b':' | b'+' | b'\\')) {
        return None;
    }
    // Reject traversal and backslash escapes rather than interpreting attacker-controlled paths.
    if path.contains('\\') || path.split('/').any(|part| part == "..") { return None; }
    Some(path.to_owned())
}

fn finish(event: Event, emit: &mut dyn FnMut(crate::Alert)) {
    if event.failed { return; }
    let Some(key) = event.key else { return };
    let (category, base) = match key {
        "user_units" => ("systemd persistence", "/home/om/.config/systemd/user"),
        "runtime_units" => ("systemd persistence", "/run/systemd/system"),
        "ssh_persistence" => ("SSH authorized keys", "/home/om/.ssh/authorized_keys"),
        "account_change" => ("account database", "/etc"),
        _ => return,
    };
    let target = event.paths.iter().filter_map(|path| {
        if path.starts_with('/') {
            Some(path.clone())
        } else {
            let cwd = event.cwd.as_deref()?;
            if !cwd.starts_with('/') { return None; }
            let joined = format!("{}/{}", cwd.trim_end_matches('/'), path.trim_start_matches("./"));
            (joined.len() <= MAX_PATH).then_some(joined)
        }
    }).find(|path| match key {
        "user_units" | "runtime_units" => path == base || path.strip_prefix(base).is_some_and(|rest| rest.starts_with('/')),
        "ssh_persistence" => path == base,
        "account_change" => path == "/etc/passwd" || path == "/etc/shadow",
        _ => false,
    });
    let target = match target {
        Some(path) => path,
        None if !event.paths_seen => match key {
            "account_change" => "account database".to_owned(),
            "user_units" | "runtime_units" => base.to_owned(),
            // The .ssh watch also observes unrelated files.
            _ => return,
        },
        None => return,
    };
    let actor = event.auid.or(event.uid).map(|id| format!("uid {id}"));
    emit(crate::Alert { category, target, actor, severity: "warning" });
}

#[cfg(test)]
mod tests {
    use super::*;

    fn alerts(input: &str) -> Vec<crate::Alert> {
        let mut out = Vec::new();
        run(std::io::Cursor::new(input.as_bytes().to_vec()), &mut |alert| out.push(alert));
        out
    }

    #[test]
    fn correlates_interleaved_records_once() {
        let out = alerts(concat!(
            "type=PATH msg=audit(1.0:1): name=\"/run/systemd/system/example.service\"\n",
            "type=SYSCALL msg=audit(1.0:2): success=yes auid=1002 key=\"ssh_persistence\"\n",
            "type=SYSCALL msg=audit(1.0:1): success=yes auid=1001 key=\"runtime_units\"\n",
            "type=EOE msg=audit(1.0:1):\n",
            "type=PATH msg=audit(1.0:2): name=\"/home/om/.ssh/authorized_keys\"\n",
            "type=EOE msg=audit(1.0:2):\n"));
        assert_eq!(out.len(), 2);
        assert_eq!(out[0].target, "/run/systemd/system/example.service");
        assert_eq!(out[0].actor.as_deref(), Some("uid 1001"));
        assert_eq!(out[1].target, "/home/om/.ssh/authorized_keys");
    }

    #[test]
    fn incomplete_events_flush_at_eof_and_resolve_out_of_order_relative_paths() {
        let out = alerts(concat!(
            "type=PATH msg=audit(2.0:3): name=\"shadow\"\n",
            "type=CWD msg=audit(2.0:3): cwd=\"/etc\"\n",
            "type=SYSCALL msg=audit(2.0:3): success=yes auid=4294967295 uid=0 key=\"account_change\""));
        assert_eq!(out.len(), 1);
        assert_eq!(out[0].target, "/etc/shadow");
        assert_eq!(out[0].actor.as_deref(), Some("uid 0"));
    }

    #[test]
    fn expires_incomplete_event_while_input_remains_open() {
        use std::io::{BufReader, Write};
        use std::os::unix::net::UnixStream;

        let (input, mut writer) = UnixStream::pair().unwrap();
        let (sender, receiver) = mpsc::channel();
        let worker = thread::spawn(move || {
            run(BufReader::new(input), &mut |alert| sender.send(alert).unwrap());
        });
        write!(writer, "type=SYSCALL msg=audit(2.0:9): success=yes key=\"runtime_units\"\n").unwrap();
        let alert = receiver.recv_timeout(MAX_AGE + Duration::from_secs(2)).unwrap();
        assert_eq!(alert.target, "/run/systemd/system");
        drop(writer);
        worker.join().unwrap();
    }

    #[test]
    fn ssh_directory_watch_matches_atomic_replacement_only() {
        let out = alerts(concat!(
            "type=SYSCALL msg=audit(2.0:10): success=yes key=\"ssh_persistence\"\n",
            "type=CWD msg=audit(2.0:10): cwd=\"/home/om/.ssh\"\n",
            "type=PATH msg=audit(2.0:10): name=\"authorized_keys.tmp\"\n",
            "type=PATH msg=audit(2.0:10): name=\"authorized_keys\"\n",
            "type=EOE msg=audit(2.0:10):\n",
            "type=SYSCALL msg=audit(2.0:11): success=yes key=\"ssh_persistence\"\n",
            "type=PATH msg=audit(2.0:11): name=\"/home/om/.ssh/config\"\n",
            "type=EOE msg=audit(2.0:11):\n",
            "type=SYSCALL msg=audit(2.0:12): success=yes key=\"ssh_persistence\"\n",
            "type=EOE msg=audit(2.0:12):\n"));
        assert_eq!(out.len(), 1);
        assert_eq!(out[0].target, "/home/om/.ssh/authorized_keys");
    }

    #[test]
    fn ignores_late_records_after_eoe() {
        let out = alerts(concat!(
            "type=SYSCALL msg=audit(2.0:7): success=yes key=\"runtime_units\"\n",
            "type=PATH msg=audit(2.0:7): name=\"/run/systemd/system/test.service\"\n",
            "type=EOE msg=audit(2.0:7):\n",
            "type=SYSCALL msg=audit(2.0:7): success=yes key=\"runtime_units\"\n",
            "type=EOE msg=audit(2.0:7):\n"));
        assert_eq!(out.len(), 1);
    }

    #[test]
    fn rejects_unsafe_paths_instead_of_reporting_a_fallback() {
        let out = alerts(concat!(
            "type=SYSCALL msg=audit(2.0:8): success=yes key=\"user_units\"\n",
            "type=PATH msg=audit(2.0:8): name=\"/home/om/.config/systemd/user/../../secret\"\n",
            "type=EOE msg=audit(2.0:8):\n"));
        assert!(out.is_empty());
    }

    #[test]
    fn excludes_secrets_unrelated_paths_and_failures() {
        let out = alerts(concat!(
            "type=SYSCALL msg=audit(3.0:4): success=yes auid=1001 key=\"account_change\" password=secret\n",
            "type=PATH msg=audit(3.0:4): name=\"/etc/passwd\" secret=credential\n",
            "type=EXECVE msg=audit(3.0:4): a0=secret-command\n",
            "type=EOE msg=audit(3.0:4):\n",
            "type=SYSCALL msg=audit(3.0:5): success=yes key=\"ssh_persistence\"\n",
            "type=PATH msg=audit(3.0:5): name=\"/home/om/.ssh/id_rsa\"\n",
            "type=EOE msg=audit(3.0:5):\n",
            "type=SYSCALL msg=audit(3.0:6): success=no key=\"runtime_units\"\n",
            "type=EOE msg=audit(3.0:6):\n"));
        assert_eq!(out.len(), 1);
        let text = format!("{:?}", out[0]);
        assert!(!text.contains("secret"));
        assert!(!text.contains("credential"));
        assert_eq!(out[0].target, "/etc/passwd");
    }
}

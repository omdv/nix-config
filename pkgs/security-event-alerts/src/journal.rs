use crate::Alert;
use std::ffi::{c_char, c_int, c_void, CStr};
use std::ptr;
use std::slice;

// These are the system units whose failure is security-relevant on framework.
const CRITICAL_UNITS: &[&str] = &[
    "auditd.service",
    "sshd.service",
    "NetworkManager.service",
    "systemd-journald.service",
    "systemd-logind.service",
];
// systemd's structured UNIT_FAILED (failed start job) and UNIT_FAILURE_RESULT.
const UNIT_FAILED: &str = "be02cf6855d2428ba40df7e9d022f03d";
const UNIT_FAILURE_RESULT: &str = "d9b373ed55a64feb8242e02dbe79a49c";

#[derive(Default)]
struct Entry {
    transport: Option<String>,
    identifier: Option<String>,
    comm: Option<String>,
    pid: Option<String>,
    priority: Option<String>,
    message_id: Option<String>,
    unit: Option<String>,
    message: Option<String>,
}

fn classify(entry: &Entry) -> Option<Alert> {
    let transport = entry.transport.as_deref();
    let identifier = entry.identifier.as_deref();
    let comm = entry.comm.as_deref();
    let message = entry.message.as_deref().unwrap_or("");

    // The message is inspected locally only; neither it nor its arguments leave
    // this module. Require both the trusted process name and syslog identifier.
    if identifier == Some("sudo") && comm == Some("sudo")
        && (message.contains("incorrect password attempt")
            || message.starts_with("pam_unix(sudo:auth): authentication failure;"))
    {
        return Some(Alert { category: "sudo authentication failure", target: "sudo".into(), actor: None, severity: "warning" });
    }
    if matches!(identifier, Some("sshd" | "sshd-session"))
        && matches!(comm, Some("sshd" | "sshd-session"))
        && (message.starts_with("Failed password for ")
            || message.starts_with("Failed keyboard-interactive/pam for ")
            || message.starts_with("Failed publickey for ")
            || message.starts_with("error: PAM: Authentication failure for ")
            || message.starts_with("pam_unix(sshd:auth): authentication failure;"))
    {
        return Some(Alert { category: "ssh authentication failure", target: "sshd".into(), actor: None, severity: "warning" });
    }
    if entry.pid.as_deref() == Some("1") && comm == Some("systemd")
        && matches!(entry.message_id.as_deref(), Some(UNIT_FAILED | UNIT_FAILURE_RESULT))
    {
        if let Some(unit) = entry.unit.as_deref().filter(|unit| CRITICAL_UNITS.contains(unit)) {
            return Some(Alert { category: "critical unit failure", target: unit.into(), actor: None, severity: "critical" });
        }
    }
    // Syslog priorities 0–3 are emergency through error. _TRANSPORT is a
    // trusted journal field and excludes userspace messages claiming kernel ID.
    if transport == Some("kernel") && matches!(entry.priority.as_deref(), Some("0" | "1" | "2" | "3")) {
        return Some(Alert { category: "severe kernel event", target: "kernel".into(), actor: None, severity: "critical" });
    }
    None
}

#[repr(C)]
struct SdJournal { _private: [u8; 0] }

#[link(name = "systemd")]
unsafe extern "C" {
    fn sd_journal_open(ret: *mut *mut SdJournal, flags: c_int) -> c_int;
    fn sd_journal_close(journal: *mut SdJournal);
    fn sd_journal_seek_tail(journal: *mut SdJournal) -> c_int;
    fn sd_journal_previous(journal: *mut SdJournal) -> c_int;
    fn sd_journal_next(journal: *mut SdJournal) -> c_int;
    fn sd_journal_wait(journal: *mut SdJournal, timeout_usec: u64) -> c_int;
    fn sd_journal_set_data_threshold(journal: *mut SdJournal, sz: usize) -> c_int;
    fn sd_journal_get_data(journal: *mut SdJournal, field: *const c_char, data: *mut *const c_void, length: *mut usize) -> c_int;
}

struct Journal(*mut SdJournal);
impl Drop for Journal {
    fn drop(&mut self) { unsafe { sd_journal_close(self.0) } }
}

fn check(result: c_int, operation: &str) -> Result<c_int, String> {
    if result < 0 {
        Err(format!("{operation}: {}", std::io::Error::from_raw_os_error(-result)))
    } else {
        Ok(result)
    }
}

impl Journal {
    fn field(&self, name: &CStr) -> Result<Option<String>, String> {
        let mut data = ptr::null();
        let mut length = 0;
        let result = unsafe { sd_journal_get_data(self.0, name.as_ptr(), &mut data, &mut length) };
        if result == -2 { return Ok(None); } // ENOENT: optional field absent
        check(result, "reading journal field")?;
        let bytes = unsafe { slice::from_raw_parts(data.cast::<u8>(), length) };
        let prefix = name.to_bytes();
        let value = bytes.strip_prefix(prefix).and_then(|v| v.strip_prefix(b"="));
        Ok(value.and_then(|v| std::str::from_utf8(v).ok()).map(str::to_owned))
    }

    fn entry(&self) -> Result<Entry, String> {
        Ok(Entry {
            transport: self.field(c"_TRANSPORT")?,
            identifier: self.field(c"SYSLOG_IDENTIFIER")?,
            comm: self.field(c"_COMM")?,
            pid: self.field(c"_PID")?,
            priority: self.field(c"PRIORITY")?,
            message_id: self.field(c"MESSAGE_ID")?,
            unit: self.field(c"UNIT")?,
            message: self.field(c"MESSAGE")?,
        })
    }
}

/// Follow local journal additions from the current tail without replaying history.
pub fn run(emit: &mut dyn FnMut(Alert)) -> Result<(), String> {
    let mut raw = ptr::null_mut();
    // SD_JOURNAL_LOCAL_ONLY: never consume remote journal files.
    check(unsafe { sd_journal_open(&mut raw, 1) }, "opening journal")?;
    let journal = Journal(raw);
    // Limit any single field read, including untrusted MESSAGE values.
    check(unsafe { sd_journal_set_data_threshold(journal.0, 8192) }, "setting journal data threshold")?;
    check(unsafe { sd_journal_seek_tail(journal.0) }, "seeking journal tail")?;
    // Anchor the cursor to the current final entry before waiting for additions.
    check(unsafe { sd_journal_previous(journal.0) }, "anchoring journal tail")?;
    loop {
        while check(unsafe { sd_journal_next(journal.0) }, "advancing journal")? > 0 {
            if let Some(alert) = classify(&journal.entry()?) { emit(alert); }
        }
        let result = unsafe { sd_journal_wait(journal.0, u64::MAX) };
        if result != -4 { check(result, "waiting for journal")?; } // EINTR
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn auth(identifier: &str, comm: &str, message: &str) -> Entry {
        Entry { identifier: Some(identifier.into()), comm: Some(comm.into()), message: Some(message.into()), ..Entry::default() }
    }

    #[test]
    fn authentication_patterns_are_narrow_and_do_not_disclose_messages() {
        for (name, message) in [
            ("sudo", "alice : 3 incorrect password attempts ; TTY=pts/0 ; COMMAND=/secret"),
            ("sudo", "pam_unix(sudo:auth): authentication failure; user=alice"),
            ("sshd", "Failed password for invalid user alice from 192.0.2.1 port 42 ssh2"),
            ("sshd", "Failed publickey for alice from 192.0.2.1 port 42 ssh2"),
            ("sshd", "Failed keyboard-interactive/pam for alice from 192.0.2.1 port 42 ssh2"),
            ("sshd-session", "Failed password for alice from 192.0.2.1 port 42 ssh2"),
            ("sshd", "error: PAM: Authentication failure for alice from 192.0.2.1"),
            ("sshd", "pam_unix(sshd:auth): authentication failure; user=alice"),
        ] {
            let alert = classify(&auth(name, name, message)).unwrap();
            assert_eq!(alert.target, if name == "sshd-session" { "sshd" } else { name });
            assert_eq!(alert.actor, None);
            assert_eq!(alert.severity, "warning");
        }
        assert!(classify(&auth("sudo", "other", "1 incorrect password attempt")).is_none());
        assert!(classify(&auth("sshd", "sshd", "Accepted password for alice")).is_none());
        assert!(classify(&auth("sshd", "sshd", "not Failed password for alice")).is_none());
        assert!(classify(&auth("sudo", "sudo", "authentication succeeded")).is_none());
    }

    #[test]
    fn only_allowlisted_system_manager_unit_failures_match() {
        for id in [UNIT_FAILED, UNIT_FAILURE_RESULT] {
            let mut entry = Entry { pid: Some("1".into()), comm: Some("systemd".into()), message_id: Some(id.into()), unit: Some("sshd.service".into()), ..Entry::default() };
            assert_eq!(classify(&entry).unwrap().target, "sshd.service");
            entry.unit = Some("unrelated.service".into());
            assert!(classify(&entry).is_none());
            entry.unit = Some("auditd.service".into());
            entry.pid = Some("2".into());
            assert!(classify(&entry).is_none());
        }
        let entry = Entry { pid: Some("1".into()), comm: Some("systemd".into()), unit: Some("sshd.service".into()), message_id: Some("unrelated".into()), ..Entry::default() };
        assert!(classify(&entry).is_none());
    }

    #[test]
    fn kernel_priority_threshold_requires_kernel_transport() {
        for priority in ["0", "1", "2", "3"] {
            let entry = Entry { transport: Some("kernel".into()), priority: Some(priority.into()), ..Entry::default() };
            assert_eq!(classify(&entry).unwrap().target, "kernel");
        }
        for (transport, priority) in [("kernel", "4"), ("kernel", "03"), ("syslog", "3")] {
            let entry = Entry { transport: Some(transport.into()), priority: Some(priority.into()), ..Entry::default() };
            assert!(classify(&entry).is_none());
        }
    }
}

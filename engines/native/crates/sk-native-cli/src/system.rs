// SPDX-License-Identifier: AGPL-3.0-only
//! What the benchmark records about the machine: platform, device, peak memory, time.

use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
pub struct Platform {
    pub os: &'static str,
    pub os_version: Option<String>,
    pub arch: &'static str,
}

#[derive(Debug, Clone, Serialize)]
pub struct Device {
    pub model: Option<String>,
    pub cpu: Option<String>,
    pub cores: usize,
    pub memory_bytes: Option<u64>,
}

#[cfg(target_os = "macos")]
fn sysctl_string(name: &str) -> Option<String> {
    let name = std::ffi::CString::new(name).ok()?;
    let mut size: libc::size_t = 0;
    // SAFETY: sysctlbyname with a null buffer only reports the size.
    unsafe {
        if libc::sysctlbyname(name.as_ptr(), std::ptr::null_mut(), &mut size, std::ptr::null_mut(), 0) != 0 || size == 0 {
            return None;
        }
        let mut buffer = vec![0u8; size];
        if libc::sysctlbyname(name.as_ptr(), buffer.as_mut_ptr().cast(), &mut size, std::ptr::null_mut(), 0) != 0 {
            return None;
        }
        buffer.truncate(size);
        while buffer.last() == Some(&0) {
            buffer.pop();
        }
        String::from_utf8(buffer).ok()
    }
}

#[cfg(target_os = "macos")]
fn sysctl_u64(name: &str) -> Option<u64> {
    let name = std::ffi::CString::new(name).ok()?;
    let mut value: u64 = 0;
    let mut size = std::mem::size_of::<u64>();
    // SAFETY: the buffer is a u64 and size says so.
    let ok = unsafe { libc::sysctlbyname(name.as_ptr(), (&mut value as *mut u64).cast(), &mut size, std::ptr::null_mut(), 0) == 0 };
    ok.then_some(value)
}

pub fn platform() -> Platform {
    #[cfg(target_os = "macos")]
    let os_version = sysctl_string("kern.osproductversion");
    #[cfg(target_os = "linux")]
    let os_version = std::fs::read_to_string("/proc/sys/kernel/osrelease").ok().map(|s| s.trim().to_string());
    #[cfg(not(any(target_os = "macos", target_os = "linux")))]
    let os_version = None;
    Platform { os: std::env::consts::OS, os_version, arch: std::env::consts::ARCH }
}

pub fn device() -> Device {
    let cores = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(1);
    #[cfg(target_os = "macos")]
    {
        Device {
            model: sysctl_string("hw.model"),
            cpu: sysctl_string("machdep.cpu.brand_string"),
            cores,
            memory_bytes: sysctl_u64("hw.memsize"),
        }
    }
    #[cfg(target_os = "linux")]
    {
        let cpu = std::fs::read_to_string("/proc/cpuinfo")
            .ok()
            .and_then(|t| t.lines().find(|l| l.starts_with("model name")).and_then(|l| l.split(':').nth(1)).map(|s| s.trim().to_string()));
        let memory_bytes = std::fs::read_to_string("/proc/meminfo").ok().and_then(|t| {
            t.lines()
                .find(|l| l.starts_with("MemTotal"))
                .and_then(|l| l.split_whitespace().nth(1))
                .and_then(|kb| kb.parse::<u64>().ok())
                .map(|kb| kb * 1024)
        });
        let model = std::fs::read_to_string("/sys/devices/virtual/dmi/id/product_name").ok().map(|s| s.trim().to_string());
        Device { model, cpu, cores, memory_bytes }
    }
    #[cfg(not(any(target_os = "macos", target_os = "linux")))]
    {
        Device { model: None, cpu: None, cores, memory_bytes: None }
    }
}

fn max_rss(who: libc::c_int) -> Option<u64> {
    // SAFETY: getrusage fills the struct it's given.
    let mut usage: libc::rusage = unsafe { std::mem::zeroed() };
    if unsafe { libc::getrusage(who, &mut usage) } != 0 {
        return None;
    }
    let raw = usage.ru_maxrss as u64;
    // macOS reports bytes, Linux kibibytes.
    Some(if cfg!(target_os = "macos") { raw } else { raw * 1024 })
}

/// Peak resident memory of this process so far.
pub fn peak_memory_self() -> Option<u64> {
    max_rss(libc::RUSAGE_SELF)
}

/// Peak resident memory of the largest child process waited for so far.
pub fn peak_memory_children() -> Option<u64> {
    max_rss(libc::RUSAGE_CHILDREN)
}

/// UTC now as RFC 3339 (`2026-12-10T12:34:56Z`) and as a file-name stamp (`20261210T123456Z`).
pub fn timestamp() -> (String, String) {
    let secs = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0) as i64;
    let (days, rem) = (secs.div_euclid(86_400), secs.rem_euclid(86_400));
    let (h, m, s) = (rem / 3600, rem / 60 % 60, rem % 60);
    // Civil date from days since 1970-01-01 (H. Hinnant's published algorithm).
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + i64::from(month <= 2);
    (format!("{year:04}-{month:02}-{d:02}T{h:02}:{m:02}:{s:02}Z"), format!("{year:04}{month:02}{d:02}T{h:02}{m:02}{s:02}Z"))
}

/// The engine's git commit, when the binary runs inside a checkout.
pub fn revision() -> Option<String> {
    if let Some(r) = option_env!("SK_NATIVE_REVISION") {
        return Some(r.to_string());
    }
    let out = std::process::Command::new("git").args(["rev-parse", "--short=12", "HEAD"]).output().ok()?;
    out.status.success().then(|| String::from_utf8_lossy(&out.stdout).trim().to_string()).filter(|s| !s.is_empty())
}

#[cfg(test)]
mod tests {
    #[test]
    fn timestamps_look_right() {
        let (iso, stamp) = super::timestamp();
        assert_eq!(iso.len(), 20);
        assert!(iso.ends_with('Z') && iso.as_bytes()[10] == b'T');
        assert_eq!(stamp.len(), 16);
        assert!(iso.starts_with("20"));
    }

    #[test]
    fn reports_the_machine() {
        let p = super::platform();
        assert!(!p.os.is_empty());
        assert!(super::device().cores >= 1);
        assert!(super::peak_memory_self().unwrap() > 0);
    }
}

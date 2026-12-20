//! Single-instance lock, shared by the app and `eqbar-cli`. Each process tap leaves out only
//! its own process, so two EQ Bars would capture, and mute, each other's output, and both
//! would write profiles.json. Adapted from upstream's main.rs.

use std::fs::{File, TryLockError};
use std::path::Path;

const LOCK_FILE: &str = "eqbar.lock";

/// The lock, held for as long as this value lives.
pub struct InstanceLock {
    _file: Option<File>,
}

/// Takes the lock in `dir`. Fails only if another process holds it: a lock that can't be
/// taken at all (no folder, a read-only disk) is no reason not to run.
pub fn acquire(dir: Option<&Path>) -> Result<InstanceLock, String> {
    let Some(dir) = dir else {
        return Ok(InstanceLock { _file: None });
    };
    let file = std::fs::create_dir_all(dir)
        .and_then(|()| File::options().create(true).truncate(false).write(true).open(dir.join(LOCK_FILE)));
    match file.map(|file| (file.try_lock(), file)) {
        Ok((Ok(()), file)) => Ok(InstanceLock { _file: Some(file) }),
        Ok((Err(TryLockError::WouldBlock), _)) => {
            Err("EQ Bar is already running (the app or eqbar-cli). Quit it first.".into())
        }
        Ok((Err(TryLockError::Error(_)), _)) | Err(_) => Ok(InstanceLock { _file: None }),
    }
}

/// Whether another process holds the lock. Only an existing lock file is looked at, so this
/// creates nothing.
pub fn held_elsewhere(dir: &Path) -> bool {
    File::open(dir.join(LOCK_FILE)).is_ok_and(|file| matches!(file.try_lock(), Err(TryLockError::WouldBlock)))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_held_lock_turns_a_second_instance_away() {
        let dir = std::env::temp_dir().join(format!("eqbar-test-lock-{}", std::process::id()));
        let first = acquire(Some(&dir)).unwrap();
        // flock locks belong to the open file, so a second open in this process conflicts
        // just as another process would.
        assert!(acquire(Some(&dir)).is_err());
        assert!(held_elsewhere(&dir));
        drop(first);
        assert!(!held_elsewhere(&dir));
        assert!(acquire(Some(&dir)).is_ok());
        std::fs::remove_dir_all(&dir).unwrap();
    }
}

use std::{
    fs::{self, OpenOptions},
    io::ErrorKind,
    path::Path,
};

use anyhow::{Context, Result};

pub(crate) fn with_save_lock(
    directory: &Path,
    filename: &str,
    commit: impl FnOnce(&Path) -> Result<()>,
) -> Result<()> {
    fs::create_dir_all(directory)?;
    // Keep the lock inode stable. The OS releases the lock when its owner exits.
    let lock = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(directory.join(format!(".{filename}.writer")))?;
    lock.try_lock().context("acquire Hy profile writer lock")?;

    let candidate = directory.join(format!(".{filename}.pending"));
    discard_candidate(&candidate)?;
    let result = commit(&candidate);
    let cleanup = discard_candidate(&candidate);
    result?;
    cleanup
}

fn discard_candidate(path: &Path) -> Result<()> {
    match fs::remove_file(path) {
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(()),
        result => result.context("discard interrupted Hy profile candidate"),
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::{
        io::{BufRead, BufReader, Write},
        process::{Command, Stdio},
    };

    #[test]
    fn interrupted_writer_releases_lock() -> Result<()> {
        const PROFILE: &str = "URGAL_TEST_INTERRUPTED_SAVE_PROFILE";
        const FILE: &str = "save";
        if let Some(directory) = std::env::var_os(PROFILE) {
            let directory = Path::new(&directory);
            with_save_lock(directory, FILE, |candidate| {
                fs::write(candidate, b"incomplete")?;
                println!("candidate written");
                std::io::stdout().flush()?;
                loop {
                    std::thread::park();
                }
            })?;
            unreachable!();
        }

        let directory =
            std::env::temp_dir().join(format!("urgal-save-lock-{}", std::process::id()));
        fs::create_dir(&directory)?;
        let target = directory.join(FILE);
        fs::write(&target, b"old save")?;
        let mut child = Command::new(std::env::current_exe()?)
            .args([
                "--exact",
                "hy_save_lock::tests::interrupted_writer_releases_lock",
                "--nocapture",
            ])
            .env(PROFILE, &directory)
            .stdout(Stdio::piped())
            .spawn()?;
        let stdout = BufReader::new(child.stdout.take().unwrap());
        let ready = stdout
            .lines()
            .any(|line| line.is_ok_and(|line| line == "candidate written"));
        let refused = with_save_lock(&directory, FILE, |_| Ok(())).is_err();
        child.kill()?;
        child.wait()?;

        assert!(ready);
        assert!(refused);
        assert_eq!(fs::read(&target)?, b"old save");
        with_save_lock(&directory, FILE, |candidate| {
            assert!(!candidate.exists());
            fs::write(candidate, b"new save")?;
            fs::rename(candidate, &target)?;
            Ok(())
        })?;
        assert_eq!(fs::read(&target)?, b"new save");
        fs::remove_dir_all(directory)?;
        Ok(())
    }
}

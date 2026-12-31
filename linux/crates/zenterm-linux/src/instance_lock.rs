// The app's hold on its flavor's instance file, which tells the first instance of a flavor from a later one.

/// A shared hold on this flavor's instance file for the app's life, as the Mac's `FlavorInstances` keeps one.
pub struct InstanceLock(std::fs::File);

impl InstanceLock {
    pub fn hold(path: &std::path::Path) -> std::io::Result<Self> {
        let file = std::fs::OpenOptions::new()
            .create(true)
            .truncate(false)
            .write(true)
            .open(path)?;
        file.lock_shared()?;
        Ok(Self(file))
    }
    // Back to shared after either answer, since flock drops the held lock before it tries a conversion.
    /// Whether no other instance of the flavor holds the file.
    pub fn alone(&self) -> bool {
        let granted = self.0.try_lock().is_ok();
        if let Err(e) = self.0.lock_shared() {
            eprintln!("instance lock: {e}");
        }
        granted
    }
}

// The GStreamer plugins a Linux page needs for sound and video, and how each system names and installs them.

/// A GStreamer plugin set WebKitGTK needs to play a page's sound and video.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MediaPlugins {
    /// Without it, WebKitGTK's web process aborts on a page that plays sound.
    Good,
    /// Without it, a page's H.264 and HEVC video stays blank.
    Libav,
}

impl MediaPlugins {
    pub const ALL: [Self; 2] = [Self::Good, Self::Libav];

    /// The element whose absence from GStreamer's registry shows the set is not installed.
    pub fn element(self) -> &'static str {
        match self {
            Self::Good => "autoaudiosink",
            Self::Libav => "avdec_h264",
        }
    }

    fn name(self) -> &'static str {
        match self {
            Self::Good => "good",
            Self::Libav => "libav",
        }
    }

    fn package(self, system: LinuxSystem) -> Option<&'static str> {
        match (system, self) {
            (LinuxSystem::Arch, Self::Good) => Some("gst-plugins-good"),
            (LinuxSystem::Arch, Self::Libav) => Some("gst-libav"),
            (LinuxSystem::Debian, Self::Good) => Some("gstreamer1.0-plugins-good"),
            (LinuxSystem::Debian, Self::Libav) => Some("gstreamer1.0-libav"),
            (LinuxSystem::Other, _) => None,
        }
    }
}

/// The package family a Linux system installs from. Debian holds Ubuntu and the systems built on either.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LinuxSystem {
    Arch,
    Debian,
    Other,
}

/// The system an `os-release` file names in its `ID` or `ID_LIKE` line.
pub fn linux_system(os_release: &str) -> LinuxSystem {
    let named: Vec<String> = os_release
        .lines()
        .filter_map(|line| {
            let (key, value) = line.split_once('=')?;
            matches!(key.trim(), "ID" | "ID_LIKE").then(|| value.trim().trim_matches(['"', '\'']))
        })
        .flat_map(|value| value.split_whitespace().map(str::to_ascii_lowercase))
        .collect();
    let names = |family: &[&str]| named.iter().any(|id| family.contains(&id.as_str()));
    if names(&["arch"]) {
        LinuxSystem::Arch
    } else if names(&["debian", "ubuntu"]) {
        LinuxSystem::Debian
    } else {
        LinuxSystem::Other
    }
}

pub(super) struct MissingMedia {
    pub(super) lacking: String,
    pub(super) command: Option<String>,
}

pub(super) fn missing_media(missing: &[MediaPlugins], system: LinuxSystem) -> Option<MissingMedia> {
    let sets: Vec<MediaPlugins> = MediaPlugins::ALL
        .into_iter()
        .filter(|set| missing.contains(set))
        .collect();
    if sets.is_empty() {
        return None;
    }
    let install = match system {
        LinuxSystem::Arch => Some("sudo pacman -S --needed"),
        LinuxSystem::Debian => Some("sudo apt install"),
        LinuxSystem::Other => None,
    };
    let packages: Option<Vec<&str>> = sets.iter().map(|set| set.package(system)).collect();
    let command = install
        .zip(packages)
        .map(|(install, packages)| format!("{install} {}", packages.join(" ")));
    let lacking = if command.is_some() {
        "Pages with sound or video need packages this machine doesn't have.".to_string()
    } else {
        let names: Vec<&str> = sets.iter().map(|set| set.name()).collect();
        format!(
            "Pages with sound or video need GStreamer's {} plugins, which this machine doesn't have.",
            names.join(" and ")
        )
    };
    Some(MissingMedia { lacking, command })
}

/// What `bin/install-linux-dev` prints for a machine on `system` that lacks `missing`, none when nothing is.
pub fn missing_media_notice(missing: &[MediaPlugins], system: LinuxSystem) -> Option<String> {
    let media = missing_media(missing, system)?;
    Some(match media.command {
        Some(command) => format!("{} Install them with:\n  {command}", media.lacking),
        None => format!(
            "{} Install them with your system's package manager.",
            media.lacking
        ),
    })
}

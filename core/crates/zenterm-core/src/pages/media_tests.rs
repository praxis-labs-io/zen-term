use super::*;

#[test]
fn a_system_like_arch_is_arch() {
    let omarchy = "NAME=\"Omarchy\"\nID=omarchy\nID_LIKE=arch\n";
    assert_eq!(linux_system(omarchy), LinuxSystem::Arch);
    assert_eq!(linux_system("ID=arch\n"), LinuxSystem::Arch);
}

#[test]
fn ubuntu_and_the_systems_built_on_it_install_as_debian_does() {
    assert_eq!(linux_system("ID=debian\n"), LinuxSystem::Debian);
    assert_eq!(
        linux_system("ID=ubuntu\nID_LIKE=debian\n"),
        LinuxSystem::Debian
    );
    assert_eq!(
        linux_system("ID=linuxmint\nID_LIKE=\"ubuntu debian\"\n"),
        LinuxSystem::Debian
    );
    assert_eq!(linux_system("ID='Debian'\n"), LinuxSystem::Debian);
}

#[test]
fn a_system_it_does_not_know_is_other() {
    assert_eq!(
        linux_system("ID=fedora\nID_LIKE=\"rhel centos\"\n"),
        LinuxSystem::Other
    );
    assert_eq!(linux_system(""), LinuxSystem::Other);
    assert_eq!(linux_system("VARIANT_ID=arch\n"), LinuxSystem::Other);
}

#[test]
fn nothing_missing_says_nothing() {
    assert_eq!(missing_media_notice(&[], LinuxSystem::Arch), None);
}

#[test]
fn arch_names_its_packages_and_pacman() {
    assert_eq!(
        missing_media_notice(
            &[MediaPlugins::Libav, MediaPlugins::Good],
            LinuxSystem::Arch
        )
        .unwrap(),
        "Pages with sound or video need packages this machine doesn't have. Install them with:\n  \
         sudo pacman -S --needed gst-plugins-good gst-libav"
    );
}

#[test]
fn debian_names_its_packages_and_apt() {
    assert_eq!(
        missing_media_notice(&[MediaPlugins::Libav], LinuxSystem::Debian).unwrap(),
        "Pages with sound or video need packages this machine doesn't have. Install them with:\n  \
         sudo apt install gstreamer1.0-libav"
    );
}

#[test]
fn a_system_it_does_not_know_names_the_plugins_and_no_command() {
    assert_eq!(
        missing_media_notice(
            &[MediaPlugins::Good, MediaPlugins::Libav],
            LinuxSystem::Other
        )
        .unwrap(),
        "Pages with sound or video need GStreamer's good and libav plugins, which this machine doesn't \
         have. Install them with your system's package manager."
    );
}

#[test]
fn each_plugin_set_is_found_by_an_element_of_its_own() {
    assert_eq!(MediaPlugins::Good.element(), "autoaudiosink");
    assert_eq!(MediaPlugins::Libav.element(), "avdec_h264");
}

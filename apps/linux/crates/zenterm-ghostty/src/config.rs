use std::fmt::Write;

/// An sRGB color as red, green and blue.
pub type Color = [u8; 3];

/// What a terminal surface draws with. An unset field keeps Ghostty's default.
#[derive(Clone, Debug, PartialEq)]
pub struct SurfaceConfig {
    pub font_family: Option<String>,
    /// In points.
    pub font_size: Option<f64>,
    pub background: Option<Color>,
    pub foreground: Option<Color>,
    pub cursor: Option<Color>,
    pub selection_background: Option<Color>,
    pub selection_foreground: Option<Color>,
    /// Palette colors from index 0, at most 256.
    pub palette: Vec<Color>,
    /// The space between the widget's edge and the grid on the left and right, in points.
    pub padding_x: u32,
    /// The space between the widget's edge and the grid on the top and bottom, in points.
    pub padding_y: u32,
    /// Scales precise (touchpad) scrolling on top of Ghostty's own GTK scaling.
    pub scroll_multiplier: f64,
}

// Ghostty's own shortcuts for commands the app runs. Left bound, one still runs after its command moves or is unbound.
const UNBOUND: [&str; 14] = [
    "ctrl+=",
    "ctrl++",
    "ctrl+-",
    "ctrl+0",
    "shift+home",
    "shift+end",
    "shift+page_up",
    "shift+page_down",
    "ctrl+shift+arrow_up",
    "ctrl+shift+arrow_down",
    "ctrl+shift+a",
    "ctrl+shift+j",
    "ctrl+shift+super+j",
    "ctrl+shift+alt+j",
];

impl Default for SurfaceConfig {
    fn default() -> Self {
        Self {
            font_family: None,
            font_size: None,
            background: None,
            foreground: None,
            cursor: None,
            selection_background: None,
            selection_foreground: None,
            palette: Vec::new(),
            padding_x: 10,
            padding_y: 8,
            scroll_multiplier: 1.5,
        }
    }
}

impl SurfaceConfig {
    pub(crate) fn text(&self) -> String {
        let mut text = String::new();
        let family = self.font_family.as_deref().map(|family| {
            let kept = family.chars().filter(|c| !c.is_control() && *c != '"');
            kept.collect::<String>()
        });
        if let Some(family) = family.filter(|family| !family.trim().is_empty()) {
            let _ = writeln!(text, "font-family = \"{}\"", family.trim());
        }
        if let Some(size) = self
            .font_size
            .filter(|size| size.is_finite() && *size > 0.0)
        {
            let _ = writeln!(text, "font-size = {size}");
        }
        for (key, color) in [
            ("background", self.background),
            ("foreground", self.foreground),
            ("cursor-color", self.cursor),
            ("selection-background", self.selection_background),
            ("selection-foreground", self.selection_foreground),
        ] {
            if let Some([r, g, b]) = color {
                let _ = writeln!(text, "{key} = #{r:02x}{g:02x}{b:02x}");
            }
        }
        for (index, [r, g, b]) in self.palette.iter().take(256).enumerate() {
            let _ = writeln!(text, "palette = {index}=#{r:02x}{g:02x}{b:02x}");
        }
        let _ = writeln!(text, "window-padding-x = {}", self.padding_x);
        let _ = writeln!(text, "window-padding-y = {}", self.padding_y);
        let _ = writeln!(text, "window-padding-balance = true");
        for chord in UNBOUND {
            let _ = writeln!(text, "keybind = {chord}=unbind");
        }
        text
    }
}

// Ghostty floors padding points into pixels at 96 dpi times the content scale, on each of two sides.
pub(crate) fn padding_px(points: u32, scale: f64) -> u32 {
    2 * (f64::from(points) * 96.0 * scale / 72.0).floor() as u32
}

// Ghostty's GTK app turns logical deltas into device pixels and multiplies a touchpad's by 10.
pub(crate) fn scroll_factor(scale: f64, precision: bool, multiplier: f64) -> f64 {
    if precision {
        scale * 10.0 * multiplier
    } else {
        scale
    }
}

#[unsafe(no_mangle)]
extern "C" fn zt_scroll_factor(scale: f64, precision: bool, multiplier: f64) -> f64 {
    scroll_factor(scale, precision, multiplier)
}

pub(crate) fn fit_cells(pixels: u32, padding: u32, cell: u32) -> u16 {
    let cells = pixels.saturating_sub(padding) / cell.max(1);
    cells.clamp(1, u32::from(u16::MAX)) as u16
}

#[test]
fn config_text_names_only_what_is_set() {
    let settings = |config: &SurfaceConfig| {
        let text = config.text();
        let (settings, unbound) = text.split_at(text.find("keybind").unwrap());
        assert_eq!(unbound.lines().count(), UNBOUND.len());
        assert!(unbound.starts_with("keybind = ctrl+==unbind\n"));
        settings.to_string()
    };
    assert_eq!(
        settings(&SurfaceConfig::default()),
        "window-padding-x = 10\nwindow-padding-y = 8\nwindow-padding-balance = true\n"
    );
    let config = SurfaceConfig {
        font_family: Some(" JetBrains \"Mono\"\nbackground = #000000 ".to_string()),
        font_size: Some(13.5),
        background: Some([0x16, 0x1b, 0x26]),
        foreground: Some([255, 255, 255]),
        cursor: Some([1, 2, 3]),
        selection_background: Some([4, 5, 6]),
        selection_foreground: None,
        palette: vec![[0, 0, 0], [0xf2, 0x70, 0x7a]],
        padding_x: 0,
        padding_y: 3,
        scroll_multiplier: 1.0,
    };
    assert_eq!(
        settings(&config),
        "font-family = \"JetBrains Monobackground = #000000\"\n\
         font-size = 13.5\n\
         background = #161b26\n\
         foreground = #ffffff\n\
         cursor-color = #010203\n\
         selection-background = #040506\n\
         palette = 0=#000000\n\
         palette = 1=#f2707a\n\
         window-padding-x = 0\n\
         window-padding-y = 3\n\
         window-padding-balance = true\n"
    );
}

#[test]
fn fit_leaves_room_for_padding_on_both_sides() {
    assert_eq!(padding_px(2, 1.0), 4);
    assert_eq!(padding_px(2, 1.5), 8);
    assert_eq!(padding_px(2, 2.0), 10);
    assert_eq!(padding_px(10, 1.0), 26);
    assert_eq!(padding_px(8, 2.0), 42);
    assert_eq!(padding_px(0, 2.0), 0);
    assert_eq!(fit_cells(726, 6, 9), 80);
    assert_eq!(fit_cells(725, 6, 9), 79);
    assert_eq!(fit_cells(4, 6, 9), 1);
    assert_eq!(fit_cells(1000, 6, 0), 994);
    assert_eq!(fit_cells(u32::MAX, 0, 1), u16::MAX);
}

#[test]
fn a_touchpad_scrolls_as_ghostty_gtk_does_times_the_multiplier() {
    assert_eq!(scroll_factor(2.0, true, 1.5), 30.0);
    assert_eq!(scroll_factor(1.0, true, 1.0), 10.0);
    assert_eq!(scroll_factor(2.0, false, 1.5), 2.0);
    assert_eq!(scroll_factor(1.25, false, 3.0), 1.25);
}

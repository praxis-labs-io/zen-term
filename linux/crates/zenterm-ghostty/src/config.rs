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
    /// The space between the widget's edge and the grid on every side, in points.
    pub padding_points: u32,
}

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
            padding_points: 2,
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
        let padding = self.padding_points;
        let _ = writeln!(text, "window-padding-x = {padding}");
        let _ = writeln!(text, "window-padding-y = {padding}");
        text
    }
}

// Ghostty turns padding points into pixels at 96 dpi times the content scale, on each of two sides.
pub(crate) fn padding_px(points: u32, scale: f64) -> u32 {
    2 * (f64::from(points) * 96.0 * scale / 72.0).round() as u32
}

pub(crate) fn fit_cells(pixels: u32, padding: u32, cell: u32) -> u16 {
    let cells = pixels.saturating_sub(padding) / cell.max(1);
    cells.clamp(1, u32::from(u16::MAX)) as u16
}

#[test]
fn config_text_names_only_what_is_set() {
    assert_eq!(
        SurfaceConfig::default().text(),
        "window-padding-x = 2\nwindow-padding-y = 2\n"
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
        padding_points: 0,
    };
    assert_eq!(
        config.text(),
        "font-family = \"JetBrains Monobackground = #000000\"\n\
         font-size = 13.5\n\
         background = #161b26\n\
         foreground = #ffffff\n\
         cursor-color = #010203\n\
         selection-background = #040506\n\
         palette = 0=#000000\n\
         palette = 1=#f2707a\n\
         window-padding-x = 0\n\
         window-padding-y = 0\n"
    );
}

#[test]
fn fit_leaves_room_for_padding_on_both_sides() {
    assert_eq!(padding_px(2, 1.0), 6);
    assert_eq!(padding_px(2, 1.5), 8);
    assert_eq!(padding_px(2, 2.0), 10);
    assert_eq!(padding_px(0, 2.0), 0);
    assert_eq!(fit_cells(726, 6, 9), 80);
    assert_eq!(fit_cells(725, 6, 9), 79);
    assert_eq!(fit_cells(4, 6, 9), 1);
    assert_eq!(fit_cells(1000, 6, 0), 994);
    assert_eq!(fit_cells(u32::MAX, 0, 1), u16::MAX);
}

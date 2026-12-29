use serde_json::{Map, Value, json};

/// An sRGB color as red, green and blue.
pub type Color = [u8; 3];

/// How the viewer draws: the server answers a program's color and cell-size queries from it.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ViewerDisplay {
    pub background: Option<Color>,
    pub foreground: Option<Color>,
    pub cursor: Option<Color>,
    /// Cell width and height in pixels.
    pub cell: Option<(u32, u32)>,
    /// Palette colors from index 0; the server keeps its built-in colors past the last one.
    pub palette: Vec<Color>,
}

fn hex(color: Color) -> Value {
    Value::String(format!("#{:02x}{:02x}{:02x}", color[0], color[1], color[2]))
}

impl ViewerDisplay {
    pub(crate) fn json(&self) -> Value {
        let mut out = Map::new();
        for (key, color) in [
            ("bg", self.background),
            ("fg", self.foreground),
            ("cursor", self.cursor),
        ] {
            if let Some(color) = color {
                out.insert(key.to_string(), hex(color));
            }
        }
        if let Some((width, height)) = self.cell.filter(|cell| cell.0 > 0 && cell.1 > 0) {
            out.insert("cell".to_string(), json!([width, height]));
        }
        if !self.palette.is_empty() {
            let palette = self.palette.iter().take(256).copied().map(hex).collect();
            out.insert("palette".to_string(), Value::Array(palette));
        }
        Value::Object(out)
    }
}

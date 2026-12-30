// Outlines a stroked Lucide icon into filled shapes, because GTK's symbolic icon loader fills every shape and drops its stroke.

#[derive(Clone, Copy, Debug, PartialEq)]
struct Point {
    x: f64,
    y: f64,
}

impl Point {
    fn new(x: f64, y: f64) -> Self {
        Self { x, y }
    }
    fn add(self, o: Point) -> Point {
        Point::new(self.x + o.x, self.y + o.y)
    }
    fn sub(self, o: Point) -> Point {
        Point::new(self.x - o.x, self.y - o.y)
    }
    fn scale(self, k: f64) -> Point {
        Point::new(self.x * k, self.y * k)
    }
    fn len(self) -> f64 {
        self.x.hypot(self.y)
    }
}

#[derive(Debug, PartialEq)]
enum Segment {
    Line(Point, Point),
    Arc {
        from: Point,
        to: Point,
        center: Point,
        radius: f64,
        large: bool,
        sweep: bool,
    },
}

impl Segment {
    fn ends(&self) -> [Point; 2] {
        match *self {
            Segment::Line(a, b) => [a, b],
            Segment::Arc { from, to, .. } => [from, to],
        }
    }
}

/// Returns `svg`, a stroked 24 by 24 icon, as one filled `currentColor` path that covers the same pixels with round caps and joins.
/// Panics on a path command other than M, L, H, V, A, C, S, Q, T and Z, a rotated arc, or an icon with no `stroke-width`.
/// Draws `path`, `rect`, `circle`, `ellipse`, `line` and `polyline` elements.
pub fn outline(svg: &str) -> String {
    let half = attr(svg_root(svg), "stroke-width")
        .and_then(|w| w.parse::<f64>().ok())
        .expect("icon sets stroke-width on its root")
        / 2.;
    let mut segments = Vec::new();
    for element in svg.split('<').skip(1) {
        let name = element
            .split(|c: char| c.is_whitespace() || c == '/' || c == '>')
            .next()
            .unwrap_or("");
        let number = |key| {
            attr(element, key)
                .and_then(|v| v.parse::<f64>().ok())
                .unwrap_or(0.)
        };
        match name {
            "path" => segments.extend(path_segments(attr(element, "d").expect("path has d"))),
            "rect" => segments.extend(path_segments(&rect_path(
                number("x"),
                number("y"),
                number("width"),
                number("height"),
                number("rx"),
            ))),
            "line" => segments.extend(path_segments(&format!(
                "M{} {}L{} {}",
                number("x1"),
                number("y1"),
                number("x2"),
                number("y2")
            ))),
            "polyline" => segments.extend(path_segments(&format!(
                "M{}",
                attr(element, "points").expect("polyline has points")
            ))),
            "ellipse" => {
                let (cx, cy, rx, ry) = (number("cx"), number("cy"), number("rx"), number("ry"));
                segments.extend(path_segments(&format!(
                    "M{} {cy}A{rx} {ry} 0 0 1 {} {cy}A{rx} {ry} 0 0 1 {} {cy}",
                    cx - rx,
                    cx + rx,
                    cx - rx
                )))
            }
            "circle" => {
                let (cx, cy, r) = (number("cx"), number("cy"), number("r"));
                segments.extend(path_segments(&format!(
                    "M{} {cy}A{r} {r} 0 0 1 {} {cy}A{r} {r} 0 0 1 {} {cy}",
                    cx - r,
                    cx + r,
                    cx - r
                )))
            }
            "svg" | "" => {}
            comment if comment.starts_with(['!', '?']) => {}
            other => panic!("icon outline has no shape for <{other}>"),
        }
    }
    let mut shapes: Vec<String> = segments.iter().map(|s| body(s, half)).collect();
    let mut joints: Vec<Point> = Vec::new();
    for point in segments.iter().flat_map(Segment::ends) {
        if !joints.iter().any(|j| j.sub(point).len() < 1e-6) {
            joints.push(point)
        }
    }
    shapes.extend(joints.into_iter().map(|p| disc(p, half)));
    format!(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\"><path fill=\"currentColor\" d=\"{}\"/></svg>\n",
        shapes.concat()
    )
}

fn svg_root(svg: &str) -> &str {
    let start = svg.find("<svg").expect("an svg element");
    &svg[start..start + svg[start..].find('>').expect("a closed svg tag")]
}

fn attr<'a>(element: &'a str, key: &str) -> Option<&'a str> {
    let tag = &element[..element.find('>').unwrap_or(element.len())];
    let needle = format!("{key}=\"");
    let (at, _) = tag
        .match_indices(&needle)
        .find(|&(at, _)| tag[..at].ends_with(char::is_whitespace))?;
    let start = at + needle.len();
    Some(&tag[start..start + tag[start..].find('"')?])
}

fn rect_path(x: f64, y: f64, w: f64, h: f64, r: f64) -> String {
    let (right, bottom) = (x + w, y + h);
    format!(
        "M{} {y}H{}A{r} {r} 0 0 1 {right} {}V{}A{r} {r} 0 0 1 {} {bottom}H{}A{r} {r} 0 0 1 {x} {}V{}A{r} {r} 0 0 1 {} {y}Z",
        x + r,
        right - r,
        y + r,
        bottom - r,
        right - r,
        x + r,
        bottom - r,
        y + r,
        x + r
    )
}

struct Tokens<'a> {
    rest: &'a str,
}

impl Tokens<'_> {
    fn skip_separators(&mut self) {
        self.rest = self
            .rest
            .trim_start_matches(|c: char| c.is_whitespace() || c == ',');
    }
    fn command(&mut self) -> Option<char> {
        self.skip_separators();
        let c = self.rest.chars().next()?;
        if c.is_ascii_alphabetic() {
            self.rest = &self.rest[1..];
            Some(c)
        } else {
            None
        }
    }
    fn has_number(&mut self) -> bool {
        self.skip_separators();
        self.rest
            .starts_with(|c: char| c.is_ascii_digit() || c == '-' || c == '.' || c == '+')
    }
    fn number(&mut self) -> f64 {
        self.skip_separators();
        let bytes = self.rest.as_bytes();
        let mut end = usize::from(matches!(bytes.first(), Some(b'-' | b'+')));
        let mut dot = false;
        while let Some(&b) = bytes.get(end) {
            match b {
                b'0'..=b'9' => {}
                b'.' if !dot => dot = true,
                _ => break,
            }
            end += 1
        }
        let (text, rest) = self.rest.split_at(end);
        self.rest = rest;
        text.parse()
            .unwrap_or_else(|_| panic!("a number in a path, at {text:?}"))
    }
    fn flag(&mut self) -> bool {
        self.skip_separators();
        let flag = self.rest.starts_with('1');
        assert!(
            flag || self.rest.starts_with('0'),
            "an arc flag in a path, at {:?}",
            self.rest
        );
        self.rest = &self.rest[1..];
        flag
    }
}

fn path_segments(d: &str) -> Vec<Segment> {
    let mut tokens = Tokens { rest: d };
    let mut segments = Vec::new();
    let (mut at, mut start) = (Point::new(0., 0.), Point::new(0., 0.));
    let mut handle: Option<(bool, Point)> = None;
    let mut command = tokens.command().expect("a path starts with a command");
    loop {
        let relative = command.is_ascii_lowercase();
        let origin = if relative { at } else { Point::new(0., 0.) };
        let previous = handle.take();
        match command.to_ascii_uppercase() {
            'M' => {
                at = origin.add(Point::new(tokens.number(), tokens.number()));
                start = at;
                command = if relative { 'l' } else { 'L' };
            }
            'L' => {
                let to = origin.add(Point::new(tokens.number(), tokens.number()));
                segments.push(Segment::Line(at, to));
                at = to
            }
            'H' => {
                let x = tokens.number() + if relative { at.x } else { 0. };
                let to = Point::new(x, at.y);
                segments.push(Segment::Line(at, to));
                at = to
            }
            'V' => {
                let y = tokens.number() + if relative { at.y } else { 0. };
                let to = Point::new(at.x, y);
                segments.push(Segment::Line(at, to));
                at = to
            }
            'A' => {
                let (rx, ry) = (tokens.number(), tokens.number());
                let rotation = tokens.number();
                assert!(rotation == 0., "an arc rotated {rotation} degrees");
                let (large, sweep) = (tokens.flag(), tokens.flag());
                let to = origin.add(Point::new(tokens.number(), tokens.number()));
                if (rx - ry).abs() < 1e-9 {
                    segments.push(arc(at, to, rx, large, sweep))
                } else {
                    segments.extend(elliptical_arc(at, to, rx, ry, large, sweep))
                }
                at = to
            }
            kind @ ('C' | 'S' | 'Q' | 'T') => {
                let quadratic = matches!(kind, 'Q' | 'T');
                let reflected = previous
                    .filter(|&(was_quadratic, _)| was_quadratic == quadratic)
                    .map_or(at, |(_, h)| at.add(at.sub(h)));
                let mut point = || origin.add(Point::new(tokens.number(), tokens.number()));
                let first = if matches!(kind, 'C' | 'Q') {
                    point()
                } else {
                    reflected
                };
                let second = if quadratic { first } else { point() };
                let to = point();
                let controls = if quadratic {
                    let lift = |end: Point| end.add(first.sub(end).scale(2. / 3.));
                    [lift(at), lift(to)]
                } else {
                    [first, second]
                };
                segments.extend(cubic([at, controls[0], controls[1], to]));
                handle = Some((quadratic, second));
                at = to
            }
            'Z' => {
                segments.push(Segment::Line(at, start));
                at = start
            }
            other => panic!("path command {other} is not supported"),
        }
        if command.eq_ignore_ascii_case(&'Z') || !tokens.has_number() {
            match tokens.command() {
                Some(next) => command = next,
                None => break,
            }
        }
    }
    segments.retain(|s| {
        let [a, b] = s.ends();
        a.sub(b).len() > 1e-9
    });
    segments
}

fn arc(from: Point, to: Point, radius: f64, large: bool, sweep: bool) -> Segment {
    let half_chord = from.sub(to).scale(0.5);
    let distance = half_chord.len();
    let radius = radius.max(distance);
    let sign = if large == sweep { -1. } else { 1. };
    let k = sign * ((radius * radius - distance * distance).max(0.) / (distance * distance)).sqrt();
    let center = Point::new(k * half_chord.y, -k * half_chord.x).add(from.add(to).scale(0.5));
    Segment::Arc {
        from,
        to,
        center,
        radius,
        large,
        sweep,
    }
}

// An offset curve is no curve, so a cubic, and a quadratic raised to one, draws as short chords, each joined by a round disc, as an elliptical arc does.
const CUBIC_CHORDS: usize = 16;

fn cubic([p0, p1, p2, p3]: [Point; 4]) -> Vec<Segment> {
    let at = |i: usize| match i {
        0 => p0,
        CUBIC_CHORDS => p3,
        i => {
            let t = i as f64 / CUBIC_CHORDS as f64;
            let u = 1. - t;
            p0.scale(u * u * u)
                .add(p1.scale(3. * u * u * t))
                .add(p2.scale(3. * u * t * t))
                .add(p3.scale(t * t * t))
        }
    };
    (0..CUBIC_CHORDS)
        .map(|i| Segment::Line(at(i), at(i + 1)))
        .collect()
}

// An offset ellipse is no ellipse, so an elliptical arc draws as short chords, each joined by a round disc.
const ELLIPSE_CHORDS_PER_HALF_TURN: f64 = 32.;

fn elliptical_arc(
    from: Point,
    to: Point,
    rx: f64,
    ry: f64,
    large: bool,
    sweep: bool,
) -> Vec<Segment> {
    let mid = from.sub(to).scale(0.5);
    let reach = (mid.x * mid.x / (rx * rx) + mid.y * mid.y / (ry * ry))
        .sqrt()
        .max(1.);
    let (rx, ry) = (rx * reach, ry * reach);
    let (xx, yy) = (rx * rx * mid.y * mid.y, ry * ry * mid.x * mid.x);
    let sign = if large == sweep { -1. } else { 1. };
    let k = sign * ((rx * rx * ry * ry - xx - yy).max(0.) / (xx + yy)).sqrt();
    let offset = Point::new(k * rx * mid.y / ry, -k * ry * mid.x / rx);
    let center = offset.add(from.add(to).scale(0.5));
    let angle = |p: Point| ((p.y - center.y) / ry).atan2((p.x - center.x) / rx);
    let start = angle(from);
    let mut turn = angle(to) - start;
    if sweep && turn < 0. {
        turn += std::f64::consts::TAU
    } else if !sweep && turn > 0. {
        turn -= std::f64::consts::TAU
    }
    let chords = (turn.abs() / std::f64::consts::PI * ELLIPSE_CHORDS_PER_HALF_TURN).ceil() as usize;
    let at = |i: usize| match i {
        0 => from,
        i if i == chords => to,
        i => {
            let t = start + turn * i as f64 / chords as f64;
            Point::new(center.x + rx * t.cos(), center.y + ry * t.sin())
        }
    };
    (0..chords)
        .map(|i| Segment::Line(at(i), at(i + 1)))
        .collect()
}

fn num(v: f64) -> String {
    let text = format!("{v:.3}");
    let text = text.trim_end_matches('0').trim_end_matches('.');
    if text == "-0" {
        "0".into()
    } else {
        text.into()
    }
}

fn pt(p: Point) -> String {
    format!("{} {}", num(p.x), num(p.y))
}

// Every shape winds the way an arc with sweep flag 0 turns, so their union fills under the nonzero rule.
fn body(segment: &Segment, half: f64) -> String {
    match *segment {
        Segment::Line(a, b) => {
            let direction = b.sub(a);
            let normal = Point::new(-direction.y, direction.x).scale(half / direction.len());
            format!(
                "M{}L{}L{}L{}Z",
                pt(a.add(normal)),
                pt(b.add(normal)),
                pt(b.sub(normal)),
                pt(a.sub(normal))
            )
        }
        Segment::Arc {
            from,
            to,
            center,
            radius,
            large,
            sweep,
        } => {
            let toward = |p: Point, d: f64| p.add(p.sub(center).scale(d / radius));
            let (outer, inner) = (radius + half, radius - half);
            let (l, s, back) = (u8::from(large), u8::from(sweep), u8::from(!sweep));
            let (o, i) = (num(outer), num(inner.max(0.)));
            let [outer_from, outer_to] = [from, to].map(|p| pt(toward(p, half)));
            let [inner_from, inner_to] = [from, to].map(|p| pt(toward(p, -half)));
            if sweep {
                format!(
                    "M{inner_from}A{i} {i} 0 {l} {s} {inner_to}L{outer_to}A{o} {o} 0 {l} {back} {outer_from}Z"
                )
            } else {
                format!(
                    "M{outer_from}A{o} {o} 0 {l} {s} {outer_to}L{inner_to}A{i} {i} 0 {l} {back} {inner_from}Z"
                )
            }
        }
    }
}

fn disc(c: Point, r: f64) -> String {
    format!(
        "M{}A{r} {r} 0 1 0 {}A{r} {r} 0 1 0 {}Z",
        pt(Point::new(c.x - r, c.y)),
        pt(Point::new(c.x + r, c.y)),
        pt(Point::new(c.x - r, c.y)),
        r = num(r)
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lucide(body: &str) -> String {
        format!(
            "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\">{body}</svg>"
        )
    }

    #[test]
    fn a_line_becomes_a_band_with_a_disc_on_each_end() {
        assert_eq!(
            outline(&lucide("<path d=\"M5 12h14\"/>")),
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\">\
             <path fill=\"currentColor\" d=\"M5 13L19 13L19 11L5 11Z\
             M4 12A1 1 0 1 0 6 12A1 1 0 1 0 4 12Z\
             M18 12A1 1 0 1 0 20 12A1 1 0 1 0 18 12Z\"/></svg>\n"
        );
    }

    #[test]
    #[should_panic(expected = "no shape for <polygon>")]
    fn a_shape_it_cannot_outline_fails_the_build() {
        outline(&lucide("<polygon points=\"5 5 19 5 12 19\"/>"));
    }

    #[test]
    fn compact_numbers_and_flags_parse_as_lucide_writes_them() {
        assert_eq!(
            path_segments("M10 4a2 2 0 01-1.69-.9"),
            vec![arc(
                Point::new(10., 4.),
                Point::new(8.31, 3.1),
                2.,
                false,
                true
            )]
        );
    }

    #[test]
    fn an_arc_finds_the_center_its_flags_pick() {
        let Segment::Arc { center, .. } =
            arc(Point::new(20., 6.), Point::new(22., 8.), 2., false, true)
        else {
            unreachable!()
        };
        assert!(center.sub(Point::new(20., 8.)).len() < 1e-9, "{center:?}");
        let Segment::Arc { center, .. } =
            arc(Point::new(20., 6.), Point::new(22., 8.), 2., false, false)
        else {
            unreachable!()
        };
        assert!(center.sub(Point::new(22., 6.)).len() < 1e-9, "{center:?}");
    }

    #[test]
    fn an_arc_band_spans_the_stroke_on_both_sides_of_its_radius() {
        let band = body(
            &arc(Point::new(20., 6.), Point::new(22., 8.), 2., false, true),
            1.,
        );
        assert_eq!(band, "M20 7A1 1 0 0 1 21 8L23 8A3 3 0 0 0 20 5Z");
    }

    #[test]
    fn a_rounded_rect_closes_into_four_sides_and_four_corners() {
        let segments = path_segments(&rect_path(3., 3., 18., 18., 2.));
        assert_eq!(segments.len(), 8);
        assert_eq!(segments.first().unwrap().ends()[0], Point::new(5., 3.));
        assert_eq!(segments.last().unwrap().ends()[1], Point::new(5., 3.));
    }

    #[test]
    fn a_line_and_a_polyline_outline_as_the_paths_they_draw() {
        assert_eq!(
            outline(&lucide("<line x1=\"12\" x2=\"20\" y1=\"19\" y2=\"19\" />")),
            outline(&lucide("<path d=\"M12 19L20 19\"/>"))
        );
        assert_eq!(
            outline(&lucide("<polyline points=\"4 17 10 11 4 5\" />")),
            outline(&lucide("<path d=\"M4 17L10 11L4 5\"/>"))
        );
    }

    #[test]
    fn an_elliptical_arc_runs_along_its_ellipse_through_the_side_its_flags_pick() {
        let segments = path_segments("M3 19A9 3 0 0 0 21 19");
        let points: Vec<Point> = segments.iter().flat_map(Segment::ends).collect();
        for p in &points {
            let on = ((p.x - 12.) / 9.).powi(2) + ((p.y - 19.) / 3.).powi(2);
            assert!((on - 1.).abs() < 1e-9, "{p:?} is off the ellipse");
        }
        let lowest = points.iter().map(|p| p.y).fold(f64::MIN, f64::max);
        assert!((lowest - 22.).abs() < 1e-9);
        assert_eq!(segments.len(), 32);
    }

    #[test]
    fn an_ellipse_outlines_as_the_two_arcs_it_draws() {
        assert_eq!(
            outline(&lucide("<ellipse cx=\"12\" cy=\"5\" rx=\"9\" ry=\"3\" />")),
            outline(&lucide("<path d=\"M3 5A9 3 0 0 1 21 5A9 3 0 0 1 3 5\"/>"))
        );
    }

    #[test]
    fn a_quadratic_runs_as_the_cubic_it_raises_to() {
        assert_eq!(
            path_segments("M0 0Q3 3 6 0T12 0"),
            path_segments("M0 0C2 2 4 2 6 0C8 -2 10 -2 12 0")
        );
    }

    #[test]
    fn a_cubic_runs_from_its_start_to_its_end_through_its_midpoint() {
        let segments = path_segments("M4 16c-1.1 0-2-.9-2-2");
        let points: Vec<Point> = segments.iter().flat_map(Segment::ends).collect();
        assert_eq!(points.first(), Some(&Point::new(4., 16.)));
        assert!(points.last().unwrap().sub(Point::new(2., 14.)).len() < 1e-9);
        let mid = segments[CUBIC_CHORDS / 2 - 1].ends()[1];
        assert!(mid.sub(Point::new(2.5875, 15.4125)).len() < 1e-9, "{mid:?}");
        assert_eq!(segments.len(), CUBIC_CHORDS);
    }

    #[test]
    fn a_smooth_cubic_reflects_the_last_handle_through_its_start() {
        assert_eq!(
            path_segments("M0 0C0 1 1 2 2 2S4 3 4 4"),
            path_segments("M0 0C0 1 1 2 2 2C3 2 4 3 4 4")
        );
    }
}

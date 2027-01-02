use super::{
    brand::Brand,
    chip,
    notices::{TRAVEL, tone},
};
use gtk4::{gdk, glib, prelude::*};
use std::time::Duration;
use zenterm_core::{
    config::{GeneralConfig, ReduceMotion},
    notices::NoticeVariant,
    theme::{
        ChromeTheme, FillLevel, InkLevel, ShadowTier, StructuralFill, ThemeAppearance,
        theme_appearance,
    },
    tokens::{
        Border, Height, Icon, IconBadgeSize, Radius, SECTION_LABEL, Spacing, TypeRole, Weight,
        motion::Motion,
    },
};

// `StateDot.diameter` on the Mac: the attention dot on a sidebar or header row.
pub(super) const DOT: i32 = 6;
// GTK draws the window's CSD shadow before the blur request, which would then copy and blur that shadow on every frame.
const BLURRED_WINDOW_SHADOW: &str = "box-shadow:none;";
// GTK 4.20 added this setting, so it is set by name: an older GTK has none, and pages there follow the desktop.
const COLOR_SCHEME: &str = "gtk-interface-color-scheme";

/// An icon button's hit area and glyph, as the Mac's `IconButton` callers size them.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum IconButtonSize {
    /// A pane header's controls: `Height.xs` around an `Icon.xs` glyph.
    Xs,
    /// The toolbar, the sidebar footer and the sidebar's add buttons: `Height.sm` around an `Icon.sm` glyph.
    Sm,
}

impl IconButtonSize {
    pub const ALL: [IconButtonSize; 2] = [Self::Xs, Self::Sm];

    pub const fn class(self) -> &'static str {
        match self {
            Self::Xs => "xs",
            Self::Sm => "sm",
        }
    }

    pub const fn side(self) -> i32 {
        match self {
            Self::Xs => Height::XS,
            Self::Sm => Height::SM,
        }
    }

    pub const fn point(self) -> i32 {
        match self {
            Self::Xs => Icon::XS,
            Self::Sm => Icon::SM,
        }
    }

    /// The side of the Lucide box that draws the Mac glyph's mark.
    pub const fn glyph_box(self) -> i32 {
        Icon::lucide_box(self.point())
    }

    fn rule(self, scope: &str) -> String {
        let (class, side, glyph) = (self.class(), self.side(), self.glyph_box());
        format!(
            ".{scope} button.icon.{class} {{min-width:{side}px;min-height:{side}px;-gtk-icon-size:{glyph}px;}}\n"
        )
    }
}

/// A window's stylesheet, installed on its display and scoped to the window's class.
pub struct Style {
    provider: gtk4::CssProvider,
    scope: String,
}

impl Style {
    pub fn install(display: &gdk::Display, scope: String) -> Self {
        let provider = gtk4::CssProvider::new();
        gtk4::style_context_add_provider_for_display(
            display,
            &provider,
            gtk4::STYLE_PROVIDER_PRIORITY_APPLICATION,
        );
        Self { provider, scope }
    }

    pub fn apply(&self, theme: &ChromeTheme, config: &GeneralConfig, requests_blur: bool) {
        self.provider
            .load_from_string(&stylesheet(theme, config, &self.scope, requests_blur));
        hold_appearance(theme);
    }

    pub fn uninstall(&self, display: &gdk::Display) {
        gtk4::style_context_remove_provider_for_display(display, &self.provider);
    }
}

// The light or dark a page's `prefers-color-scheme` reads, as the Mac sets `NSApp.appearance`.
fn hold_appearance(theme: &ChromeTheme) {
    let Some(settings) = gtk4::Settings::default() else {
        return;
    };
    let Some(spec) = settings.find_property(COLOR_SCHEME) else {
        return;
    };
    match theme_appearance(&theme.background.hex()) {
        ThemeAppearance::System => settings.reset_property(COLOR_SCHEME),
        ThemeAppearance::Light => {
            let light = glib::EnumClass::with_type(spec.value_type())
                .and_then(|schemes| schemes.to_value_by_nick("light"));
            if let Some(light) = light {
                settings.set_property_from_value(COLOR_SCHEME, &light)
            }
        }
    }
}

/// Whether the window asks the compositor to blur the desktop behind it: the shell is see-through and both GTK and the
/// compositor can blur.
pub fn requests_blur(config: &GeneralConfig, blur_available: bool) -> bool {
    config.backdrop_alpha < 1.0 && blur_available
}

pub fn stylesheet(
    theme: &ChromeTheme,
    config: &GeneralConfig,
    scope: &str,
    requests_blur: bool,
) -> String {
    let shell = theme.frame.with_alpha(config.backdrop_alpha).css();
    let window_shadow = if requests_blur {
        BLURRED_WINDOW_SHADOW
    } else {
        ""
    };
    let pane = theme.background.with_alpha(config.background_alpha).css();
    let float_fill = if config.background_alpha < 1.0 {
        format!("background:{};", theme.background.with_alpha(1.0).css())
    } else {
        String::new()
    };
    let accent = theme.accent.hex();
    let on_accent = theme.on_accent.hex();
    let [working, done, blocked, refusal] =
        [theme.working, theme.done, theme.blocked, theme.destructive].map(|color| color.hex());
    let [landing, refused] = [theme.accent, theme.destructive]
        .map(|role| theme.tint(role, ChromeTheme::BADGE_TINT).css());
    let [faint, muted, subtle, normal] = InkLevel::ALL.map(|l| theme.ink(l).css());
    let ring = theme.focus_ring().css();
    let [rest, hover, active] = FillLevel::ALL.map(|l| theme.fill(l).css());
    let focused_current = theme.fill_over(FillLevel::Hover, FillLevel::Active).css();
    let edge = theme.structural(StructuralFill::Border).css();
    let line = theme.structural(StructuralFill::Hairline).css();
    let [overlay, modal] =
        [ShadowTier::Overlay, ShadowTier::Modal].map(|tier| theme.raised(tier).hex());
    let [overlay_shadow, float_shadow, modal_shadow] =
        ShadowTier::ALL.map(|tier| theme.shadow(tier).css());
    let [body, small, caption] =
        [TypeRole::Body, TypeRole::Small, TypeRole::Caption].map(TypeRole::size);
    let label = SECTION_LABEL.1.css();
    let (title, regular) = (TypeRole::Title.size(), TypeRole::Body.weight().css());
    let (xs, lg, inset) = (Height::XS, Height::LG, Spacing::CONTROL_INSET);
    let (s12, s20) = (Spacing::S12, Spacing::S20);
    let nav_gap = Spacing::NAV_SECTION_GAP;
    let (modal_top, modal_side) = (Spacing::MODAL_INSETS.top, Spacing::MODAL_INSETS.left);
    let ease = format!(
        "background-color {}ms {}",
        Motion::FADE.as_millis(),
        Motion::EASE_OUT_TIMING.css()
    );
    let fill_ease = if config.reduce_motion == ReduceMotion::On {
        "none".into()
    } else {
        ease
    };
    let (search_row, footer) = (
        crate::features::palette::palette::SEARCH_ROW_HEIGHT,
        crate::features::palette::palette::FOOTER_HEIGHT,
    );
    let heading = Height::SM - Spacing::S4;
    let [s2, s4, s6, s8, s16] = [
        Spacing::S2,
        Spacing::S4,
        Spacing::S6,
        Spacing::S8,
        Spacing::S16,
    ];
    let (sm, control) = (Height::SM, Height::CONTROL);
    let (radius, surface, inline) = (Radius::CONTROL, Radius::SURFACE, Radius::INLINE);
    let (border, focus) = (Border::WIDTH, Border::PANE_FOCUS);
    let halo = Border::PANE_FOCUS - Border::WIDTH;
    let (keycap_glyph, search_glyph) = (Icon::lucide_box(Icon::XS), Icon::lucide_box(Icon::MD));
    let (strip_inset, pane_padding) = (Spacing::S8, Spacing::S10);
    let (header_top, header_side) = (strip_inset - border, pane_padding.max(strip_inset) - border);
    let (page_top, page_side) = (pane_padding.max(strip_inset), pane_padding - border);
    let (rule_width, rule_height, rule) = (
        Border::WIDTH,
        Spacing::S12,
        theme.structural(StructuralFill::Divider).css(),
    );
    let icon_sizes: String = IconButtonSize::ALL.map(|size| size.rule(scope)).concat();
    let tile_glyph = IconButtonSize::Sm.glyph_box();
    let tip_weight = Weight::Medium.css();
    let pane_name = Weight::Medium.css();
    let dot = DOT;
    let xl = Height::XL;
    let dot_radius = Radius::capsule(f64::from(DOT));
    let chips = chip_rules(theme, config, scope);
    let notices = notice_rules(theme, config, scope);
    let page_fill = theme.background.with_alpha(1.0).css();
    let (address_glyph, title_weight) =
        (Icon::lucide_box(Icon::XS), TypeRole::Title.weight().css());
    format!(
        r#"
.{scope} {{background:none;{window_shadow}color:{normal};font-size:{body}px;}}
.{scope} .shell {{background:{shell};}}
.{scope} .rail .section {{color:{subtle};font-size:{caption}px;font-weight:{label};}}
.{scope} .rail .heading {{min-height:{control}px;padding-left:{inset}px;}}
.{scope} .rail .heading.machine {{padding-top:{s4}px;margin-top:{s4}px;}}
.{scope} .rail .heading.machine.first {{padding-top:0;margin-top:0;}}
.{scope} .rail .heading.machine .section, .{scope} .rail .heading.offline .section {{color:{faint};}}
.{scope} .rail .heading.agents {{margin-top:{nav_gap}px;}}
.{scope} .rail .menu-title {{color:{muted};font-size:{caption}px;font-weight:{label};padding:0 {s8}px;}}
.{scope} .rail .place {{color:{muted};font-size:{caption}px;}}
.{scope} .rail .tiles {{margin-bottom:{s12}px;}}
.{scope} .bar {{min-height:{control}px;}}
.{scope} button {{background:none; color:{subtle}; border:none; box-shadow:none; text-shadow:none; -gtk-icon-filter:none; transition:{fill_ease}; padding:0 {s8}px; min-width:{s16}px; min-height:{sm}px; border-radius:{radius}px; font-size:{small}px;}}
.{scope} button:focus-visible {{outline:none;box-shadow:inset 0 0 0 {border}px {ring};}}
.{scope} image {{-gtk-icon-filter:none;}}
.{scope} button.icon {{padding:0;transition:{fill_ease};}}
.{scope} .rail button.row {{min-height:{control}px;padding:0 {inset}px;font-size:{body}px;color:{subtle};}}
.{scope} .rail button.row.current {{color:{normal};}}
.{scope} .rail button.row.offline {{color:{faint};}}
.{scope} .rail button.agent.shown {{color:{normal};}}
{icon_sizes}.{scope} .rail button.agent.tall {{padding:{s6}px {inset}px;}}
.{scope} .rail button.tile {{background:{rest};color:{subtle};padding:0;min-width:0;}}
.{scope} .rail button.tile.plain {{min-height:{lg}px;}}
.{scope} .rail button.tile.titled {{min-height:{xl}px;}}
.{scope} .rail button.tile image {{-gtk-icon-size:{tile_glyph}px;}}
.{scope} .rail button.tile .title {{font-size:{small}px;}}
.{scope} .rail button.tile.offline, .{scope} .rail button.tile:disabled {{color:{faint};}}
.{scope} .rail .dot.corner {{margin:{s4}px;}}
.{scope} button.current, .{scope} .rail button.tile.current {{background:{active};color:{normal};}}
.{scope} button:hover, .{scope} button:active, .{scope} .rail button.tile:hover {{background:{hover};color:{normal};}}
.{scope} button.icon.current {{background:{active};color:{normal};}}
.{scope} .rail button.cursor {{background:{hover};}}
.{scope} .rail button.row:focus-visible, .{scope} .rail button.agent:focus-visible {{background:{hover};box-shadow:none;}}
.{scope} .rail button.row.current:focus-visible {{background:{focused_current};}}
.{scope} .rail button.cursor.current {{background:{focused_current};}}
.{scope} button:disabled, .{scope} image:disabled {{color:{faint};-gtk-icon-filter:none;}}
.{scope} button:disabled {{background:{rest};}}
.{scope} button.icon:disabled {{background:none;}}
.{scope} tooltip {{background:{overlay};color:{normal};box-shadow:none;border:{border}px solid {line};border-radius:{radius}px;background-clip:border-box;padding:{s4}px;font-size:{caption}px;font-weight:{tip_weight};}}
.{scope} tooltip > box > label, .{scope} tooltip label.tip {{padding:0 {s6}px;}}
.{scope} popover contents {{background:{overlay};color:{normal};box-shadow:{overlay_shadow};border:{border}px solid {line};border-radius:{surface}px;padding:{s4}px;}}
.{scope} popover button {{color:{normal};min-height:{control}px;}}
.{scope} .pane {{background:{pane};border:{border}px solid {line};border-radius:{surface}px;}}
.{scope} .pane.focused {{border-color:{accent};box-shadow:0 0 0 {halo}px {accent};}}
.{scope} .pane.scratch {{{float_fill}box-shadow:{float_shadow};}}
.{scope} .header {{min-height:{xs}px;margin:{header_top}px {header_side}px 0 {header_side}px;font-size:{small}px;}}
.{scope} .bar .rule {{min-width:{rule_width}px;min-height:{rule_height}px;margin:0 {s4}px;background:{rule};}}
.{scope} .header, .{scope} .header button, .{scope} .caption {{color:{muted};}}
.{scope} .header .name {{font-weight:{pane_name};}}
.{scope} .header .pill {{background:{rest};border-radius:{radius}px;min-height:{xs}px;padding:0 {s6}px;transition:{fill_ease};}}
.{scope} .header .pill:hover {{background:{hover};}}
.{scope} .header .pill.editing {{background:{active};box-shadow:inset 0 0 0 {border}px {ring};}}
.{scope} .header .pill label.address {{color:{faint};}}
.{scope} .header .pill .glyph {{-gtk-icon-size:{address_glyph}px;color:{subtle};margin-right:{s4}px;}}
.{scope} .header .pill .badge {{font-size:{caption}px;margin-left:{s6}px;}}
.{scope} .header .pill entry {{background:none;border:none;box-shadow:none;outline:none;min-height:0;padding:0;font-size:{small}px;color:{normal};}}
.{scope} .page {{margin:{page_top}px {page_side}px {page_side}px {page_side}px;border-radius:{radius}px;}}
.{scope} .page-failure {{background:{page_fill};}}
.{scope} .page-failure .title {{color:{normal};font-size:{title}px;font-weight:{title_weight};}}
.{scope} .page-failure .message {{color:{muted};font-size:{small}px;}}
.{scope} .header button:hover {{color:{normal};}}
.{scope} .divider:hover {{background:{hover};}}
.{scope} entry {{background:{rest};color:{normal};caret-color:{accent};border-color:{edge};min-height:{sm}px;}}
.{scope} entry placeholder {{color:{muted};opacity:1;font-style:normal;}}
.{scope} .dot {{min-width:{dot}px;min-height:{dot}px;border-radius:{dot_radius}px;}}
.{scope} .header .dot {{margin:0 {s4}px;}}
.{scope} .dot.working {{background:{working};}}
.{scope} .spinner {{color:{accent};}}
.{scope} .spinner.working {{color:{working};}}
.{scope} .dot.done {{background:{done};}}
.{scope} .dot.blocked {{background:{blocked};}}
.{scope} .dot.live {{background:{accent};}}
.{scope} .dot.idle {{background:{muted};}}
.{scope} :drop(active) {{box-shadow:none;}}
.{scope} .drop {{background:{landing};border:{focus}px solid {accent};border-radius:{surface}px;color:{normal};}}
.{scope} .drop.refused {{background:{refused};border-color:{refusal};}}
.{scope} .drop.line {{background:{accent};border:none;border-radius:0;color:{on_accent};}}
.{scope} .drop.line.refused {{background:{refusal};}}
.{scope} button.drop {{background:{landing};box-shadow:inset 0 0 0 {border}px {accent};}}
.{scope} button.insert-before {{box-shadow:inset {focus}px 0 0 {accent};}}
.{scope} button.insert-after {{box-shadow:inset -{focus}px 0 0 {accent};}}
.{scope} .confirm, .{scope} .palette {{background:{modal};color:{normal};border-radius:{surface}px;box-shadow:{modal_shadow};outline:{border}px solid {line};outline-offset:-{border}px;}}
.{scope} .palette .nested {{color:{subtle};}}
.{scope} .palette .search {{min-height:{search_row}px;padding:0 {s12}px;border-bottom:{border}px solid {line};color:{muted};}}
.{scope} .palette entry {{background:none;border:none;box-shadow:none;outline:none;font-size:{title}px;font-weight:{regular};color:{normal};min-height:0;padding:0;}}
.{scope} .palette button.item {{min-height:{lg}px;padding:0 {inset}px;color:{normal};font-size:{body}px;}}
.{scope} .palette button.item.keyed {{padding-right:{s6}px;}}
.{scope} .palette button.item:hover {{background:none;}}
.{scope} .palette button.item:focus-visible {{box-shadow:none;}}
.{scope} .palette button.item.selected {{background:{active};}}
.{scope} .palette .suffix, .{scope} .palette .detail {{color:{muted};font-size:{caption}px;}}
.{scope} tooltip .keycap, .{scope} .notice .keycap, .{scope} .palette .keycap {{background:{rest};color:{subtle};border-radius:{inline}px;padding:0 {s6}px;min-height:{xs}px;font-size:{caption}px;font-weight:{label};font-family:monospace;}}
.{scope} tooltip .keycap image, .{scope} .notice .keycap image, .{scope} .palette .keycap image {{-gtk-icon-size:{keycap_glyph}px;}}
.{scope} .palette .search image {{-gtk-icon-size:{search_glyph}px;}}
.{scope} .palette .empty {{color:{muted};font-size:{small}px;padding:{s20}px {s12}px 0 {s12}px;}}
.{scope} .palette .heading {{color:{muted};font-size:{caption}px;font-weight:{label};min-height:{heading}px;padding:0 {inset}px {s4}px {inset}px;}}
.{scope} .palette .heading.later {{margin-top:{s8}px;}}
.{scope} .palette .footer {{min-height:{footer}px;border-top:{border}px solid {line};padding:0 {s12}px;}}
.{scope} .palette .hint {{color:{muted};font-size:{caption}px;font-weight:{label};}}
.{scope} .palette undershoot.top {{background:linear-gradient(to bottom, {modal}, alpha({modal}, 0)) no-repeat top / 100% {s16}px;}}
.{scope} .palette undershoot.bottom {{background:linear-gradient(to top, {modal}, alpha({modal}, 0)) no-repeat bottom / 100% {s16}px;}}
.{scope} .confirm {{padding:{modal_top}px {modal_side}px;}}
.{scope} .confirm .heading {{font-size:{title}px;font-weight:{title_weight};}}
.{scope} .confirm .message {{color:{muted};font-size:{small}px;}}
.{scope} .confirm button {{min-height:{control}px;font-weight:{title_weight};}}
.{scope} .confirm button:hover {{color:{subtle};}}
.{scope} .confirm button.destructive {{background:{rest};color:{refusal};}}
.{scope} .confirm button.destructive:hover {{background:{hover};}}
.{scope} .confirm button:focus {{box-shadow:inset 0 0 0 {border}px {ring};}}
.{scope} .bar button.tab {{padding-left:{s4}px;}}
.{scope} .bar button.tab .dot {{margin-left:{s2}px;}}
{chips}{notices}"#
    )
}

// Under Reduce Motion a notice fades in place, as on the Mac.
fn notice_rules(theme: &ChromeTheme, config: &GeneralConfig, scope: &str) -> String {
    let (travel, parked) = if config.reduce_motion == ReduceMotion::On {
        ("", String::new())
    } else {
        ("transform", format!("transform:translateX({TRAVEL}px);"))
    };
    let moves = |time: Duration| {
        let (time, fade) = (time.as_millis(), Motion::EASE_OUT_TIMING.css());
        let slide = Motion::LANDING_TIMING.css();
        match travel {
            "" => format!("opacity {time}ms {fade}"),
            travel => format!("opacity {time}ms {fade}, {travel} {time}ms {slide}"),
        }
    };
    let (arrives, leaves) = (moves(Motion::PAGE_SLIDE), moves(Motion::LEAVE));
    let (fade, ease) = (Motion::FADE.as_millis(), Motion::EASE_OUT_TIMING.css());
    let fill = theme.raised(ShadowTier::Float).hex();
    let shadow = theme.shadow(ShadowTier::Float).css();
    let line = theme.structural(StructuralFill::Hairline).css();
    let (border, surface) = (Border::WIDTH, Radius::SURFACE);
    let [muted, subtle, normal] =
        [InkLevel::Muted, InkLevel::Subtle, InkLevel::Normal].map(|level| theme.ink(level).css());
    let (body, small) = (TypeRole::Body.size(), TypeRole::Small.size());
    let medium = Weight::Medium.css();
    let (header, control, glyph) = (Height::SM, Height::CONTROL, Icon::lucide_box(Icon::MD));
    let [s2, s4, s8, s12, s16] = [
        Spacing::S2,
        Spacing::S4,
        Spacing::S8,
        Spacing::S12,
        Spacing::S16,
    ];
    let tones = [
        (NoticeVariant::Info, theme.info),
        (NoticeVariant::Positive, theme.positive),
        (NoticeVariant::Warning, theme.warning),
        (NoticeVariant::Destructive, theme.destructive),
    ]
    .map(|(variant, color)| {
        let (class, color) = (tone(variant), color.hex());
        format!(".{scope} .notice.{class} .glyph {{color:{color};}}\n")
    })
    .concat();
    let plates: String = (1..)
        .zip(ChromeTheme::TOAST_RECESSION)
        .map(|(step, veil)| {
            let veil = theme.background.with_alpha(veil).css();
            format!(".{scope} .notice-plate.step-{step} {{background-image:linear-gradient({veil}, {veil});}}\n")
        })
        .collect();
    format!(
        r#".{scope} .notice, .{scope} .notice-plate {{background-color:{fill};border:{border}px solid {line};border-radius:{surface}px;box-shadow:{shadow};}}
.{scope} .notice {{color:{normal};font-size:{body}px;opacity:0;{parked}transition:{leaves};}}
.{scope} .notice.in {{opacity:1;transform:none;transition:{arrives};}}
.{scope} .notice .heading {{min-height:{header}px;padding:{s8}px {s16}px 0 {s16}px;font-weight:{medium};}}
.{scope} .notice.readout label {{font-weight:{medium};padding:{s8}px {s12}px;}}
.{scope} .notice .glyph {{-gtk-icon-size:{glyph}px;}}
.{scope} .notice .message {{color:{muted};font-size:{small}px;padding:{s2}px {s16}px {s12}px {s16}px;}}
.{scope} .notice.asks .message {{padding-bottom:0;}}
.{scope} .notice .answers {{padding:{s4}px {s8}px {s8}px {s8}px;}}
.{scope} .notice button.link, .{scope} .notice-footer button.link {{background:none;color:{muted};font-size:{body}px;min-height:{control}px;}}
.{scope} .notice button.link label, .{scope} .notice-footer button.link label {{text-decoration:none;}}
.{scope} .notice button.link.answer {{color:{subtle};}}
.{scope} .notice button.link:hover, .{scope} .notice-footer button.link:hover {{background:none;color:{normal};}}
.{scope} .notices overshoot {{background:none;}}
.{scope} .notice-footer {{opacity:0;transition:opacity {fade}ms {ease};}}
.{scope} .notice-footer.in {{opacity:1;}}
{tones}{plates}"#
    )
}

// GTK's own `button:hover` brightens and `button:disabled` halves an icon through the inherited `-gtk-icon-filter`.
fn chip_rules(theme: &ChromeTheme, config: &GeneralConfig, scope: &str) -> String {
    let border = Border::WIDTH;
    let sizes = IconBadgeSize::ALL.map(|size| {
        let (side, radius, class) = (size.side(), size.radius(), chip::size_class(size));
        format!(
            ".{scope} .chip.{class} {{min-width:{side}px;min-height:{side}px;padding:0;border-radius:{radius}px;}}\n"
        )
    });
    let paints = Brand::paints().into_iter().map(|brand| {
        let paint = chip::paint(&brand, config.icon_style, theme);
        let (angle, stops) = chip::sheen(paint.foot);
        let stops: Vec<String> = stops
            .iter()
            .map(|(color, at)| format!("{} {:.2}%", color.css(), at * 100.))
            .collect();
        let edge = paint.edge.map_or("none".into(), |edge| {
            format!("inset 0 0 0 {border}px {}", edge.css())
        });
        let glyph = paint
            .glyph
            .map_or(String::new(), |glyph| format!("color:{};", glyph.css()));
        format!(
            ".{scope} .chip.paint-{} {{background-color:{};background-image:linear-gradient({angle}deg, {});box-shadow:{edge};{glyph}opacity:{};}}\n",
            brand.paint(),
            paint.fill.css(),
            stops.join(", "),
            paint.alpha,
        )
    });
    let unfiltered = format!(".{scope} .chip {{-gtk-icon-filter:none;-gtk-icon-shadow:none;}}\n");
    let scales: std::collections::BTreeMap<_, _> =
        Brand::all().map(|b| (b.scale_class(), b.scale())).collect();
    let scales = scales.into_iter().map(|(class, scale)| {
        format!(".{scope} .chip.{class} {{-gtk-icon-transform:scale({scale});}}\n")
    });
    std::iter::once(unfiltered)
        .chain(sizes)
        .chain(paints)
        .chain(scales)
        .collect()
}

#[cfg(test)]
use zenterm_core::{config::IconStyle, keymap::Platform, theme::Rgb};

#[cfg(test)]
fn sheets() -> Vec<(ChromeTheme, String)> {
    use zenterm_core::theme::ThemeFile;
    [ThemeFile::zen_ink(), ThemeFile::zen_paper()]
        .iter()
        .map(|palette| {
            let theme = ChromeTheme::derive(palette, None);
            let css = stylesheet(
                &theme,
                &GeneralConfig::defaults(Platform::Linux),
                "zen",
                false,
            );
            (theme, css)
        })
        .collect()
}

#[test]
fn both_palettes_drive_the_sheet() {
    for (theme, css) in sheets() {
        for color in [
            theme.accent.hex(),
            theme.background.with_alpha(1.0).css(),
            theme.frame.with_alpha(0.82).css(),
            theme.ink(InkLevel::Muted).css(),
            theme.fill(FillLevel::Hover).css(),
        ] {
            assert!(css.contains(&color), "{color}")
        }
    }
}

#[test]
fn a_tooltip_draws_no_shadow_since_gtk_clips_one_to_its_card() {
    for (_, css) in sheets() {
        let rule = css
            .lines()
            .find(|l| l.starts_with(".zen tooltip {"))
            .unwrap();
        assert!(rule.contains("box-shadow:none;"), "{rule}");
    }
}

#[test]
fn a_button_eases_its_fill_on_the_fade_tokens_and_snaps_under_reduce_motion() {
    let theme = ChromeTheme::derive(&zenterm_core::theme::ThemeFile::zen_ink(), None);
    let eased = stylesheet(
        &theme,
        &GeneralConfig::defaults(Platform::Linux),
        "zen",
        false,
    );
    let fade = Motion::FADE.as_millis();
    let curve = Motion::EASE_OUT_TIMING.css();
    assert!(eased.contains(&format!("transition:background-color {fade}ms {curve};")));
    let still = GeneralConfig {
        reduce_motion: ReduceMotion::On,
        ..GeneralConfig::defaults(Platform::Linux)
    };
    assert!(stylesheet(&theme, &still, "zen", false).contains("transition:none;"));
}

#[test]
fn icon_buttons_take_the_macs_two_sizes_from_the_tokens_and_no_place_overrides_them() {
    for (_, css) in sheets() {
        for (size, side, glyph) in [
            (IconButtonSize::Xs, Height::XS, 13),
            (IconButtonSize::Sm, Height::SM, 15),
        ] {
            let rule = format!(
                ".zen button.icon.{} {{min-width:{side}px;min-height:{side}px;-gtk-icon-size:{glyph}px;}}",
                size.class()
            );
            assert!(css.contains(&rule), "{rule}");
        }
        let sized: Vec<&str> = css
            .lines()
            .filter(|l| l.contains("button.icon") && l.contains("min-"))
            .collect();
        assert_eq!(sized.len(), IconButtonSize::ALL.len(), "{sized:?}");
    }
}

#[test]
fn the_header_strip_divider_ease_and_glyphs_read_the_macs_tokens() {
    use zenterm_core::tokens::motion::Motion;
    for (theme, css) in sheets() {
        for rule in [
            ".zen .header {min-height:20px;margin:7px 9px 0 9px;font-size:12px;}".to_string(),
            ".zen .header .name {font-weight:500;}".into(),
            format!(
                ".zen .bar .rule {{min-width:1px;min-height:12px;margin:0 4px;background:{};}}",
                theme.structural(StructuralFill::Divider).css()
            ),
            format!(
                ".zen button.icon {{padding:0;transition:background-color 120ms {};}}",
                Motion::EASE_OUT_TIMING.css()
            ),
            ".palette .keycap image {-gtk-icon-size:13px;}".into(),
            ".zen .palette .search image {-gtk-icon-size:18px;}".into(),
            ".zen image {-gtk-icon-filter:none;}".into(),
        ] {
            assert!(css.contains(&rule), "{rule}");
        }
    }
}

#[test]
fn an_icon_button_shows_active_over_hover_and_disabled_with_no_fill() {
    for (theme, css) in sheets() {
        let at = |rule: &str| css.find(rule).unwrap_or_else(|| panic!("{rule}"));
        let active = theme.fill(FillLevel::Active).css();
        let normal = theme.ink(InkLevel::Normal).css();
        let current = format!(".zen button.icon.current {{background:{active};color:{normal};}}");
        assert!(at(&current) > at(".zen button:hover"));
        assert!(at(".zen button.icon:disabled {background:none;}") > at(".zen button:disabled"));
    }
}

#[test]
fn the_shell_takes_the_backdrop_alpha_and_panes_the_background_alpha() {
    let theme = ChromeTheme::derive(&zenterm_core::theme::ThemeFile::zen_ink(), None);
    let config = GeneralConfig {
        backdrop_alpha: 0.9,
        background_alpha: 0.5,
        ..GeneralConfig::defaults(Platform::Linux)
    };
    let css = stylesheet(&theme, &config, "zen", false);
    let shell = theme.frame.with_alpha(0.9).css();
    let pane = theme.background.with_alpha(0.5).css();
    assert!(css.contains(&format!(".zen .shell {{background:{shell};}}")));
    assert!(css.contains(".zen {background:none;"));
    assert!(css.contains(&format!(".pane {{background:{pane};")));
}

#[test]
fn a_float_card_fills_at_full_alpha_since_gtk_cannot_blur_the_panes_under_it() {
    let theme = ChromeTheme::derive(&zenterm_core::theme::ThemeFile::zen_paper(), None);
    let config = GeneralConfig {
        background_alpha: 0.6,
        ..GeneralConfig::defaults(Platform::Linux)
    };
    let css = stylesheet(&theme, &config, "zen", false);
    let opaque = theme.background.with_alpha(1.0).css();
    assert!(css.contains(&format!(".pane.scratch {{background:{opaque};")));
}

#[test]
fn only_a_translucent_shell_where_blur_is_available_requests_it() {
    let at = |backdrop_alpha| GeneralConfig {
        backdrop_alpha,
        ..GeneralConfig::defaults(Platform::Linux)
    };
    assert!(requests_blur(&at(0.92), true));
    assert!(!requests_blur(&at(0.92), false));
    assert!(!requests_blur(&at(1.0), true));
}

#[test]
fn only_a_window_that_requests_blur_drops_its_shadow_for_the_request_to_copy() {
    let theme = ChromeTheme::derive(&zenterm_core::theme::ThemeFile::zen_ink(), None);
    let window = |requests_blur| {
        stylesheet(
            &theme,
            &GeneralConfig::defaults(Platform::Linux),
            "zen",
            requests_blur,
        )
        .lines()
        .find(|l| l.starts_with(".zen {"))
        .unwrap()
        .to_string()
    };
    assert!(window(true).contains("box-shadow:none;"));
    assert!(!window(false).contains("box-shadow"));
}

#[test]
fn the_stylesheet_never_blurs_since_gtk_redraws_a_css_blur_on_every_frame() {
    let theme = ChromeTheme::derive(&zenterm_core::theme::ThemeFile::zen_ink(), None);
    for backdrop_alpha in [0.5, 0.92, 1.0] {
        let config = GeneralConfig {
            backdrop_alpha,
            ..GeneralConfig::defaults(Platform::Linux)
        };
        let css = stylesheet(&theme, &config, "zen", true);
        assert!(!css.contains("backdrop-filter"), "{css}");
        assert!(!css.contains("blur("), "{css}");
    }
}

#[test]
fn a_resting_pane_takes_a_hairline_and_only_focus_takes_the_accent() {
    for (theme, css) in sheets() {
        let line = theme.structural(StructuralFill::Hairline).css();
        let accent = theme.accent.hex();
        assert!(css.contains(&format!("border:1px solid {line};border-radius:12px;}}")));
        assert!(css.contains(&format!(
            ".pane.focused {{border-color:{accent};box-shadow:0 0 0 1px {accent};}}"
        )));
        let resting = css.lines().find(|l| l.contains(".pane {")).unwrap();
        assert!(
            !resting.contains(&accent) && !resting.contains("border:2px"),
            "{resting}"
        );
    }
}

#[test]
fn a_float_keeps_the_panes_background_and_header_ink_under_its_own_shadow() {
    for (theme, css) in sheets() {
        let black = Rgb::BLACK.with_alpha(theme.float_shadow.alpha).css();
        let float = css
            .lines()
            .find(|l| l.starts_with(".zen .pane.scratch {"))
            .unwrap();
        assert_eq!(
            float,
            format!(
                ".zen .pane.scratch {{box-shadow:{};}}",
                theme.shadow(ShadowTier::Float).css()
            )
        );
        assert!(float.ends_with(&format!("px {black};}}")));
        assert!(!css.contains(".header .title"));
    }
}

#[test]
fn agent_and_drop_marks_take_their_own_roles_and_no_literal_color() {
    for (theme, css) in sheets() {
        let accent = theme.accent.hex();
        let landing = theme.tint(theme.accent, ChromeTheme::BADGE_TINT).css();
        let refused = theme.tint(theme.destructive, ChromeTheme::BADGE_TINT).css();
        for rule in [
            format!(".dot.working {{background:{};}}", theme.working.hex()),
            format!(".dot.done {{background:{};}}", theme.done.hex()),
            format!(".dot.blocked {{background:{};}}", theme.blocked.hex()),
            format!(".drop {{background:{landing};border:2px solid {accent};"),
            format!(".drop.refused {{background:{refused};"),
            format!(".drop.line {{background:{accent};"),
            format!("button.drop {{background:{landing};"),
            format!("button.insert-before {{box-shadow:inset 2px 0 0 {accent};}}"),
            format!("button.insert-after {{box-shadow:inset -2px 0 0 {accent};}}"),
        ] {
            assert!(css.contains(&rule), "{rule}")
        }
        let mut derived: Vec<String> = [
            theme.background,
            theme.frame,
            theme.accent,
            theme.on_accent,
            theme.working,
            theme.done,
            theme.blocked,
            theme.destructive,
            theme.overlay_raised,
            theme.modal_raised,
        ]
        .map(|color| color.hex())
        .into();
        derived.extend([
            theme.frame.with_alpha(0.82).css(),
            theme.background.with_alpha(1.0).css(),
            theme.focus_ring().css(),
            theme.fill_over(FillLevel::Hover, FillLevel::Active).css(),
        ]);
        derived.extend(
            ShadowTier::ALL.map(|tier| Rgb::BLACK.with_alpha(theme.shadow(tier).alpha).css()),
        );
        derived.extend(InkLevel::ALL.map(|level| theme.ink(level).css()));
        derived.extend(FillLevel::ALL.map(|level| theme.fill(level).css()));
        derived.extend(
            [
                StructuralFill::Border,
                StructuralFill::Hairline,
                StructuralFill::Divider,
            ]
            .map(|fill| theme.structural(fill).css()),
        );
        derived.extend([landing, refused]);
        derived
            .extend([theme.raised(ShadowTier::Float), theme.info, theme.positive].map(|c| c.hex()));
        derived.extend([theme.warning.hex(), theme.shadow(ShadowTier::Float).css()]);
        derived.extend(ChromeTheme::TOAST_RECESSION.map(|a| theme.background.with_alpha(a).css()));
        for style in [IconStyle::Solid, IconStyle::Tinted, IconStyle::Neutral] {
            for brand in Brand::paints() {
                let paint = chip::paint(&brand, style, &theme);
                let sheen = chip::sheen(paint.foot).1.map(|(color, _)| color.css());
                derived.extend([paint.fill.css()].into_iter().chain(sheen));
                derived.extend(paint.glyph.into_iter().chain(paint.edge).map(|c| c.css()));
            }
        }
        let hexes = css.match_indices('#').map(|(at, _)| &css[at..at + 7]);
        let alphas = css
            .match_indices("rgba(")
            .map(|(at, _)| &css[at..=at + css[at..].find(')').unwrap()]);
        let mut colors = 0;
        for color in hexes.chain(alphas) {
            assert!(derived.iter().any(|known| known == color), "{color}");
            colors += 1;
        }
        assert!(colors > 30);
        let values = css
            .split([';', '{'])
            .filter_map(|declaration| declaration.split_once(':').map(|(_, value)| value));
        for value in values {
            for name in [
                "red", "blue", "yellow", "white", "black", "rgb(", "hsl", "@",
            ] {
                assert!(!value.contains(name), "{name} in {value}")
            }
        }
        assert!(!css.contains('@'));
    }
}

#[test]
fn a_focused_sidebar_row_takes_the_hover_fill_and_no_accent_ring() {
    for (theme, css) in sheets() {
        let hover = theme.fill(FillLevel::Hover).css();
        let stacked = theme.fill_over(FillLevel::Hover, FillLevel::Active).css();
        assert!(css.contains(&format!(".rail button.cursor {{background:{hover};}}")));
        assert!(css.contains(&format!(
            ".rail button.cursor.current {{background:{stacked};}}"
        )));
        let accent = theme.accent.hex();
        for rule in css.lines().filter(|l| l.contains("button.cursor")) {
            assert!(
                !rule.contains(&accent) && !rule.contains("box-shadow"),
                "{rule}"
            );
        }
        assert!(css.contains(&format!(
            ".rail button.agent:focus-visible {{background:{hover};box-shadow:none;}}"
        )));
        assert!(css.contains(&format!(
            ".rail button.row.current:focus-visible {{background:{stacked};}}"
        )));
        let ring = theme.focus_ring().css();
        assert!(css.contains(&format!(
            "button:focus-visible {{outline:none;box-shadow:inset 0 0 0 1px {ring};}}"
        )));
    }
}

#[test]
fn floats_take_their_mac_tier() {
    for (theme, css) in sheets() {
        let rule = |selector: &str| {
            css.lines()
                .find(|l| l.contains(&format!("{selector} {{")))
                .unwrap()
                .to_string()
        };
        for (selector, tier) in [
            ("popover contents", ShadowTier::Overlay),
            (".palette", ShadowTier::Modal),
        ] {
            let line = rule(selector);
            assert!(
                line.contains(&format!("background:{};", theme.raised(tier).hex())),
                "{line}"
            );
            assert!(line.contains(&theme.shadow(tier).css()), "{line}");
        }
        assert!(rule(".palette .keycap").contains("border-radius:4px;"));
        assert!(rule("popover contents").contains("border-radius:12px;"));
    }
}

#[test]
fn the_icon_style_repaints_every_chip_but_a_brand() {
    let theme = ChromeTheme::derive(&zenterm_core::theme::ThemeFile::zen_ink(), None);
    let sheet = |style| {
        let config = GeneralConfig {
            icon_style: style,
            ..GeneralConfig::defaults(Platform::Linux)
        };
        stylesheet(&theme, &config, "zen", false)
    };
    let rule = |css: &str, paint: &str| {
        let selector = format!(".zen .chip.paint-{paint} {{");
        css.lines()
            .find(|l| l.starts_with(&selector))
            .unwrap()
            .to_string()
    };
    let [solid, tinted, neutral] =
        [IconStyle::Solid, IconStyle::Tinted, IconStyle::Neutral].map(sheet);
    for paint in ["purpose-tab", "kind-yellow", "warning"] {
        assert_ne!(rule(&solid, paint), rule(&neutral, paint), "{paint}");
    }
    assert_ne!(rule(&solid, "purpose-tab"), rule(&tinted, "purpose-tab"));
    assert_ne!(rule(&tinted, "purpose-tab"), rule(&neutral, "purpose-tab"));
    let claude = rule(&solid, "brand-claude");
    assert_eq!(claude, rule(&neutral, "brand-claude"));
    assert!(claude.contains(&format!(
        "background-color:{};",
        Rgb::from_hex("#d97757").unwrap().with_alpha(1.).css()
    )));
    let deep = theme
        .deepened(zenterm_core::theme::AccentSlot::Cyan)
        .with_alpha(1.)
        .css();
    assert!(rule(&solid, "purpose-tab").contains(&format!("background-color:{deep};")));
}

#[test]
fn a_small_chip_takes_the_macs_side_and_corner() {
    let (_, css) = sheets().remove(0);
    assert!(css.contains(
        ".zen .chip.small {min-width:16px;min-height:16px;padding:0;border-radius:3.6px;}"
    ));
    assert!(css.contains(".zen .chip {-gtk-icon-filter:none;-gtk-icon-shadow:none;}"));
    for brand in Brand::all() {
        let rule = format!(
            ".zen .chip.{} {{-gtk-icon-transform:scale({});}}",
            brand.scale_class(),
            brand.scale()
        );
        assert!(css.contains(&rule), "{rule}");
    }
    assert!(css.contains(".zen .chip.scale-1050 {-gtk-icon-transform:scale(1.05);}"));
}

//! Accessibility element map: the compact text the model reads instead of a screenshot.

use serde::Deserialize;

/// The frontmost window as the shell's Accessibility reader saw it.
#[derive(Deserialize, Clone, Debug, Default)]
pub struct Ui {
    #[serde(default)]
    pub app: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub elements: Vec<Element>,
}

/// One interactive element. The frame is in global points, top-left origin.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub struct Element {
    #[serde(rename = "r")]
    pub role: String,
    #[serde(rename = "l", default)]
    pub label: String,
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Element {
    pub fn center(&self) -> (f64, f64) {
        (self.x + self.w / 2.0, self.y + self.h / 2.0)
    }
    fn contains(&self, x: f64, y: f64) -> bool {
        x >= self.x && x <= self.x + self.w && y >= self.y && y <= self.y + self.h
    }
}

/// Fewer labelled elements than this and the window is probably a canvas, a game or
/// an app without accessibility labels: the model needs the screenshot.
const SPARSE: usize = 6;

impl Ui {
    /// True when the element list alone is unlikely to be enough to act on.
    pub fn sparse(&self) -> bool {
        self.elements.iter().filter(|e| !e.label.is_empty()).count() < SPARSE
    }

    /// Element by the 1-based id shown in the map.
    pub fn get(&self, id: u64) -> Option<&Element> {
        self.elements.get(usize::try_from(id).ok()?.checked_sub(1)?)
    }

    /// The smallest element under a global point, for the risk gate.
    pub fn at(&self, x: f64, y: f64) -> Option<&Element> {
        self.elements.iter().filter(|e| e.contains(x, y)).min_by(|a, b| (a.w * a.h).total_cmp(&(b.w * b.h)))
    }

    /// `[id] role "label" @(x,y,w,h)` lines in screenshot pixels. `origin` is the
    /// screenshot's top-left in global points and `scale` is pixels per point.
    pub fn render(&self, origin: (f64, f64), scale: (f64, f64)) -> String {
        let mut s = String::new();
        for (i, e) in self.elements.iter().enumerate() {
            let px = |v: f64, o: f64, k: f64| ((v - o) * k).round() as i64;
            let label: String = e.label.chars().take(40).collect();
            s.push_str(&format!(
                "[{}] {} \"{}\" @({},{},{},{})\n",
                i + 1,
                e.role,
                label.replace('"', "'"),
                px(e.x, origin.0, scale.0),
                px(e.y, origin.1, scale.1),
                (e.w * scale.0).round() as i64,
                (e.h * scale.1).round() as i64,
            ));
        }
        s
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn el(role: &str, label: &str, x: f64, y: f64, w: f64, h: f64) -> Element {
        Element { role: role.into(), label: label.into(), x, y, w, h }
    }

    #[test]
    fn renders_in_screenshot_pixels() {
        let ui = Ui { elements: vec![el("btn", "Send \"now\"", 110.0, 220.0, 60.0, 20.0)], ..Default::default() };
        assert_eq!(ui.render((100.0, 200.0), (0.5, 0.5)), "[1] btn \"Send 'now'\" @(5,10,30,10)\n");
    }

    #[test]
    fn ids_and_hit_tests() {
        let ui = Ui {
            elements: vec![el("group", "Cart", 0.0, 0.0, 400.0, 400.0), el("btn", "Buy", 10.0, 10.0, 50.0, 20.0)],
            ..Default::default()
        };
        assert_eq!(ui.get(2).map(|e| e.label.as_str()), Some("Buy"));
        assert!(ui.get(0).is_none() && ui.get(3).is_none());
        assert_eq!(ui.at(20.0, 15.0).map(|e| e.label.as_str()), Some("Buy"));
        assert_eq!(ui.at(300.0, 300.0).map(|e| e.label.as_str()), Some("Cart"));
        assert!(ui.sparse());
    }
}

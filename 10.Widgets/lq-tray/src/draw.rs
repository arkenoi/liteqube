//! A picture in memory: rectangles, icons and text. The X server only gets the finished pixels.

use crate::icons::Ink;
use crate::pictures::Picture;
use ab_glyph::{Font, FontVec, PxScale, ScaleFont};

/// 0xAARRGGBB, the colours already multiplied with the opacity AA, as X wants it
pub type Pixel = u32;

/// Points per pixel and direction when an icon is drawn
const FINE: usize = 4;

/// A font in one size
pub struct Letters {
    font: FontVec,
    /// In pixels. It is the size that programs show, and not the height of a letter.
    pub size: f32,
}

impl Letters {
    /// The font in this file, or DejaVu Sans if there is none that can be read
    pub fn new(file: &str, size: f32) -> Result<Letters, ab_glyph::InvalidFont> {
        let font = std::fs::read(file).ok().and_then(|data| FontVec::try_from_vec(data).ok());
        let own = || FontVec::try_from_vec(include_bytes!("../font/DejaVuSans.ttf").to_vec());
        Ok(Letters { font: font.map_or_else(own, Ok)?, size })
    }

    /// `part`: 1 for the full size, 0.9 for a little smaller
    fn scale(&self, part: f32) -> PxScale {
        // ab_glyph wants the height from the highest to the lowest point of the letters
        let per_size = self.font.height_unscaled() / self.font.units_per_em().unwrap_or(1000.0);
        PxScale::from(self.size * part * per_size)
    }

    pub fn width(&self, part: f32, text: &str) -> f32 {
        let font = self.font.as_scaled(self.scale(part));
        text.chars().map(|c| font.h_advance(font.glyph_id(c))).sum()
    }
}

pub struct Canvas {
    pub width: usize,
    pub height: usize,
    pub pixels: Vec<Pixel>,
}

impl Canvas {
    pub fn new(width: usize, height: usize, background: Pixel) -> Canvas {
        Canvas { width, height, pixels: vec![background; width * height] }
    }

    /// Lay a colour (0xRRGGBB) over a pixel. Opacity goes from 0 to 1; outside of the canvas nothing happens.
    fn blend(&mut self, x: usize, y: usize, color: u32, opacity: f32) {
        if x >= self.width || y >= self.height {
            return;
        }
        let pixel = &mut self.pixels[y * self.width + x];
        let mix = |shift: u32| {
            let (new, old) = ((0xff00_0000 | color) >> shift & 0xff, *pixel >> shift & 0xff);
            ((new as f32 * opacity + old as f32 * (1.0 - opacity)) as u32) << shift
        };
        *pixel = mix(24) | mix(16) | mix(8) | mix(0);
    }

    /// Draw an icon of this size. Dim ink is a third as strong as full ink.
    pub fn icon(&mut self, left: usize, top: usize, size: usize, color: u32, ink: impl Fn(f32, f32) -> Ink) {
        let points = size * FINE;
        let at = |point: usize| (point as f32 + 0.5) / points as f32;
        for y in 0..size {
            for x in 0..size {
                let strength = |n: usize| match ink(at(x * FINE + n % FINE), at(y * FINE + n / FINE)) {
                    Ink::None => 0.0,
                    Ink::Dim => 0.33,
                    Ink::Full => 1.0,
                };
                let sum: f32 = (0..FINE * FINE).map(strength).sum();
                self.blend(left + x, top + y, color, sum / (FINE * FINE) as f32);
            }
        }
    }

    /// Put a picture from a file in the middle. It has to fit.
    pub fn picture(&mut self, picture: &Picture) {
        let (left, top) = ((self.width - picture.width) / 2, (self.height - picture.height) / 2);
        for (n, pixel) in picture.pixels.iter().enumerate().filter(|(_, pixel)| **pixel != 0) {
            self.pixels[(top + n / picture.width) * self.width + left + n % picture.width] = *pixel;
        }
    }

    /// For KDE: it takes the colours of half-transparent pixels as if they were not multiplied with the
    /// opacity, so it would show them too dark. Undo the multiplication.
    pub fn brighten_edges(&mut self) {
        for pixel in &mut self.pixels {
            let opacity = *pixel >> 24;
            if opacity > 0 {
                let full = |shift: u32| ((*pixel >> shift & 0xff) * 255 / opacity).min(255) << shift;
                *pixel = opacity << 24 | full(16) | full(8) | full(0);
            }
        }
    }

    pub fn rectangle(&mut self, left: usize, top: usize, width: usize, height: usize, color: u32) {
        for y in top..top + height {
            for x in left..left + width {
                self.blend(x, y, color, 1.0);
            }
        }
    }

    /// Write a line of text on the base line `bottom`, cut off with "…" where `room` pixels end
    pub fn text(&mut self, letters: &Letters, part: f32, left: usize, bottom: usize, room: usize, color: u32, text: &str) {
        let mut text = text.to_string();
        if letters.width(part, &text) > room as f32 {
            while letters.width(part, &text) + letters.width(part, "…") > room as f32 && text.pop().is_some() {}
            text.push('…');
        }
        let (scale, mut at) = (letters.scale(part), left as f32);
        let font = letters.font.as_scaled(scale);
        for c in text.chars() {
            let glyph = font.glyph_id(c).with_scale_and_position(scale, (at, bottom as f32));
            at += font.h_advance(glyph.id);
            let Some(shape) = letters.font.outline_glyph(glyph) else { continue };
            let corner = shape.px_bounds().min;
            shape.draw(|x, y, opacity| {
                let (x, y) = (corner.x as i32 + x as i32, corner.y as i32 + y as i32);
                if x >= 0 && y >= 0 {
                    self.blend(x as usize, y as usize, color, opacity.min(1.0));
                }
            });
        }
    }
}

#[test]
fn edges_for_kde() {
    let mut canvas = Canvas { width: 4, height: 1, pixels: vec![0, 0x8040_2000, 0xff40_4040, 0x0505_0505] };
    canvas.brighten_edges();
    assert_eq!(canvas.pixels, [0, 0x807f_3f00, 0xff40_4040, 0x05ff_ffff]);
}

#[test]
fn full_none_and_outside() {
    let mut canvas = Canvas::new(2, 1, 0);
    canvas.icon(0, 0, 2, 0xffffff, |x, _| if x < 0.5 { Ink::Full } else { Ink::None });
    assert_eq!(canvas.pixels, [0xffff_ffff, 0]);
}

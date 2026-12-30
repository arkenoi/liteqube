//! A picture in memory: rectangles, icons and text. The X server only gets the finished pixels.

use crate::icons::Ink;

/// 0xAARRGGBB, the colours already multiplied with the opacity AA, as X wants it
pub type Pixel = u32;

/// Points per pixel and direction when an icon is drawn
const FINE: usize = 4;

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
}

#[test]
fn full_none_and_outside() {
    let mut canvas = Canvas::new(2, 1, 0);
    canvas.icon(0, 0, 2, 0xffffff, |x, _| if x < 0.5 { Ink::Full } else { Ink::None });
    assert_eq!(canvas.pixels, [0xffff_ffff, 0]);
}

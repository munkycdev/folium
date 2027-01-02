//! Finds out how far a lens bends by laying two pictures of the same moment over each other: the one that Folium
//! develops without a correction, and the JPEG that the camera corrected.

/// A picture in grey, row by row.
pub struct Grey {
    pub width: usize,
    pub height: usize,
    pub light: Vec<f32>,
}

/// A place that was found again: its distance from the middle in the camera's picture, and in Folium's. The corner
/// of the picture is 1.
pub type Found = (f64, f64);

/// Half the side of a piece that is looked for, and how far from its place, both in pixels.
const PIECE: isize = 20;
const AROUND: isize = 6;
/// Two pieces are the same if they are this much alike, from -1 to 1.
const ALIKE: f64 = 0.85;

impl Grey {
    fn at(&self, x: isize, y: isize) -> f64 {
        f64::from(self.light[y as usize * self.width + x as usize])
    }

    fn has(&self, x: isize, y: isize, margin: isize) -> bool {
        let (w, h) = (self.width as isize, self.height as isize);
        x >= margin && y >= margin && x < w - margin && y < h - margin
    }

    /// How alike two pieces are, whatever their light and contrast. None if one of them is plain.
    fn alike(&self, (x, y): (isize, isize), other: &Self, (u, v): (isize, isize)) -> Option<f64> {
        let (mut a, mut b, mut aa, mut bb, mut ab, mut n) = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
        for dy in (-PIECE..=PIECE).step_by(2) {
            for dx in (-PIECE..=PIECE).step_by(2) {
                let (p, q) = (self.at(x + dx, y + dy), other.at(u + dx, v + dy));
                (a, b, aa, bb, ab, n) = (a + p, b + q, aa + p * p, bb + q * q, ab + p * q, n + 1.0);
            }
        }
        let (of_a, of_b) = (aa - a * a / n, bb - b * b / n);
        (of_a / n > 9.0 && of_b / n > 9.0).then(|| (ab - a * b / n) / (of_a * of_b).sqrt())
    }
}

/// The places that can be found in both. They have to be the same size.
pub fn places(camera: &Grey, plain: &Grey) -> Vec<Found> {
    let (w, h) = (camera.width as f64, camera.height as f64);
    let corner = w.hypot(h) / 2.0;
    let mut all = Vec::new();
    for y in (0..camera.height as isize).step_by(24) {
        for x in (0..camera.width as isize).step_by(24) {
            if !camera.has(x, y, PIECE) {
                continue;
            }
            let (from_x, from_y) = (x as f64 - w / 2.0, y as f64 - h / 2.0);
            let far = from_x.hypot(from_y);
            if far < 0.1 * corner {
                continue;
            }
            // First along the line from the middle, where a lens moves things, and then around the best place.
            let along = |share: f64| {
                let (u, v) = (w / 2.0 + from_x * share, h / 2.0 + from_y * share);
                (u.round() as isize, v.round() as isize)
            };
            let score = |(u, v): (isize, isize)| {
                plain.has(u, v, PIECE).then(|| camera.alike((x, y), plain, (u, v)))?
            };
            let shares = (-60..=60).map(|i| 1.0 + f64::from(i) * 0.0025);
            let first = shares
                .filter_map(|share| Some((score(along(share))?, along(share))))
                .max_by(|a, b| a.0.total_cmp(&b.0));
            let Some((_, (u, v))) = first else { continue };
            let near = (-AROUND..=AROUND)
                .flat_map(|dy| (-AROUND..=AROUND).map(move |dx| (u + dx, v + dy)))
                .filter_map(|place| Some((score(place)?, place)))
                .max_by(|a, b| a.0.total_cmp(&b.0));
            let Some((best, (u, v))) = near.filter(|(best, _)| *best >= ALIKE) else { continue };
            // Between the pixels, where the top of a parabola through three of them is.
            let top = |before: Option<f64>, after: Option<f64>| {
                let (a, b) = (before?, after?);
                let bend = a - 2.0 * best + b;
                (bend < 0.0).then(|| (0.5 * (a - b) / bend).clamp(-0.5, 0.5))
            };
            let Some(du) = top(score((u - 1, v)), score((u + 1, v))) else { continue };
            let Some(dv) = top(score((u, v - 1)), score((u, v + 1))) else { continue };
            let (to_x, to_y) = (u as f64 + du - w / 2.0, v as f64 + dv - h / 2.0);
            // A lens moves nothing to the side. What did that is something else that looks the same.
            let aside = (to_x * from_y - to_y * from_x).abs() / far;
            if aside < 2.0 {
                all.push((far / corner, to_x.hypot(to_y) / corner));
            }
        }
    }
    all
}

/// How far the places are from where a curve puts them, in half diagonals, and the factor by which the camera's
/// picture is larger. That one is chosen so that it fits best. A single place can be off by a pixel, so what
/// counts is the middle one of each ring around the middle, and the worst ring.
pub fn error(found: &[Found], curve: impl Fn(f64) -> f64) -> (f64, f64) {
    let of = |size: f64| {
        let mut rings = vec![Vec::new(); 10];
        for (r, s) in found {
            rings[((r * 10.0) as usize).min(9)].push(curve(r / size) - s);
        }
        let middle = |ring: &mut Vec<f64>| {
            ring.sort_by(f64::total_cmp);
            ring[ring.len() / 2].abs()
        };
        let known = rings.iter_mut().filter(|ring| ring.len() >= 20);
        known.map(middle).reduce(f64::max).unwrap_or(f64::INFINITY)
    };
    (0..=800)
        .map(|i| 0.9 + f64::from(i) * 0.00025)
        .map(|size| (of(size), size))
        .min_by(|a, b| a.0.total_cmp(&b.0))
        .expect("a size")
}

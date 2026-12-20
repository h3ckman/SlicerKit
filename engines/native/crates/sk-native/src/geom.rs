// SPDX-License-Identifier: AGPL-3.0-only
//! Plain 2D geometry in millimetres: points, contours, shapes.

/// A point in the XY plane, mm.
pub type Point = [f64; 2];
/// A closed polygon; the last point connects back to the first (it isn't repeated).
pub type Contour = Vec<Point>;
/// An outer boundary (counter-clockwise) followed by its holes (clockwise).
pub type Shape = Vec<Contour>;
/// Several shapes, as one layer of one object.
pub type Shapes = Vec<Shape>;

/// Twice-signed area / 2: positive for counter-clockwise contours.
pub fn signed_area(contour: &[Point]) -> f64 {
    let n = contour.len();
    if n < 3 {
        return 0.0;
    }
    let mut sum = 0.0;
    for i in 0..n {
        let a = contour[i];
        let b = contour[(i + 1) % n];
        sum += a[0] * b[1] - b[0] * a[1];
    }
    sum / 2.0
}

/// Area covered by shapes: outer areas minus hole areas.
pub fn shapes_area(shapes: &Shapes) -> f64 {
    shapes.iter().flat_map(|s| s.iter()).map(|c| signed_area(c)).sum()
}

/// Bounding box of a contour: (min, max).
pub fn bounds(contour: &[Point]) -> (Point, Point) {
    let mut min = [f64::INFINITY; 2];
    let mut max = [f64::NEG_INFINITY; 2];
    for p in contour {
        for i in 0..2 {
            min[i] = min[i].min(p[i]);
            max[i] = max[i].max(p[i]);
        }
    }
    (min, max)
}

/// Perimeter of a closed contour.
pub fn perimeter(contour: &[Point]) -> f64 {
    let n = contour.len();
    (0..n).map(|i| distance(contour[i], contour[(i + 1) % n])).sum()
}

pub fn distance(a: Point, b: Point) -> f64 {
    (b[0] - a[0]).hypot(b[1] - a[1])
}

/// Distance from `p` to the segment `a`–`b`, and the parameter `t ∈ [0, 1]` of the nearest point.
pub fn segment_distance(p: Point, a: Point, b: Point) -> (f64, f64) {
    let d = [b[0] - a[0], b[1] - a[1]];
    let len2 = d[0] * d[0] + d[1] * d[1];
    let t = if len2 > 0.0 { (((p[0] - a[0]) * d[0] + (p[1] - a[1]) * d[1]) / len2).clamp(0.0, 1.0) } else { 0.0 };
    let q = [a[0] + t * d[0], a[1] + t * d[1]];
    (distance(p, q), t)
}

/// The contour without the points that lie within `tolerance` of the segment between their
/// neighbours (docs/slice.md › Cutting one layer, step 5), including across the seam where the
/// last point joins the first.
pub fn drop_collinear(contour: &[Point], tolerance: f64) -> Contour {
    let on_line = |p: Point, a: Point, b: Point| segment_distance(p, a, b).0 < tolerance;
    let mut out: Contour = Vec::with_capacity(contour.len());
    for &p in contour {
        while out.len() >= 2 && on_line(out[out.len() - 1], out[out.len() - 2], p) {
            out.pop();
        }
        out.push(p);
    }
    loop {
        let n = out.len();
        if n >= 3 && on_line(out[n - 1], out[n - 2], out[0]) {
            out.pop();
        } else if n >= 3 && on_line(out[0], out[n - 1], out[1]) {
            out.remove(0);
        } else {
            return out;
        }
    }
}

/// Even-odd point-in-polygon over every contour of the shapes, with points within `tolerance`
/// of an edge counted as inside.
pub fn contains(shapes: &Shapes, p: Point, tolerance: f64) -> bool {
    let mut inside = false;
    for contour in shapes.iter().flat_map(|s| s.iter()) {
        let n = contour.len();
        for i in 0..n {
            let a = contour[i];
            let b = contour[(i + 1) % n];
            if segment_distance(p, a, b).0 <= tolerance {
                return true;
            }
            if (a[1] > p[1]) != (b[1] > p[1]) {
                let x = a[0] + (p[1] - a[1]) / (b[1] - a[1]) * (b[0] - a[0]);
                if x > p[0] {
                    inside = !inside;
                }
            }
        }
    }
    inside
}

/// The convex hull of points, counter-clockwise (Andrew's monotone chain).
pub fn convex_hull(points: &[Point]) -> Contour {
    let mut pts: Vec<Point> = points.to_vec();
    pts.sort_by(|a, b| a[0].total_cmp(&b[0]).then(a[1].total_cmp(&b[1])));
    pts.dedup();
    if pts.len() < 3 {
        return pts;
    }
    let cross = |o: Point, a: Point, b: Point| (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
    let mut hull: Vec<Point> = Vec::with_capacity(pts.len() + 1);
    // Lower chain, left to right.
    for &p in &pts {
        while hull.len() >= 2 && cross(hull[hull.len() - 2], hull[hull.len() - 1], p) <= 0.0 {
            hull.pop();
        }
        hull.push(p);
    }
    // Upper chain, right to left, never popping into the lower chain.
    let lower = hull.len() + 1;
    for &p in pts.iter().rev().skip(1) {
        while hull.len() >= lower && cross(hull[hull.len() - 2], hull[hull.len() - 1], p) <= 0.0 {
            hull.pop();
        }
        hull.push(p);
    }
    hull.pop();
    hull
}

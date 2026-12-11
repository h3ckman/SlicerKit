// SPDX-License-Identifier: MPL-2.0
//! Offscreen frames on whatever GPU the machine has (Metal on a Mac, lavapipe's Vulkan in
//! Linux CI). Without a GPU these tests pass with a note, unless SKGR_REQUIRE_GPU is set.

use sk_gcode_render::{Context, FrameInput, Palette, Scene, Segment, Target, coloring, kind};

fn context() -> Option<Context> {
    match Context::new_blocking() {
        Ok(context) => {
            eprintln!("GPU: {}", context.adapter_description());
            Some(context)
        }
        Err(error) if std::env::var_os("SKGR_REQUIRE_GPU").is_none() => {
            eprintln!("skipped: {error}");
            None
        }
        Err(error) => panic!("{error}"),
    }
}

/// GCodeKitUI's test print: three 20 mm square layers of outer wall, then a diagonal of
/// infill, each layer reached by a travel move. Feature 1 is the wall, 2 the infill.
fn square_tower() -> (Vec<f32>, Vec<Segment>) {
    let mut points = vec![0.0, 0.0, 0.0];
    let mut segments = Vec::new();
    let mut to = |x: f32, y: f32, z: f32, segment: Segment| {
        points.extend_from_slice(&[x, y, z]);
        segments.push(segment);
    };
    for layer in 0..3 {
        let z = 0.2 * (layer + 1) as f32;
        let travel = Segment::new(kind::TRAVEL, 0, 0, 0, 0.0, 0.0, 150.0);
        let wall = Segment::new(kind::EXTRUSION, 1, 0, 0, 0.45, 0.2, 30.0);
        let infill = Segment::new(kind::EXTRUSION, 2, 0, 255, 0.5, 0.2, 100.0);
        to(10.0, 10.0, z, travel);
        to(30.0, 10.0, z, wall);
        to(30.0, 30.0, z, wall);
        to(10.0, 30.0, z, wall);
        to(10.0, 10.0, z, wall);
        to(30.0, 30.0, z, infill);
    }
    (points, segments)
}

/// GCodeKitUI's camera conventions: a look-at view and a right-handed perspective with a
/// 0…1 depth range, both column-major.
fn camera(target: [f32; 3], yaw: f32, pitch: f32, distance: f32, aspect: f32) -> ([f32; 16], [f32; 16]) {
    let eye = [
        target[0] + distance * pitch.cos() * yaw.sin(),
        target[1] - distance * pitch.cos() * yaw.cos(),
        target[2] + distance * pitch.sin(),
    ];
    let norm = |v: [f32; 3]| {
        let l = (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).sqrt();
        [v[0] / l, v[1] / l, v[2] / l]
    };
    let dot = |a: [f32; 3], b: [f32; 3]| a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
    let f = norm([target[0] - eye[0], target[1] - eye[1], target[2] - eye[2]]);
    let r = norm([f[1], -f[0], 0.0]);
    let u = [r[1] * f[2] - r[2] * f[1], r[2] * f[0] - r[0] * f[2], r[0] * f[1] - r[1] * f[0]];
    let view = [r[0], u[0], -f[0], 0.0, r[1], u[1], -f[1], 0.0, r[2], u[2], -f[2], 0.0, -dot(r, eye), -dot(u, eye), dot(f, eye), 1.0];
    let (near, far) = (0.6, 1000.0);
    let y = 1.0 / (40f32.to_radians() / 2.0).tan();
    let z = far / (near - far);
    let projection = [y / aspect, 0.0, 0.0, 0.0, 0.0, y, 0.0, 0.0, 0.0, 0.0, z, -1.0, 0.0, 0.0, z * near, 0.0];
    (view, projection)
}

/// Big enough that a 0.45 mm bead 60 mm away covers more than a pixel.
const SIZE: u32 = 256;
const RED: [f32; 4] = [1.0, 0.0, 0.0, 1.0];
const GREEN: [f32; 4] = [0.0, 1.0, 0.0, 1.0];
/// Near black, so lines and edges that blend with it keep their hue.
const BACKGROUND: [f32; 4] = [0.0, 0.0, 0.004, 1.0];

fn palette() -> Palette {
    Palette {
        features: [RED; 256],
        gradient: [RED; 5],
        tools: [RED; 16],
        travel: GREEN,
        marker: GREEN,
        bed: [0.0, 0.0, 0.0, 1.0],
        background: BACKGROUND,
        visible: [1; 256],
    }
}

fn top_down(moves: u32) -> FrameInput {
    let (view, projection) = camera([20.0, 20.0, 0.4], 0.0, std::f32::consts::FRAC_PI_2 - 0.05, 60.0, 1.0);
    FrameInput { view, projection, move_count: moves, ..Default::default() }
}

struct Counts {
    red: usize,
    green: usize,
    background: usize,
}

fn draw(context: &Context, scene: Option<&Scene>, frame: &FrameInput, palette: &Palette) -> Counts {
    let mut target = Target::offscreen(context, SIZE, SIZE).expect("target");
    target.draw(context, scene, frame, palette).expect("draw");
    let pixels = target.read_pixels(context).expect("pixels");
    assert_eq!(pixels.len(), (SIZE * SIZE * 4) as usize);
    let mut counts = Counts { red: 0, green: 0, background: 0 };
    for p in pixels.chunks_exact(4) {
        let [r, g, b] = [i32::from(p[0]), i32::from(p[1]), i32::from(p[2])];
        // A colour counts where it dominates: edges blend with the background under MSAA,
        // and the specular highlight adds a little white.
        if r > g + 60 && r > b + 60 {
            counts.red += 1;
        }
        if g > r + 60 && g > b + 60 {
            counts.green += 1;
        }
        if r < 40 && g < 40 && b < 40 {
            counts.background += 1;
        }
    }
    counts
}

#[test]
fn a_frame_draws_the_print_over_the_background() {
    let Some(context) = context() else { return };
    let (points, segments) = square_tower();
    let scene = Scene::new(&context, &points, &segments, &[]).expect("scene");
    assert!(scene.gpu_bytes() >= segments.len() as u64 * 28, "{} bytes", scene.gpu_bytes());

    let counts = draw(&context, Some(&scene), &top_down(segments.len() as u32), &palette());
    assert!(counts.red > 20, "the square's walls are drawn ({} red pixels)", counts.red);
    assert!(counts.background > (SIZE * SIZE / 2) as usize, "most of the frame is background ({})", counts.background);

    let empty = draw(&context, None, &top_down(0), &palette());
    assert_eq!(empty.background, (SIZE * SIZE) as usize, "no scene: only the background");
}

#[test]
fn hidden_line_types_scrubbing_and_travel_moves() {
    let Some(context) = context() else { return };
    let (points, segments) = square_tower();
    let scene = Scene::new(&context, &points, &segments, &[]).expect("scene");
    let all = segments.len() as u32;

    let mut hidden = palette();
    hidden.visible[1] = 0;
    hidden.visible[2] = 0;
    assert_eq!(draw(&context, Some(&scene), &top_down(all), &hidden).red, 0, "hidden line types draw nothing");

    let walls_only = FrameInput { first_move: 1, move_count: 4, ..top_down(all) };
    let infill_only = FrameInput { first_move: 5, move_count: 1, ..top_down(all) };
    let walls = draw(&context, Some(&scene), &walls_only, &palette()).red;
    let infill = draw(&context, Some(&scene), &infill_only, &palette()).red;
    assert!(walls > infill && infill > 0, "a range of moves draws only those ({walls} wall, {infill} infill pixels)");

    // Travel moves run from (0, 0) to the corner, outside the beads.
    let mut with_travel = top_down(all);
    with_travel.show_travel = 1;
    with_travel.coloring = coloring::SPEED;
    assert!(draw(&context, Some(&scene), &with_travel, &palette()).green > 0, "travel lines show");
    assert_eq!(draw(&context, Some(&scene), &top_down(all), &palette()).green, 0, "and only when asked");

    let mut marked = top_down(all);
    marked.marker = [20.0, 20.0, 0.6, 4.0];
    assert!(draw(&context, Some(&scene), &marked, &palette()).green > 4, "the tool marker shows");
}

#[test]
fn bad_ranges_and_scenes_are_errors_not_crashes() {
    let Some(context) = context() else { return };
    let (points, segments) = square_tower();
    assert!(Scene::new(&context, &points[..6], &segments, &[]).is_err());
    assert!(Scene::new(&context, &points[..3], &[], &[]).is_err());
    let scene = Scene::new(&context, &points, &segments, &[]).expect("scene");
    let mut target = Target::offscreen(&context, SIZE, SIZE).expect("target");
    let past_the_end = FrameInput { first_move: 10, move_count: 100, ..top_down(0) };
    assert!(target.draw(&context, Some(&scene), &past_the_end, &palette()).is_err());
    target.resize(&context, 32, 48).expect("resize");
    assert_eq!(target.size(), (32, 48));
    target.draw(&context, Some(&scene), &top_down(1), &palette()).expect("draw after resize");
    assert_eq!(target.read_pixels(&context).expect("pixels").len(), 32 * 48 * 4);
}

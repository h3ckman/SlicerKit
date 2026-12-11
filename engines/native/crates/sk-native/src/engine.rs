// SPDX-License-Identifier: AGPL-3.0-only
//! The pipeline: place objects, plan layers, compute each layer's geometry in parallel in
//! bounded chunks, then order paths and stream G-code layer by layer.
//!
//! Memory stays bounded by the chunk size, not the print: a chunk's geometry is written and
//! dropped before the next chunk is sliced (docs/native-engine.md › Fast everywhere).

use std::fmt;
use std::io::Write;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use rayon::prelude::*;
use sk_gcode::check::Limits;
use sk_gcode::measure::MeasureOptions;
use sk_gcode::motion::MotionLimits;

use crate::gcode::{ObjectLabel, Writer};
use crate::geom::{Point, convex_hull};
use crate::layers::{self, Layer};
use crate::mesh::Mesh;
use crate::plan::{self, Feature, LayerOptions, ObjectLayerGeometry, ObjectState};
use crate::settings::Settings;
use crate::slice;
use crate::walls;

/// One model on the plate.
#[derive(Debug, Clone)]
pub struct Object {
    pub name: String,
    pub mesh: Mesh,
}

/// Everything one slice needs.
#[derive(Debug, Clone)]
pub struct Job {
    pub objects: Vec<Object>,
    pub settings: Settings,
    /// Arrange the objects in a row at the bed's centre; otherwise keep their XY.
    pub center: bool,
}

/// Reports `(fraction, stage)`.
pub type ProgressFn<'a> = &'a (dyn Fn(f64, &str) + Sync);

/// Callbacks and limits for a run.
#[derive(Default)]
pub struct Hooks<'a> {
    /// `(fraction, stage)`, called on the slicing thread, never decreasing.
    pub progress: Option<ProgressFn<'a>>,
    /// Set from any thread to stop; the run returns [`Error::Cancelled`].
    pub cancel: Option<&'a AtomicBool>,
    /// Worker threads; 0 means one per core.
    pub max_threads: usize,
}

/// Why a slice failed.
#[derive(Debug)]
pub enum Error {
    Unsupported(String),
    InvalidConfig(String),
    EmptyPlate,
    OutsideBuildVolume(String),
    Cancelled,
    Io(std::io::Error),
    Internal(String),
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Error::Unsupported(m) => write!(f, "not supported: {m}"),
            Error::InvalidConfig(m) => write!(f, "invalid configuration: {m}"),
            Error::EmptyPlate => write!(f, "nothing to slice"),
            Error::OutsideBuildVolume(m) => write!(f, "outside the build volume: {m}"),
            Error::Cancelled => write!(f, "cancelled"),
            Error::Io(e) => write!(f, "I/O: {e}"),
            Error::Internal(m) => write!(f, "internal error: {m}"),
        }
    }
}

impl std::error::Error for Error {}

impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        Error::Io(e)
    }
}

/// Something worth knowing about a slice that still succeeded.
#[derive(Debug, Clone, PartialEq)]
pub struct Warning {
    pub code: String,
    pub message: String,
    pub objects: Vec<String>,
}

/// Time spent per stage, summed across threads.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct StageTimes {
    pub slice: Duration,
    pub walls: Duration,
    pub fill: Duration,
    pub gcode: Duration,
}

/// What a successful slice produced.
#[derive(Debug, Clone, PartialEq)]
pub struct Summary {
    pub layers: usize,
    /// Top of the last layer.
    pub top_z: f64,
    pub duration_s: f64,
    pub filament_mm: f64,
    pub filament_g: f64,
    pub warnings: Vec<Warning>,
    pub stages: StageTimes,
}

/// The sanity checks' limits for these settings (docs/checks.md).
pub fn check_limits(s: &Settings) -> Limits {
    Limits {
        bed_width: s.bed_width,
        bed_depth: s.bed_depth,
        max_print_height: s.max_print_height,
        nozzle_diameter: s.nozzle_diameter,
        filament_diameter: s.filament_diameter,
        max_speed_xy: s.max_speed_xy,
        max_speed_z: s.max_speed_z,
        max_nozzle_temperature: s.max_nozzle_temperature,
        max_bed_temperature: s.max_bed_temperature,
        min_extrude_temperature: 170.0,
    }
}

/// Measurement options for these settings.
pub fn measure_options(s: &Settings) -> MeasureOptions {
    MeasureOptions {
        filament_diameter: s.filament_diameter,
        filament_density: s.filament_density,
        motion: MotionLimits {
            max_speed_xy: s.max_speed_xy,
            max_speed_z: s.max_speed_z,
            acceleration: s.max_acceleration,
            square_corner_velocity: s.square_corner_velocity,
        },
    }
}

/// A rough upper bound on peak memory for a plate of `triangles`: the welded meshes plus a
/// chunk of layer geometry.
pub fn peak_bytes_estimate(triangles: usize, threads: usize) -> u64 {
    let mesh = triangles as u64 * (12 + 6 * 2 + 16);
    let chunk = chunk_size(threads) as u64 * 4 * 1024 * 1024;
    mesh + chunk + 8 * 1024 * 1024
}

fn chunk_size(threads: usize) -> usize {
    (threads * 2).max(4)
}

/// Drops each object onto the bed and, with `center`, arranges them left to right with 5 mm
/// between them, centred on the bed.
fn place(job: &Job) -> Vec<Object> {
    let s = &job.settings;
    let mut placed: Vec<Object> = job
        .objects
        .iter()
        .map(|o| {
            let (min, _) = o.mesh.bounds();
            Object { name: o.name.clone(), mesh: o.mesh.translated([0.0, 0.0, -min[2]]) }
        })
        .collect();
    if job.center {
        let gap = 5.0;
        let widths: Vec<f64> = placed
            .iter()
            .map(|o| {
                let (a, b) = o.mesh.bounds();
                b[0] - a[0]
            })
            .collect();
        let total: f64 = widths.iter().sum::<f64>() + gap * (placed.len().saturating_sub(1)) as f64;
        let mut x = (s.bed_width - total) / 2.0;
        for (object, width) in placed.iter_mut().zip(widths) {
            let (min, max) = object.mesh.bounds();
            let dy = (s.bed_depth - (max[1] - min[1])) / 2.0 - min[1];
            object.mesh = object.mesh.translated([x - min[0], dy, 0.0]);
            x += width + gap;
        }
    }
    placed
}

fn check_volume(objects: &[Object], s: &Settings) -> Result<(), Error> {
    const TOLERANCE: f64 = 1e-3;
    for o in objects {
        let (min, max) = o.mesh.bounds();
        if min[0] < -TOLERANCE
            || min[1] < -TOLERANCE
            || max[0] > s.bed_width + TOLERANCE
            || max[1] > s.bed_depth + TOLERANCE
            || max[2] > s.max_print_height + TOLERANCE
        {
            return Err(Error::OutsideBuildVolume(format!(
                "'{}' spans {:.1}–{:.1} × {:.1}–{:.1} × 0–{:.1} mm on a {}×{}×{} mm printer",
                o.name, min[0], max[0], min[1], max[1], max[2], s.bed_width, s.bed_depth, s.max_print_height
            )));
        }
    }
    Ok(())
}

/// Geometry of every object at one layer, with the time each stage took.
struct LayerWork {
    objects: Vec<Option<ObjectLayerGeometry>>,
    times: StageTimes,
}

fn layer_geometry(objects: &[Object], counts: &[usize], layer: &Layer, s: &Settings) -> LayerWork {
    let mut times = StageTimes::default();
    let spiral_layer = s.spiral_vase && layer.index >= s.bottom_layers;
    let wall_count = if s.spiral_vase { 1 } else { s.wall_count };
    let fill = layer.index < s.bottom_layers;
    let objects = objects
        .iter()
        .zip(counts)
        .map(|(object, &count)| {
            if layer.index >= count {
                return None;
            }
            let t = Instant::now();
            let section = slice::slice_at(&object.mesh, layer.cut, 2.0 * s.line_width);
            times.slice += t.elapsed();
            let t = Instant::now();
            let mut islands = walls::walls(&section.shapes, wall_count, s.line_width);
            if spiral_layer {
                // A spiral layer is only its outer boundary: no hole walls, no fill.
                for island in &mut islands {
                    island.inside.clear();
                }
            }
            times.walls += t.elapsed();
            let t = Instant::now();
            let islands = islands
                .into_iter()
                .map(|island| {
                    let lines = if fill && !spiral_layer { plan::bottom_fill(&island, s.line_width, layer.index) } else { Vec::new() };
                    (island, lines)
                })
                .collect();
            times.fill += t.elapsed();
            Some(ObjectLayerGeometry { islands, open_chains: section.open_chains })
        })
        .collect();
    LayerWork { objects, times }
}

fn speed_for(feature: Feature, first_layer: bool, s: &Settings) -> f64 {
    if first_layer {
        return s.first_layer_speed;
    }
    match feature {
        Feature::OuterWall => s.outer_wall_speed,
        Feature::InnerWall => s.inner_wall_speed,
        Feature::BottomSurface => s.solid_infill_speed,
    }
}

/// Slices `job` and writes its G-code to `out`.
pub fn slice(job: &Job, out: &mut dyn Write, hooks: &Hooks) -> Result<Summary, Error> {
    let s = &job.settings;
    let progress = |fraction: f64, stage: &str| {
        if let Some(p) = hooks.progress {
            p(fraction, stage);
        }
    };
    let cancelled = || hooks.cancel.is_some_and(|c| c.load(Ordering::Relaxed));
    progress(0.0, "prepare");
    if let Some(reason) = s.unsupported() {
        return Err(Error::Unsupported(reason));
    }
    if job.objects.is_empty() || job.objects.iter().all(|o| o.mesh.triangles.is_empty()) {
        return Err(Error::EmptyPlate);
    }
    if s.spiral_vase && job.objects.len() > 1 {
        return Err(Error::Unsupported("spiral vase prints one object".into()));
    }
    let objects = place(job);
    check_volume(&objects, s)?;
    let counts: Vec<usize> = objects
        .iter()
        .map(|o| {
            let (min, max) = o.mesh.bounds();
            layers::plan(max[2] - min[2], s.first_layer_height, s.layer_height).len()
        })
        .collect();
    let tallest = objects.iter().map(|o| o.mesh.bounds().1[2]).fold(0.0, f64::max);
    let plan = layers::plan(tallest, s.first_layer_height, s.layer_height);
    if plan.is_empty() {
        return Err(Error::EmptyPlate);
    }
    if cancelled() {
        return Err(Error::Cancelled);
    }

    let threads = if hooks.max_threads == 0 { rayon::current_num_threads() } else { hooks.max_threads };
    let pool = rayon::ThreadPoolBuilder::new().num_threads(threads).build().map_err(|e| Error::Internal(e.to_string()))?;

    let labels: Vec<ObjectLabel> = objects
        .iter()
        .map(|o| {
            let points: Vec<Point> = o.mesh.vertices.iter().map(|v| [v[0] as f64, v[1] as f64]).collect();
            ObjectLabel { name: o.name.clone(), hull: convex_hull(&points) }
        })
        .collect();
    let mut stages = StageTimes::default();
    let t = Instant::now();
    let mut writer = Writer::new(std::io::BufWriter::with_capacity(1 << 16, out), s);
    writer.start(plan.len(), &labels).map_err(Error::InvalidConfig)?;
    stages.gcode += t.elapsed();

    let mut warnings: Vec<Warning> = Vec::new();
    let mut states = vec![ObjectState::default(); objects.len()];
    let mut pos: Point = [0.0, 0.0];
    let mut open_chain_layers = vec![0usize; objects.len()];
    let mut vase_islands = 0usize;
    let mut spiral_started = false;
    let chunk = chunk_size(threads);
    let total = plan.len() as f64;
    for (chunk_index, layers_chunk) in plan.chunks(chunk).enumerate() {
        if cancelled() {
            return Err(Error::Cancelled);
        }
        let work: Vec<LayerWork> = pool.install(|| {
            layers_chunk
                .par_iter()
                .map(|layer| {
                    if cancelled() {
                        LayerWork { objects: Vec::new(), times: StageTimes::default() }
                    } else {
                        layer_geometry(&objects, &counts, layer, s)
                    }
                })
                .collect()
        });
        if cancelled() {
            return Err(Error::Cancelled);
        }
        let before = (chunk_index * chunk) as f64;
        let done = before + layers_chunk.len() as f64;
        progress((before + layers_chunk.len() as f64 / 2.0) / total, "slice");
        let t = Instant::now();
        for (layer, work) in layers_chunk.iter().zip(work) {
            stages.slice += work.times.slice;
            stages.walls += work.times.walls;
            stages.fill += work.times.fill;
            writer.layer(layer.index, layer.top, layer.height)?;
            for (index, geometry) in work.objects.iter().enumerate() {
                let Some(geometry) = geometry else { continue };
                if geometry.open_chains > 0 {
                    open_chain_layers[index] += 1;
                }
                if geometry.islands.is_empty() {
                    continue;
                }
                writer.object_start(index)?;
                if s.spiral_vase && layer.index >= s.bottom_layers {
                    if geometry.islands.len() > 1 {
                        vase_islands += 1;
                    }
                    if let Some(path) = plan::spiral_loop(geometry, layer.bottom, layer.top, pos, s.line_width, !spiral_started) {
                        if !spiral_started {
                            writer.travel(path.points[0])?;
                            writer.comment("spiral vase from here")?;
                            spiral_started = true;
                        }
                        writer.path(&path, speed_for(Feature::OuterWall, layer.index == 0, s))?;
                        let end = path.points[path.points.len() - 1];
                        pos = [end[0], end[1]];
                    }
                } else {
                    let options = LayerOptions { seam: s.seam_position, width: s.line_width, z: layer.top, height: layer.height };
                    for path in plan::order_layer(geometry, &options, &mut states[index], &mut pos) {
                        writer.path(&path, speed_for(path.feature, layer.index == 0, s))?;
                        let end = path.points[path.points.len() - 1];
                        pos = [end[0], end[1]];
                    }
                }
                writer.object_end(index)?;
            }
        }
        stages.gcode += t.elapsed();
        progress(done / total, "gcode");
    }
    let t = Instant::now();
    let (_, totals) = writer.finish()?;
    stages.gcode += t.elapsed();

    for (index, layers) in open_chain_layers.iter().enumerate() {
        if *layers > 0 {
            warnings.push(Warning {
                code: "open_mesh".into(),
                message: format!("the mesh has holes: {layers} layers had loops that didn't close"),
                objects: vec![objects[index].name.clone()],
            });
        }
    }
    if vase_islands > 0 {
        warnings.push(Warning {
            code: "vase_islands".into(),
            message: format!("{vase_islands} spiral layers had more than one island; only the largest was printed"),
            objects: vec![objects[0].name.clone()],
        });
    }
    progress(1.0, "gcode");
    Ok(Summary {
        layers: plan.len(),
        top_z: plan[plan.len() - 1].top,
        duration_s: totals.duration_s,
        filament_mm: totals.filament_mm,
        filament_g: totals.filament_g,
        warnings,
        stages,
    })
}

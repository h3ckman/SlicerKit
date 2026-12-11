// SPDX-License-Identifier: AGPL-3.0-only
//! Print time from a kinematic model: constant acceleration, centripetal junction speeds, and
//! look-ahead in a bounded buffer (docs/estimate.md).

/// The machine limits the time model uses.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MotionLimits {
    /// mm/s, for the XY component of a move.
    pub max_speed_xy: f64,
    /// mm/s, for the Z component of a move.
    pub max_speed_z: f64,
    /// mm/s².
    pub acceleration: f64,
    /// mm/s; the speed through a 90° corner.
    pub square_corner_velocity: f64,
}

#[derive(Debug, Clone, Copy)]
struct Block {
    length: f64,
    unit: [f64; 3],
    cruise: f64,
    acceleration: f64,
    max_entry: f64,
}

/// Accumulates moves and returns the time they take.
#[derive(Debug, Clone)]
pub struct Estimator {
    limits: MotionLimits,
    acceleration: f64,
    square_corner_velocity: f64,
    blocks: Vec<Block>,
    capacity: usize,
    keep: usize,
    seconds: f64,
}

const DEFAULT_CAPACITY: usize = 4096;
const DEFAULT_KEEP: usize = 64;

/// Time to cover `length` starting at `vi`, ending at `vo`, cruising at most at `v`.
fn trapezoid(length: f64, vi: f64, vo: f64, v: f64, a: f64) -> f64 {
    let d1 = (v * v - vi * vi) / (2.0 * a);
    let d2 = (v * v - vo * vo) / (2.0 * a);
    if d1 + d2 <= length {
        (v - vi) / a + (v - vo) / a + (length - d1 - d2) / v
    } else {
        let peak = (a * length + (vi * vi + vo * vo) / 2.0).sqrt().min(v).max(vi.max(vo));
        ((peak - vi) + (peak - vo)) / a
    }
}

impl Estimator {
    pub fn new(limits: MotionLimits) -> Self {
        Self::with_buffer(limits, DEFAULT_CAPACITY, DEFAULT_KEEP)
    }

    /// A planner that finishes moves once `capacity` are buffered, keeping the last `keep`.
    pub fn with_buffer(limits: MotionLimits, capacity: usize, keep: usize) -> Self {
        Estimator {
            limits,
            acceleration: limits.acceleration,
            square_corner_velocity: limits.square_corner_velocity,
            blocks: Vec::new(),
            capacity: capacity.max(keep + 1),
            keep,
            seconds: 0.0,
        }
    }

    /// Changes the acceleration (capped at the machine's) for the moves that follow.
    pub fn set_acceleration(&mut self, acceleration: f64) {
        if acceleration.is_finite() && acceleration > 0.0 {
            self.acceleration = acceleration.min(self.limits.acceleration);
        }
    }

    /// Changes the square corner velocity for the junctions that follow.
    pub fn set_square_corner_velocity(&mut self, velocity: f64) {
        if velocity.is_finite() && velocity >= 0.0 {
            self.square_corner_velocity = velocity;
        }
    }

    /// The highest speed through the junction between two moves with unit directions `u1` and
    /// `u2` and cruise speeds `v1` and `v2`.
    pub fn junction_speed(&self, u1: [f64; 3], u2: [f64; 3], v1: f64, v2: f64) -> f64 {
        let cruise = v1.min(v2);
        let cos_theta = -(u1[0] * u2[0] + u1[1] * u2[1] + u1[2] * u2[2]);
        let sin_half = (0.5 * (1.0 - cos_theta)).max(0.0).sqrt();
        if sin_half >= 1.0 - 1e-9 {
            return cruise;
        }
        let a = self.acceleration;
        let scv = self.square_corner_velocity;
        let deviation = scv * scv * (std::f64::consts::SQRT_2 - 1.0) / a;
        let radius = deviation * sin_half / (1.0 - sin_half);
        (a * radius).sqrt().min(cruise)
    }

    /// Adds a move by `delta` (mm) that changes the extruder by `de` (mm), at `feed` mm/min.
    pub fn push(&mut self, delta: [f64; 3], de: f64, feed: f64) {
        let length = (delta[0] * delta[0] + delta[1] * delta[1] + delta[2] * delta[2]).sqrt();
        let requested = if feed > 0.0 && feed.is_finite() { feed / 60.0 } else { self.limits.max_speed_xy };
        if length < 1e-9 {
            if de != 0.0 {
                // Extruder-only moves happen with the head at rest.
                self.flush(true);
                self.seconds += de.abs() / requested;
            }
            return;
        }
        let mut cruise = requested;
        let xy = delta[0].hypot(delta[1]);
        if xy > 0.0 {
            cruise = cruise.min(self.limits.max_speed_xy * length / xy);
        }
        if delta[2] != 0.0 {
            cruise = cruise.min(self.limits.max_speed_z * length / delta[2].abs());
        }
        let unit = [delta[0] / length, delta[1] / length, delta[2] / length];
        let max_entry = match self.blocks.last() {
            Some(previous) => self.junction_speed(previous.unit, unit, previous.cruise, cruise),
            None => 0.0,
        };
        self.blocks.push(Block { length, unit, cruise, acceleration: self.acceleration, max_entry });
        if self.blocks.len() >= self.capacity {
            self.flush(false);
        }
    }

    /// Adds a pause with the head at rest.
    pub fn dwell(&mut self, seconds: f64) {
        self.flush(true);
        if seconds.is_finite() && seconds > 0.0 {
            self.seconds += seconds;
        }
    }

    /// Seconds so far, including every buffered move (planned to end at rest).
    pub fn seconds(&self) -> f64 {
        let mut copy = self.clone();
        copy.flush(true);
        copy.seconds
    }

    /// Plans everything left and returns the total in seconds.
    pub fn finish(mut self) -> f64 {
        self.flush(true);
        self.seconds
    }

    /// Plans the buffer as if it ended at rest. With `all`, finishes every move; otherwise
    /// finishes all but the last `keep` and carries the first kept move's entry speed forward.
    fn flush(&mut self, all: bool) {
        let n = self.blocks.len();
        if n == 0 {
            return;
        }
        let mut entry = vec![0.0; n + 1];
        // Backward: the speed each move may enter at and still brake for what follows.
        entry[n] = 0.0;
        for i in (0..n).rev() {
            let b = &self.blocks[i];
            entry[i] = b.max_entry.min((entry[i + 1] * entry[i + 1] + 2.0 * b.acceleration * b.length).sqrt());
        }
        // Forward: what each move can reach from its entry.
        for i in 0..n {
            let b = &self.blocks[i];
            let reachable = (entry[i] * entry[i] + 2.0 * b.acceleration * b.length).sqrt();
            entry[i + 1] = entry[i + 1].min(reachable);
        }
        let done = if all { n } else { n.saturating_sub(self.keep) };
        for i in 0..done {
            let b = &self.blocks[i];
            self.seconds += trapezoid(b.length, entry[i], entry[i + 1], b.cruise, b.acceleration);
        }
        self.blocks.drain(..done);
        if let Some(first) = self.blocks.first_mut() {
            first.max_entry = first.max_entry.min(entry[done]);
        }
    }
}

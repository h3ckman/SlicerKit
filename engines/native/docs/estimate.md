# Time and filament estimates (2026-12-10)

**Sources:** Klipper's documentation, *Kinematics* (constant-acceleration moves, trapezoid
generation, look-ahead, and the *square corner velocity* junction model with
`junction_deviation = scv² (√2 − 1) / accel`); S. Jeon, *Improving Grbl: Cornering Algorithm*
(2011), which describes the centripetal junction model; any physics text for constant-acceleration
motion.

## Model
- A move is a straight line in XYZ with a requested feed rate `F` (mm/min), plus an E change.
- Its cruise speed `v` is `F/60`, limited so no axis exceeds its maximum: `max_speed_xy` for the XY
  component and `max_speed_z` for Z. Moves with no XYZ motion (retract, unretract) take
  `|ΔE| / (F/60)`.
- Acceleration `a` is `max_acceleration` for every XYZ move (N0 has no per-feature acceleration).
- **Junction speed** between consecutive XYZ moves with unit directions `u1`, `u2`:
  `cosθ = −u1·u2`, `s = √((1 − cosθ)/2)`; if `s ≥ 1 − ε` (straight on) the limit is the smaller cruise
  speed; otherwise `R = jd · s / (1 − s)` and `v_j = √(a R)`, with `jd` from the square corner
  velocity above. A 90° corner gives exactly `scv`.
- **Look-ahead:** a backward pass from the end of the buffer (ending at rest) caps each move's entry
  speed by what it can still brake from: `v_in ≤ √(v_out² + 2 a L)`; a forward pass caps it by what
  it can reach from the previous move: `v_out ≤ √(v_in² + 2 a L)`.
- **Trapezoid time** for length `L`, entry `vi`, exit `vo`, cruise `v`: with `d1 = (v² − vi²)/2a`
  and `d2 = (v² − vo²)/2a`, if `d1 + d2 ≤ L` then `t = (v − vi)/a + (v − vo)/a + (L − d1 − d2)/v`;
  otherwise the peak is `vp = √(a L + (vi² + vo²)/2)` and `t = (vp − vi)/a + (vp − vo)/a`.
- **Bounded memory:** moves are planned in a buffer; when it holds 4096 moves, all but the last 64
  are finished (their speeds are final, as the 64 kept moves are enough to brake from any speed in
  practice), so memory doesn't grow with the print. A dwell or the end of the file flushes it at
  rest.
- Not modelled in N0: Klipper's minimum cruise ratio, pressure advance, input shaping, firmware
  rounding, heating time (waits are counted as zero).

## Filament
- `filament_mm` is the sum of positive `E` on moves that also move in XY or Z (so retract and
  unretract pairs don't count; the prime line does).
- `filament_g = filament_mm × π (d/2)² × density / 1000` (mm³ → cm³, density in g/cm³).

## Invariants (tests)
- A single 100 mm move at 50 mm/s with very high acceleration takes 2 s (± 1%).
- A move too short to reach cruise speed follows the triangle profile: `L = 10`, `a = 1000`, from
  and to rest: `t = 2√(L/a) = 0.2 s`.
- Two collinear moves take the same time as one move of their summed length.
- A 90° corner's junction speed equals the square corner velocity.
- Time is never negative and is monotonic in path length (property).
- The estimate after flushing in chunks differs from a whole-file plan by < 0.5% on a long path.

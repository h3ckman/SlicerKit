// SPDX-License-Identifier: MPL-2.0
//! The little matrix arithmetic a frame needs: column-major 4×4, as Metal, WGSL and simd
//! store them.

/// A column-major 4×4 matrix: `m[column][row]`.
#[derive(Clone, Copy, Debug, PartialEq)]
#[repr(C)]
pub struct Mat4(pub [[f32; 4]; 4]);

impl Mat4 {
    pub const IDENTITY: Mat4 = Mat4([[1.0, 0.0, 0.0, 0.0], [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.0], [0.0, 0.0, 0.0, 1.0]]);

    /// From 16 floats in column-major order.
    pub fn from_cols_array(values: &[f32; 16]) -> Mat4 {
        let mut m = [[0.0; 4]; 4];
        for (column, out) in m.iter_mut().enumerate() {
            out.copy_from_slice(&values[column * 4..column * 4 + 4]);
        }
        Mat4(m)
    }

    pub fn mul(&self, other: &Mat4) -> Mat4 {
        let mut out = [[0.0; 4]; 4];
        for column in 0..4 {
            for row in 0..4 {
                out[column][row] = (0..4).map(|k| self.0[k][row] * other.0[column][k]).sum();
            }
        }
        Mat4(out)
    }

    pub fn transform(&self, v: [f32; 4]) -> [f32; 4] {
        let mut out = [0.0; 4];
        for row in 0..4 {
            out[row] = (0..4).map(|k| self.0[k][row] * v[k]).sum();
        }
        out
    }

    /// For a rigid world-to-camera matrix: the camera's position in the world.
    pub fn view_eye(&self) -> [f32; 3] {
        // view = [R t; 0 1], so the eye is -Rᵀ t. Row r of R is (m[0][r], m[1][r], m[2][r]).
        let t = self.0[3];
        let mut eye = [0.0; 3];
        for (axis, out) in eye.iter_mut().enumerate() {
            *out = -(0..3).map(|r| self.0[axis][r] * t[r]).sum::<f32>();
        }
        eye
    }

    /// For a world-to-camera matrix: the camera's +Z axis (pointing back, away from what it
    /// looks at) in world coordinates.
    pub fn view_back(&self) -> [f32; 3] {
        [self.0[0][2], self.0[1][2], self.0[2][2]]
    }
}

pub(crate) fn normalize(v: [f32; 3]) -> [f32; 3] {
    let length = (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).sqrt();
    if length < 1e-12 { [0.0, 0.0, 1.0] } else { [v[0] / length, v[1] / length, v[2] / length] }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A look-at view like GCodeKitUI's camera: right, up, -forward rows.
    fn look_at(eye: [f32; 3], target: [f32; 3]) -> Mat4 {
        let f = normalize([target[0] - eye[0], target[1] - eye[1], target[2] - eye[2]]);
        let r = normalize([f[1], -f[0], 0.0]); // f × (0,0,1)
        let u = [r[1] * f[2] - r[2] * f[1], r[2] * f[0] - r[0] * f[2], r[0] * f[1] - r[1] * f[0]];
        let dot = |a: [f32; 3], b: [f32; 3]| a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
        Mat4([[r[0], u[0], -f[0], 0.0], [r[1], u[1], -f[1], 0.0], [r[2], u[2], -f[2], 0.0], [-dot(r, eye), -dot(u, eye), dot(f, eye), 1.0]])
    }

    #[test]
    fn eye_and_back_come_out_of_a_view_matrix() {
        let eye = [10.0, -80.0, 45.0];
        let view = look_at(eye, [20.0, 20.0, 0.0]);
        let found = view.view_eye();
        for i in 0..3 {
            assert!((found[i] - eye[i]).abs() < 1e-3, "{found:?}");
        }
        let back = view.view_back();
        let expected = normalize([eye[0] - 20.0, eye[1] - 20.0, eye[2]]);
        for i in 0..3 {
            assert!((back[i] - expected[i]).abs() < 1e-5);
        }
        let origin = view.transform([eye[0], eye[1], eye[2], 1.0]);
        assert!(origin[..3].iter().all(|v| v.abs() < 1e-3), "the eye is the camera's origin");
    }

    #[test]
    fn multiplication_is_column_major() {
        let a = Mat4::from_cols_array(&[1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 5.0, 6.0, 7.0, 1.0]);
        let b = Mat4::from_cols_array(&[2.0, 0.0, 0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 0.0, 1.0]);
        // Scale, then translate.
        assert_eq!(a.mul(&b).transform([1.0, 1.0, 1.0, 1.0]), [7.0, 8.0, 9.0, 1.0]);
        assert_eq!(Mat4::IDENTITY.mul(&a), a);
    }
}

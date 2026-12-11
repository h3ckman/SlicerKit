// SPDX-License-Identifier: MPL-2.0
//! The JavaScript API (wasm-bindgen) for the web app: the same renderer on WebGPU, drawing
//! into a `<canvas>`.
//!
//! ```js
//! const renderer = await GCodeRenderer.create(canvas);
//! renderer.setScene(points, segments, grid);   // Float32Arrays: 3 floats a point, 4 a move
//! renderer.draw(view, projection, 0, moveCount);
//! ```

use wasm_bindgen::prelude::*;
use web_sys::HtmlCanvasElement;

use crate::{Context, FrameInput, Palette, Scene, Segment, Target};

/// A G-code preview on a canvas.
#[wasm_bindgen]
pub struct GCodeRenderer {
    context: Context,
    target: Target,
    scene: Option<Scene>,
    frame: FrameInput,
    palette: Palette,
}

fn js(error: crate::Error) -> JsError {
    JsError::new(&error.to_string())
}

#[wasm_bindgen]
impl GCodeRenderer {
    /// Sets up WebGPU and a surface on `canvas`, sized to its width and height attributes.
    pub async fn create(canvas: HtmlCanvasElement) -> Result<GCodeRenderer, JsError> {
        let context = Context::new().await.map_err(js)?;
        let (width, height) = (canvas.width(), canvas.height());
        let surface = context.instance.create_surface(wgpu::SurfaceTarget::Canvas(canvas)).map_err(|e| JsError::new(&e.to_string()))?;
        let target = Target::from_surface(&context, surface, width, height).map_err(js)?;
        Ok(GCodeRenderer { context, target, scene: None, frame: FrameInput::default(), palette: Palette::default() })
    }

    /// The GPU and API in use.
    pub fn description(&self) -> String {
        self.context.adapter_description()
    }

    /// Uploads a document: `points` holds 3 floats per point (moves + 1 points), `segments`
    /// 4 per move (width, height, speed, and the info word's bits, as GCodeKit lays them out),
    /// `grid` 3 per line-list vertex.
    #[wasm_bindgen(js_name = setScene)]
    pub fn set_scene(&mut self, points: &[f32], segments: &[f32], grid: &[f32]) -> Result<(), JsError> {
        if segments.len() % 4 != 0 {
            return Err(JsError::new("segments hold four floats per move"));
        }
        // SAFETY: Segment is four 4-byte fields with f32 alignment; the bits are kept as is.
        let segments = unsafe { std::slice::from_raw_parts(segments.as_ptr().cast::<Segment>(), segments.len() / 4) };
        self.scene = Some(Scene::new(&self.context, points, segments, grid).map_err(js)?);
        Ok(())
    }

    /// GPU bytes held by the scene.
    #[wasm_bindgen(js_name = gpuBytes)]
    pub fn gpu_bytes(&self) -> f64 {
        self.scene.as_ref().map_or(0.0, |s| s.gpu_bytes() as f64)
    }

    /// Colours by line type (0), speed, fan, height, width, flow, or tool (6), with the
    /// gradient over `min...max`.
    #[wasm_bindgen(js_name = setColoring)]
    pub fn set_coloring(&mut self, coloring: u32, min: f32, max: f32) {
        self.frame.coloring = coloring;
        self.frame.range_min = min;
        self.frame.range_max = max;
    }

    /// One linear-sRGB colour per feature-table index, four floats each.
    #[wasm_bindgen(js_name = setFeatureColors)]
    pub fn set_feature_colors(&mut self, colors: &[f32]) {
        for (slot, color) in self.palette.features.iter_mut().zip(colors.chunks_exact(4)) {
            slot.copy_from_slice(color);
        }
    }

    pub fn resize(&mut self, width: u32, height: u32) -> Result<(), JsError> {
        self.target.resize(&self.context, width, height).map_err(js)
    }

    /// Draws moves `firstMove ..< firstMove + moveCount` from a camera (column-major
    /// matrices, depth 0…1).
    pub fn draw(&mut self, view: &[f32], projection: &[f32], first_move: u32, move_count: u32) -> Result<(), JsError> {
        self.frame.view = view.try_into().map_err(|_| JsError::new("view needs 16 floats"))?;
        self.frame.projection = projection.try_into().map_err(|_| JsError::new("projection needs 16 floats"))?;
        self.frame.first_move = first_move;
        self.frame.move_count = move_count;
        self.target.draw(&self.context, self.scene.as_ref(), &self.frame, &self.palette).map_err(js)
    }
}

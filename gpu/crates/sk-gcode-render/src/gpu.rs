// SPDX-License-Identifier: MPL-2.0
//! The device, a document's buffers, and the targets frames are drawn into.

use std::fmt;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

use crate::math::{Mat4, normalize};

/// One move as the shaders read it: 16 bytes, next to the 12-byte points GCodeKit stores.
/// The same layout as GCodeKitUI's `GPUSegment` and `SKGRSegment`.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Segment {
    pub width: f32,
    pub height: f32,
    /// Millimetres per second.
    pub speed: f32,
    /// Kind (bits 0–7), feature-table index (8–15), tool (16–23), fan 0–255 (24–31).
    pub info: u32,
}

impl Segment {
    pub fn new(kind: u8, feature: u8, tool: u8, fan: u8, width: f32, height: f32, speed: f32) -> Segment {
        Segment {
            width,
            height,
            speed,
            info: u32::from(kind) | (u32::from(feature) << 8) | (u32::from(tool) << 16) | (u32::from(fan) << 24),
        }
    }
}

/// Colours in linear sRGB, and which line types show. The layout is the shader's uniform
/// block byte for byte (`SKGRPalette`), so it's uploaded as is.
#[repr(C)]
#[derive(Clone, Copy, PartialEq)]
pub struct Palette {
    /// By feature-table index.
    pub features: [[f32; 4]; 256],
    /// Five stops for the numeric colourings.
    pub gradient: [[f32; 4]; 5],
    pub tools: [[f32; 4]; 16],
    pub travel: [f32; 4],
    pub marker: [f32; 4],
    /// The bed grid, already blended over the background.
    pub bed: [f32; 4],
    pub background: [f32; 4],
    /// Nonzero where the line type at that feature-table index shows.
    pub visible: [u8; 256],
}

impl Default for Palette {
    fn default() -> Palette {
        let white = [1.0, 1.0, 1.0, 1.0];
        Palette {
            features: [white; 256],
            gradient: [white; 5],
            tools: [white; 16],
            travel: [0.2, 0.4, 1.0, 1.0],
            marker: white,
            bed: [0.3, 0.3, 0.3, 1.0],
            background: [0.1, 0.1, 0.11, 1.0],
            visible: [1; 256],
        }
    }
}

impl fmt::Debug for Palette {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Palette").field("background", &self.background).finish_non_exhaustive()
    }
}

/// What one frame draws: the camera's matrices and which moves show how (`SKGRFrame`).
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct FrameInput {
    /// World-to-camera, column-major. Rigid (rotation and translation only).
    pub view: [f32; 16],
    /// Camera-to-clip, column-major, with a 0…1 depth range (Metal's, Vulkan's and WebGPU's).
    pub projection: [f32; 16],
    /// The tool marker's tip (xyz) and height in millimetres (w); w ≤ 0 hides it.
    pub marker: [f32; 4],
    pub first_move: u32,
    pub move_count: u32,
    /// `crate::coloring`.
    pub coloring: u32,
    /// Tools in use (1–16), for the tool colouring.
    pub tool_count: u32,
    /// The value range the gradient spans, for the numeric colourings.
    pub range_min: f32,
    pub range_max: f32,
    /// Nonzero draws travel moves as lines.
    pub show_travel: u32,
    pub reserved: u32,
}

impl Default for FrameInput {
    fn default() -> FrameInput {
        let identity: [f32; 16] = [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0];
        FrameInput {
            view: identity,
            projection: identity,
            marker: [0.0; 4],
            first_move: 0,
            move_count: 0,
            coloring: 0,
            tool_count: 1,
            range_min: 0.0,
            range_max: 1.0,
            show_travel: 0,
            reserved: 0,
        }
    }
}

/// The `Frame` uniform block in the shader.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct FrameUniforms {
    pub view_projection: [[f32; 4]; 4],
    pub eye: [f32; 4],
    pub light: [f32; 4],
    pub marker: [f32; 4],
    pub first_move: u32,
    pub coloring: u32,
    pub tool_count: u32,
    pub pad0: u32,
    pub range_min: f32,
    pub range_max: f32,
    pub pad1: f32,
    pub pad2: f32,
}

impl FrameUniforms {
    pub(crate) fn new(input: &FrameInput) -> FrameUniforms {
        let view = Mat4::from_cols_array(&input.view);
        let projection = Mat4::from_cols_array(&input.projection);
        let eye = view.view_eye();
        let back = view.view_back();
        // A light above and behind the viewer, as GCodeKitUI's Metal renderer places it.
        let light = normalize([back[0], back[1], back[2] + 1.2]);
        FrameUniforms {
            view_projection: projection.mul(&view).0,
            eye: [eye[0], eye[1], eye[2], 1.0],
            light: [light[0], light[1], light[2], 0.0],
            marker: input.marker,
            first_move: input.first_move,
            coloring: input.coloring,
            tool_count: input.tool_count.clamp(1, 16),
            pad0: 0,
            range_min: input.range_min,
            range_max: input.range_max,
            pad1: 0.0,
            pad2: 0.0,
        }
    }
}

/// Why something couldn't be done.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Error {
    /// No GPU, or one without what the renderer needs.
    Unavailable(String),
    /// The arguments don't describe a valid scene or frame.
    InvalidArgument(String),
    /// The scene needs more GPU memory than the device allows or has.
    OutOfMemory(String),
    /// The surface went away (the window closed or the app went to the background).
    SurfaceLost(String),
    /// Anything else the GPU reported.
    Gpu(String),
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Error::Unavailable(m) => write!(f, "GPU unavailable: {m}"),
            Error::InvalidArgument(m) => write!(f, "invalid argument: {m}"),
            Error::OutOfMemory(m) => write!(f, "out of GPU memory: {m}"),
            Error::SurfaceLost(m) => write!(f, "surface lost: {m}"),
            Error::Gpu(m) => write!(f, "GPU error: {m}"),
        }
    }
}

impl std::error::Error for Error {}

pub(crate) const DEPTH_FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Depth32Float;
const SAMPLE_COUNT: u32 = 4;
const BEAD_INDEX_COUNT: u32 = 48;

/// The four pipelines for one colour format and sample count.
struct Pipelines {
    format: wgpu::TextureFormat,
    samples: u32,
    bead: wgpu::RenderPipeline,
    marker: wgpu::RenderPipeline,
    travel: wgpu::RenderPipeline,
    grid: wgpu::RenderPipeline,
}

/// The device, the queue and what every view shares: the shader, the bead's index list and
/// the tool marker's mesh. Make one and share it; pipelines are built on first use per
/// colour format.
pub struct Context {
    // Surfaces are made from it on Apple platforms, Android and the web; Linux only draws offscreen.
    #[cfg_attr(not(any(target_vendor = "apple", target_os = "android", target_arch = "wasm32")), allow(dead_code))]
    pub(crate) instance: wgpu::Instance,
    pub(crate) adapter: wgpu::Adapter,
    pub(crate) device: wgpu::Device,
    pub(crate) queue: wgpu::Queue,
    layout: wgpu::BindGroupLayout,
    pipeline_layout: wgpu::PipelineLayout,
    module: wgpu::ShaderModule,
    bead_indices: wgpu::Buffer,
    marker_mesh: wgpu::Buffer,
    marker_vertex_count: u32,
    pipelines: Mutex<Vec<Arc<Pipelines>>>,
    next_scene: AtomicU64,
}

impl fmt::Debug for Context {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Context").field("adapter", &self.adapter.get_info().name).finish_non_exhaustive()
    }
}

impl Context {
    /// Finds a GPU and sets it up. On the web this must be awaited; elsewhere
    /// [`Context::new_blocking`] does the same.
    pub async fn new() -> Result<Context, Error> {
        let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor::from_env_or_default());
        let adapter = instance
            .request_adapter(&wgpu::RequestAdapterOptions {
                power_preference: wgpu::PowerPreference::HighPerformance,
                force_fallback_adapter: false,
                compatible_surface: None,
            })
            .await
            .map_err(|e| Error::Unavailable(e.to_string()))?;
        Context::with_adapter(instance, adapter).await
    }

    #[cfg(not(target_arch = "wasm32"))]
    pub fn new_blocking() -> Result<Context, Error> {
        pollster::block_on(Context::new())
    }

    async fn with_adapter(instance: wgpu::Instance, adapter: wgpu::Adapter) -> Result<Context, Error> {
        let downlevel = adapter.get_downlevel_capabilities();
        if !downlevel.flags.contains(wgpu::DownlevelFlags::VERTEX_STORAGE) {
            return Err(Error::Unavailable("the GPU can't read storage buffers in vertex shaders".into()));
        }
        let supported = adapter.limits();
        // Modest defaults that every target meets, with the adapter's own texture sizes (big
        // iPad drawables) and buffer sizes (a plate of millions of moves).
        let limits = wgpu::Limits {
            max_storage_buffer_binding_size: supported.max_storage_buffer_binding_size,
            max_buffer_size: supported.max_buffer_size,
            ..wgpu::Limits::downlevel_defaults().using_resolution(supported.clone())
        };
        let (device, queue) = adapter
            .request_device(&wgpu::DeviceDescriptor {
                label: Some("G-code preview"),
                required_features: wgpu::Features::empty(),
                required_limits: limits,
                memory_hints: wgpu::MemoryHints::MemoryUsage,
                trace: wgpu::Trace::Off,
            })
            .await
            .map_err(|e| Error::Unavailable(e.to_string()))?;

        // SAFETY: the shader is ours and has no loops, and every index it computes is in range
        // by construction: `Target::draw` rejects move ranges past the scene's end (so `m + 1`
        // is a point), features and tools are 8-bit fields (the palette has 256 entries, 16 tool
        // slots indexed through `min(tool, tool_count - 1)` with tool_count clamped to 1…16),
        // and the gradient index is capped at 3. Without the checks naga would otherwise add to
        // every storage and uniform read, the vertex stage is as cheap as the Metal renderer's.
        let module = unsafe {
            device.create_shader_module_trusted(
                wgpu::ShaderModuleDescriptor { label: Some("gcode.wgsl"), source: wgpu::ShaderSource::Wgsl(crate::SHADER_SOURCE.into()) },
                wgpu::ShaderRuntimeChecks::unchecked(),
            )
        };
        let uniform = |binding| wgpu::BindGroupLayoutEntry {
            binding,
            visibility: wgpu::ShaderStages::VERTEX_FRAGMENT,
            ty: wgpu::BindingType::Buffer { ty: wgpu::BufferBindingType::Uniform, has_dynamic_offset: false, min_binding_size: None },
            count: None,
        };
        let storage = |binding| wgpu::BindGroupLayoutEntry {
            binding,
            visibility: wgpu::ShaderStages::VERTEX,
            ty: wgpu::BindingType::Buffer {
                ty: wgpu::BufferBindingType::Storage { read_only: true },
                has_dynamic_offset: false,
                min_binding_size: None,
            },
            count: None,
        };
        let layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("G-code preview"),
            entries: &[uniform(0), uniform(1), storage(2), storage(3)],
        });
        let pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("G-code preview"),
            bind_group_layouts: &[&layout],
            push_constant_ranges: &[],
        });

        let indices = bead_indices();
        let bead_indices = buffer_with(&device, "bead indices", as_bytes(&indices), wgpu::BufferUsages::INDEX);
        let mesh = marker_mesh();
        let marker_mesh = buffer_with(&device, "tool marker", as_bytes(&mesh), wgpu::BufferUsages::VERTEX);

        Ok(Context {
            instance,
            adapter,
            device,
            queue,
            layout,
            pipeline_layout,
            module,
            bead_indices,
            marker_mesh,
            marker_vertex_count: (mesh.len() / 2) as u32,
            pipelines: Mutex::new(Vec::new()),
            next_scene: AtomicU64::new(1),
        })
    }

    /// The GPU and API in use, such as "Apple M3 Max (Metal)".
    pub fn adapter_description(&self) -> String {
        let info = self.adapter.get_info();
        format!("{} ({:?})", info.name, info.backend)
    }

    /// The most moves one scene can hold on this device.
    pub fn max_moves(&self) -> u64 {
        let limits = self.device.limits();
        let binding = u64::from(limits.max_storage_buffer_binding_size).min(limits.max_buffer_size);
        (binding / std::mem::size_of::<Segment>() as u64).min(binding / 12 - 1)
    }

    fn sample_count(&self, format: wgpu::TextureFormat) -> u32 {
        let color = self.adapter.get_texture_format_features(format).flags;
        let depth = self.adapter.get_texture_format_features(DEPTH_FORMAT).flags;
        if color.sample_count_supported(SAMPLE_COUNT) && depth.sample_count_supported(SAMPLE_COUNT) { SAMPLE_COUNT } else { 1 }
    }

    fn pipelines(&self, format: wgpu::TextureFormat, samples: u32) -> Arc<Pipelines> {
        let mut cache = self.pipelines.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(found) = cache.iter().find(|p| p.format == format && p.samples == samples) {
            return found.clone();
        }
        let make = |label: &str, vertex: &str, fragment: &str, topology, buffers: &[wgpu::VertexBufferLayout<'_>]| {
            self.device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
                label: Some(label),
                layout: Some(&self.pipeline_layout),
                vertex: wgpu::VertexState {
                    module: &self.module,
                    entry_point: Some(vertex),
                    compilation_options: Default::default(),
                    buffers,
                },
                primitive: wgpu::PrimitiveState { topology, cull_mode: None, ..Default::default() },
                depth_stencil: Some(wgpu::DepthStencilState {
                    format: DEPTH_FORMAT,
                    depth_write_enabled: true,
                    depth_compare: wgpu::CompareFunction::Less,
                    stencil: Default::default(),
                    bias: Default::default(),
                }),
                multisample: wgpu::MultisampleState { count: samples, ..Default::default() },
                fragment: Some(wgpu::FragmentState {
                    module: &self.module,
                    entry_point: Some(fragment),
                    compilation_options: Default::default(),
                    targets: &[Some(wgpu::ColorTargetState { format, blend: None, write_mask: wgpu::ColorWrites::ALL })],
                }),
                multiview: None,
                cache: None,
            })
        };
        let marker_attributes = wgpu::vertex_attr_array![0 => Float32x3, 1 => Float32x3];
        let grid_attributes = wgpu::vertex_attr_array![0 => Float32x3];
        let marker_layout =
            wgpu::VertexBufferLayout { array_stride: 24, step_mode: wgpu::VertexStepMode::Vertex, attributes: &marker_attributes };
        let grid_layout =
            wgpu::VertexBufferLayout { array_stride: 12, step_mode: wgpu::VertexStepMode::Vertex, attributes: &grid_attributes };
        let triangles = wgpu::PrimitiveTopology::TriangleList;
        let lines = wgpu::PrimitiveTopology::LineList;
        let pipelines = Arc::new(Pipelines {
            format,
            samples,
            bead: make("beads", "bead_vertex", "shaded_fragment", triangles, &[]),
            marker: make("tool marker", "marker_vertex", "shaded_fragment", triangles, &[marker_layout]),
            travel: make("travel moves", "travel_vertex", "line_fragment", lines, &[]),
            grid: make("bed grid", "grid_vertex", "line_fragment", lines, &[grid_layout]),
        });
        cache.push(pipelines.clone());
        pipelines
    }

    /// Waits until the GPU has finished everything submitted so far.
    #[cfg(not(target_arch = "wasm32"))]
    pub fn wait_idle(&self) -> Result<(), Error> {
        self.device.poll(wgpu::PollType::Wait).map(|_| ()).map_err(|e| Error::Gpu(e.to_string()))
    }

    /// Runs `body`, turning the GPU errors it causes into an [`Error`].
    fn checked<T>(&self, body: impl FnOnce() -> T) -> Result<T, Error> {
        self.device.push_error_scope(wgpu::ErrorFilter::OutOfMemory);
        self.device.push_error_scope(wgpu::ErrorFilter::Validation);
        let value = body();
        let validation = self.device.pop_error_scope();
        let memory = self.device.pop_error_scope();
        #[cfg(not(target_arch = "wasm32"))]
        {
            if let Some(error) = pollster::block_on(memory) {
                return Err(Error::OutOfMemory(error.to_string()));
            }
            if let Some(error) = pollster::block_on(validation) {
                return Err(Error::Gpu(error.to_string()));
            }
        }
        #[cfg(target_arch = "wasm32")]
        drop((validation, memory));
        Ok(value)
    }
}

/// One document's moves on the GPU: 28 bytes a move, uploaded once.
pub struct Scene {
    id: u64,
    points: wgpu::Buffer,
    segments: wgpu::Buffer,
    grid: Option<wgpu::Buffer>,
    grid_vertex_count: u32,
    move_count: u32,
}

impl fmt::Debug for Scene {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Scene").field("moves", &self.move_count).field("gpu_bytes", &self.gpu_bytes()).finish()
    }
}

impl Scene {
    /// Uploads a document's moves straight from the caller's memory (one copy, into GPU
    /// memory). `points` holds `segments.len() + 1` points as packed x, y, z; move `m` runs
    /// from point `m` to point `m + 1`. `grid` holds line-list vertices for the bed, packed
    /// the same way, and may be empty.
    pub fn new(context: &Context, points: &[f32], segments: &[Segment], grid: &[f32]) -> Result<Scene, Error> {
        if segments.is_empty() {
            return Err(Error::InvalidArgument("a scene needs at least one move".into()));
        }
        if points.len() != (segments.len() + 1) * 3 {
            return Err(Error::InvalidArgument(format!(
                "{} moves need {} point floats, not {}",
                segments.len(),
                (segments.len() + 1) * 3,
                points.len()
            )));
        }
        if grid.len() % 6 != 0 {
            return Err(Error::InvalidArgument("grid vertices come in pairs of three floats".into()));
        }
        let max = context.max_moves();
        if segments.len() as u64 > max || segments.len() > u32::MAX as usize - 1 {
            return Err(Error::OutOfMemory(format!("{} moves; this device's buffers hold at most {max}", segments.len())));
        }
        let storage = wgpu::BufferUsages::STORAGE;
        let (points, segments_buffer, grid_buffer) = context.checked(|| {
            let points = buffer_with(&context.device, "points", as_bytes(points), storage);
            let segments_buffer = buffer_with(&context.device, "segments", as_bytes(segments), storage);
            let grid_buffer =
                (!grid.is_empty()).then(|| buffer_with(&context.device, "bed grid", as_bytes(grid), wgpu::BufferUsages::VERTEX));
            (points, segments_buffer, grid_buffer)
        })?;
        Ok(Scene {
            id: context.next_scene.fetch_add(1, Ordering::Relaxed),
            points,
            segments: segments_buffer,
            grid: grid_buffer,
            grid_vertex_count: (grid.len() / 3) as u32,
            move_count: segments.len() as u32,
        })
    }

    pub fn move_count(&self) -> u32 {
        self.move_count
    }

    /// Bytes on the GPU for this document.
    pub fn gpu_bytes(&self) -> u64 {
        self.points.size() + self.segments.size() + self.grid.as_ref().map_or(0, |g| g.size())
    }
}

enum Output {
    Surface { surface: wgpu::Surface<'static>, config: wgpu::SurfaceConfiguration },
    Offscreen { texture: wgpu::Texture },
}

/// Where frames go: a window's surface or an offscreen texture. Each target keeps its own
/// uniforms, so several views can draw the same scene.
pub struct Target {
    output: Output,
    /// The format pipelines render in (sRGB, so the shaders' linear colours are encoded).
    format: wgpu::TextureFormat,
    width: u32,
    height: u32,
    samples: u32,
    pipelines: Arc<Pipelines>,
    multisampled: Option<wgpu::TextureView>,
    depth: wgpu::TextureView,
    frame_uniforms: wgpu::Buffer,
    palette_uniforms: wgpu::Buffer,
    palette: Option<Box<Palette>>,
    bind_group: Option<(u64, wgpu::BindGroup)>,
}

impl fmt::Debug for Target {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Target")
            .field("format", &self.format)
            .field("width", &self.width)
            .field("height", &self.height)
            .field("samples", &self.samples)
            .finish_non_exhaustive()
    }
}

impl Target {
    /// Draws into a `CAMetalLayer`, which the caller keeps alive for as long as the target.
    ///
    /// # Safety
    /// `layer` must point to a `CAMetalLayer`.
    #[cfg(target_vendor = "apple")]
    pub unsafe fn from_metal_layer(context: &Context, layer: *mut std::ffi::c_void, width: u32, height: u32) -> Result<Target, Error> {
        if layer.is_null() {
            return Err(Error::InvalidArgument("no layer".into()));
        }
        // SAFETY: the caller promises a live CAMetalLayer.
        let surface = unsafe { context.instance.create_surface_unsafe(wgpu::SurfaceTargetUnsafe::CoreAnimationLayer(layer)) }
            .map_err(|e| Error::Unavailable(e.to_string()))?;
        Target::from_surface(context, surface, width, height)
    }

    /// Draws into an Android `ANativeWindow` (from a `SurfaceView`'s `Surface`), which the
    /// caller keeps alive (holds a reference to) for as long as the target.
    ///
    /// # Safety
    /// `window` must point to an `ANativeWindow`.
    #[cfg(target_os = "android")]
    pub unsafe fn from_android_window(context: &Context, window: *mut std::ffi::c_void, width: u32, height: u32) -> Result<Target, Error> {
        use raw_window_handle::{AndroidDisplayHandle, AndroidNdkWindowHandle, RawDisplayHandle, RawWindowHandle};
        let window = std::ptr::NonNull::new(window).ok_or_else(|| Error::InvalidArgument("no window".into()))?;
        let target = wgpu::SurfaceTargetUnsafe::RawHandle {
            raw_display_handle: RawDisplayHandle::Android(AndroidDisplayHandle::new()),
            raw_window_handle: RawWindowHandle::AndroidNdk(AndroidNdkWindowHandle::new(window)),
        };
        // SAFETY: the caller promises a live ANativeWindow.
        let surface = unsafe { context.instance.create_surface_unsafe(target) }.map_err(|e| Error::Unavailable(e.to_string()))?;
        Target::from_surface(context, surface, width, height)
    }

    /// Draws into a surface made by the caller (on the web, from a `<canvas>`).
    pub fn from_surface(context: &Context, surface: wgpu::Surface<'static>, width: u32, height: u32) -> Result<Target, Error> {
        let capabilities = surface.get_capabilities(&context.adapter);
        let format = capabilities
            .formats
            .iter()
            .copied()
            .find(|f| f.is_srgb())
            .or_else(|| capabilities.formats.first().copied())
            .ok_or_else(|| Error::Unavailable("the surface offers no format".into()))?;
        // WebGPU canvases offer only linear formats: render through an sRGB view of one.
        let view_format = format.add_srgb_suffix();
        let alpha_mode = if capabilities.alpha_modes.contains(&wgpu::CompositeAlphaMode::Opaque) {
            wgpu::CompositeAlphaMode::Opaque
        } else {
            capabilities.alpha_modes.first().copied().unwrap_or(wgpu::CompositeAlphaMode::Auto)
        };
        let config = wgpu::SurfaceConfiguration {
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            format,
            width: width.max(1),
            height: height.max(1),
            present_mode: wgpu::PresentMode::Fifo,
            desired_maximum_frame_latency: 2,
            alpha_mode,
            view_formats: if view_format == format { vec![] } else { vec![view_format] },
        };
        context.checked(|| surface.configure(&context.device, &config))?;
        Ok(Target::with_output(context, Output::Surface { surface, config }, view_format, width, height))
    }

    /// Draws into a texture that [`Target::read_pixels`] reads back (tests, snapshots,
    /// benchmarks).
    pub fn offscreen(context: &Context, width: u32, height: u32) -> Result<Target, Error> {
        let format = wgpu::TextureFormat::Rgba8UnormSrgb;
        let texture = context.checked(|| offscreen_texture(context, format, width, height))?;
        Ok(Target::with_output(context, Output::Offscreen { texture }, format, width, height))
    }

    fn with_output(context: &Context, output: Output, format: wgpu::TextureFormat, width: u32, height: u32) -> Target {
        let samples = context.sample_count(format);
        let (width, height) = (width.max(1), height.max(1));
        let uniform = |label, size: usize| {
            context.device.create_buffer(&wgpu::BufferDescriptor {
                label: Some(label),
                size: size as u64,
                usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
                mapped_at_creation: false,
            })
        };
        let (multisampled, depth) = attachments(context, format, samples, width, height);
        Target {
            output,
            format,
            width,
            height,
            samples,
            pipelines: context.pipelines(format, samples),
            multisampled,
            depth,
            frame_uniforms: uniform("frame", std::mem::size_of::<FrameUniforms>()),
            palette_uniforms: uniform("palette", std::mem::size_of::<Palette>()),
            palette: None,
            bind_group: None,
        }
    }

    pub fn size(&self) -> (u32, u32) {
        (self.width, self.height)
    }

    /// 4 with MSAA, 1 without.
    pub fn sample_count(&self) -> u32 {
        self.samples
    }

    /// Follows the drawable's size in pixels.
    pub fn resize(&mut self, context: &Context, width: u32, height: u32) -> Result<(), Error> {
        let (width, height) = (width.max(1), height.max(1));
        if (width, height) == (self.width, self.height) {
            return Ok(());
        }
        match &mut self.output {
            Output::Surface { surface, config } => {
                config.width = width;
                config.height = height;
                context.checked(|| surface.configure(&context.device, config))?;
            }
            Output::Offscreen { texture } => {
                *texture = context.checked(|| offscreen_texture(context, self.format, width, height))?;
            }
        }
        (self.multisampled, self.depth) = attachments(context, self.format, self.samples, width, height);
        self.width = width;
        self.height = height;
        Ok(())
    }

    /// Draws one frame and, for a surface, presents it. With no scene, it clears to the
    /// background.
    pub fn draw(&mut self, context: &Context, scene: Option<&Scene>, frame: &FrameInput, palette: &Palette) -> Result<(), Error> {
        if let Some(scene) = scene {
            let end = u64::from(frame.first_move) + u64::from(frame.move_count);
            if end > u64::from(scene.move_count) {
                return Err(Error::InvalidArgument(format!("moves {}..{end} of {}", frame.first_move, scene.move_count)));
            }
        }
        let surface_texture = match &mut self.output {
            Output::Surface { surface, config } => match surface.get_current_texture() {
                Ok(texture) => Some(texture),
                Err(wgpu::SurfaceError::Timeout) => return Ok(()),
                Err(wgpu::SurfaceError::Outdated | wgpu::SurfaceError::Lost) => {
                    surface.configure(&context.device, config);
                    Some(surface.get_current_texture().map_err(|e| Error::SurfaceLost(e.to_string()))?)
                }
                Err(e) => return Err(Error::SurfaceLost(e.to_string())),
            },
            Output::Offscreen { .. } => None,
        };
        let view = match (&surface_texture, &self.output) {
            (Some(texture), _) => {
                texture.texture.create_view(&wgpu::TextureViewDescriptor { format: Some(self.format), ..Default::default() })
            }
            (None, Output::Offscreen { texture }) => texture.create_view(&Default::default()),
            (None, Output::Surface { .. }) => unreachable!("a surface target always has a texture here"),
        };

        let uniforms = FrameUniforms::new(frame);
        context.queue.write_buffer(&self.frame_uniforms, 0, as_bytes(std::slice::from_ref(&uniforms)));
        if self.palette.as_deref() != Some(palette) {
            context.queue.write_buffer(&self.palette_uniforms, 0, as_bytes(std::slice::from_ref(palette)));
            self.palette = Some(Box::new(*palette));
        }
        if let Some(scene) = scene {
            if self.bind_group.as_ref().map(|(id, _)| *id) != Some(scene.id) {
                let group = context.device.create_bind_group(&wgpu::BindGroupDescriptor {
                    label: Some("G-code preview"),
                    layout: &context.layout,
                    entries: &[
                        wgpu::BindGroupEntry { binding: 0, resource: self.frame_uniforms.as_entire_binding() },
                        wgpu::BindGroupEntry { binding: 1, resource: self.palette_uniforms.as_entire_binding() },
                        wgpu::BindGroupEntry { binding: 2, resource: scene.points.as_entire_binding() },
                        wgpu::BindGroupEntry { binding: 3, resource: scene.segments.as_entire_binding() },
                    ],
                });
                self.bind_group = Some((scene.id, group));
            }
        } else {
            self.bind_group = None;
        }

        let mut encoder = context.device.create_command_encoder(&wgpu::CommandEncoderDescriptor { label: Some("G-code frame") });
        {
            let background = palette.background;
            let (attachment, resolve) = match &self.multisampled {
                Some(multisampled) => (multisampled, Some(&view)),
                None => (&view, None),
            };
            let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("G-code preview"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: attachment,
                    depth_slice: None,
                    resolve_target: resolve,
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Clear(wgpu::Color {
                            r: f64::from(background[0]),
                            g: f64::from(background[1]),
                            b: f64::from(background[2]),
                            a: 1.0,
                        }),
                        store: if resolve.is_some() { wgpu::StoreOp::Discard } else { wgpu::StoreOp::Store },
                    },
                })],
                depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
                    view: &self.depth,
                    depth_ops: Some(wgpu::Operations { load: wgpu::LoadOp::Clear(1.0), store: wgpu::StoreOp::Discard }),
                    stencil_ops: None,
                }),
                timestamp_writes: None,
                occlusion_query_set: None,
            });
            if let (Some(scene), Some((_, group))) = (scene, &self.bind_group) {
                let pipelines = &self.pipelines;
                pass.set_bind_group(0, group, &[]);
                if let Some(grid) = &scene.grid {
                    pass.set_pipeline(&pipelines.grid);
                    pass.set_vertex_buffer(0, grid.slice(..));
                    pass.draw(0..scene.grid_vertex_count, 0..1);
                }
                if frame.move_count > 0 {
                    pass.set_pipeline(&pipelines.bead);
                    pass.set_index_buffer(context.bead_indices.slice(..), wgpu::IndexFormat::Uint16);
                    pass.draw_indexed(0..BEAD_INDEX_COUNT, 0, 0..frame.move_count);
                    if frame.show_travel != 0 {
                        pass.set_pipeline(&pipelines.travel);
                        pass.draw(0..2, 0..frame.move_count);
                    }
                }
                if frame.marker[3] > 0.0 {
                    pass.set_pipeline(&pipelines.marker);
                    pass.set_vertex_buffer(0, context.marker_mesh.slice(..));
                    pass.draw(0..context.marker_vertex_count, 0..1);
                }
            }
        }
        context.queue.submit([encoder.finish()]);
        if let Some(texture) = surface_texture {
            texture.present();
        }
        Ok(())
    }

    /// An offscreen target's pixels, RGBA8 in sRGB, rows top to bottom.
    #[cfg(not(target_arch = "wasm32"))]
    pub fn read_pixels(&self, context: &Context) -> Result<Vec<u8>, Error> {
        let Output::Offscreen { texture } = &self.output else {
            return Err(Error::InvalidArgument("only offscreen targets can be read back".into()));
        };
        let row = self.width * 4;
        let padded = row.div_ceil(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT) * wgpu::COPY_BYTES_PER_ROW_ALIGNMENT;
        let buffer = context.device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("read back"),
            size: u64::from(padded) * u64::from(self.height),
            usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
            mapped_at_creation: false,
        });
        let mut encoder = context.device.create_command_encoder(&Default::default());
        encoder.copy_texture_to_buffer(
            texture.as_image_copy(),
            wgpu::TexelCopyBufferInfo {
                buffer: &buffer,
                layout: wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(padded), rows_per_image: None },
            },
            wgpu::Extent3d { width: self.width, height: self.height, depth_or_array_layers: 1 },
        );
        context.queue.submit([encoder.finish()]);
        let slice = buffer.slice(..);
        let (sender, receiver) = std::sync::mpsc::channel();
        slice.map_async(wgpu::MapMode::Read, move |result| {
            let _ = sender.send(result);
        });
        context.wait_idle()?;
        receiver.recv().map_err(|e| Error::Gpu(e.to_string()))?.map_err(|e| Error::Gpu(e.to_string()))?;
        let mapped = slice.get_mapped_range();
        let mut pixels = Vec::with_capacity((row * self.height) as usize);
        for line in mapped.chunks(padded as usize) {
            pixels.extend_from_slice(&line[..row as usize]);
        }
        drop(mapped);
        buffer.unmap();
        Ok(pixels)
    }
}

fn offscreen_texture(context: &Context, format: wgpu::TextureFormat, width: u32, height: u32) -> wgpu::Texture {
    context.device.create_texture(&wgpu::TextureDescriptor {
        label: Some("offscreen"),
        size: wgpu::Extent3d { width: width.max(1), height: height.max(1), depth_or_array_layers: 1 },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
        view_formats: &[],
    })
}

/// The multisampled colour texture (with MSAA) and the depth texture for a size.
fn attachments(
    context: &Context,
    format: wgpu::TextureFormat,
    samples: u32,
    width: u32,
    height: u32,
) -> (Option<wgpu::TextureView>, wgpu::TextureView) {
    let texture = |label, format, samples| {
        context
            .device
            .create_texture(&wgpu::TextureDescriptor {
                label: Some(label),
                size: wgpu::Extent3d { width, height, depth_or_array_layers: 1 },
                mip_level_count: 1,
                sample_count: samples,
                dimension: wgpu::TextureDimension::D2,
                format,
                usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
                view_formats: &[],
            })
            .create_view(&Default::default())
    };
    let multisampled = (samples > 1).then(|| texture("multisampled colour", format, samples));
    (multisampled, texture("depth", DEPTH_FORMAT, samples))
}

fn buffer_with(device: &wgpu::Device, label: &str, contents: &[u8], usage: wgpu::BufferUsages) -> wgpu::Buffer {
    let size = (contents.len() as u64).div_ceil(wgpu::COPY_BUFFER_ALIGNMENT) * wgpu::COPY_BUFFER_ALIGNMENT;
    let buffer = device.create_buffer(&wgpu::BufferDescriptor { label: Some(label), size: size.max(4), usage, mapped_at_creation: true });
    buffer.slice(..).get_mapped_range_mut()[..contents.len()].copy_from_slice(contents);
    buffer.unmap();
    buffer
}

/// The bytes of plain `#[repr(C)]` values (floats, integers and arrays of them, no padding).
pub(crate) fn as_bytes<T: Copy>(values: &[T]) -> &[u8] {
    // SAFETY: every T passed here is a padding-free repr(C) aggregate of f32, u32, u16 and u8.
    unsafe { std::slice::from_raw_parts(values.as_ptr().cast::<u8>(), std::mem::size_of_val(values)) }
}

/// The bead: ring 0–3 at the start (top, side, bottom, other side), ring 4–7 at the end,
/// tips 8 and 9 beyond each end. 48 indices.
pub(crate) fn bead_indices() -> Vec<u16> {
    let mut indices = Vec::with_capacity(BEAD_INDEX_COUNT as usize);
    for corner in 0..4u16 {
        let next = (corner + 1) % 4;
        indices.extend_from_slice(&[corner, next, 4 + next, corner, 4 + next, 4 + corner]);
        indices.extend_from_slice(&[8, next, corner, 9, 4 + corner, 4 + next]);
    }
    indices
}

/// The tool marker: a cone with its tip at the origin, one unit tall, as position and normal
/// pairs (triangle list).
pub(crate) fn marker_mesh() -> Vec<[f32; 3]> {
    let sides = 20;
    let radius = 0.35f32;
    let up = [0.0, 0.0, 1.0];
    let mut mesh = Vec::with_capacity(sides * 12);
    for side in 0..sides {
        let a0 = side as f32 / sides as f32 * std::f32::consts::TAU;
        let a1 = (side + 1) as f32 / sides as f32 * std::f32::consts::TAU;
        let rim0 = [radius * a0.cos(), radius * a0.sin(), 1.0];
        let rim1 = [radius * a1.cos(), radius * a1.sin(), 1.0];
        let n0 = normalize([a0.cos(), a0.sin(), -radius]);
        let n1 = normalize([a1.cos(), a1.sin(), -radius]);
        let tip = normalize([n0[0] + n1[0], n0[1] + n1[1], n0[2] + n1[2]]);
        for (position, normal) in [([0.0; 3], tip), (rim0, n0), (rim1, n1), (up, up), (rim1, up), (rim0, up)] {
            mesh.push(position);
            mesh.push(normal);
        }
    }
    mesh
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn layouts_match_the_header_and_the_shader() {
        assert_eq!(std::mem::size_of::<Segment>(), 16);
        assert_eq!(std::mem::size_of::<Palette>(), 4752);
        assert_eq!(std::mem::offset_of!(Palette, gradient), 4096);
        assert_eq!(std::mem::offset_of!(Palette, tools), 4176);
        assert_eq!(std::mem::offset_of!(Palette, travel), 4432);
        assert_eq!(std::mem::offset_of!(Palette, visible), 4496);
        assert_eq!(std::mem::size_of::<FrameUniforms>(), 144);
        assert_eq!(std::mem::size_of::<FrameInput>(), 176);
    }

    #[test]
    fn segments_pack_like_gcodekit() {
        let s = Segment::new(1, 3, 2, 255, 0.45, 0.2, 30.0);
        assert_eq!(s.info & 0xff, 1);
        assert_eq!((s.info >> 8) & 0xff, 3);
        assert_eq!((s.info >> 16) & 0xff, 2);
        assert_eq!(s.info >> 24, 255);
    }

    #[test]
    fn bead_and_marker_geometry() {
        let indices = bead_indices();
        assert_eq!(indices.len(), 48);
        assert!(indices.iter().all(|&i| i < 10));
        // Every side quad and both tips are used.
        for vertex in 0..10 {
            assert!(indices.contains(&vertex), "vertex {vertex}");
        }
        let mesh = marker_mesh();
        assert_eq!(mesh.len(), 240, "20 sides, two triangles of position and normal pairs each");
    }

    #[test]
    fn frame_uniforms_place_the_light_behind_and_above_the_viewer() {
        // Camera at (0, -100, 0) looking toward +Y: back is -Y.
        let input = FrameInput {
            view: [1.0, 0.0, 0.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, -100.0, 1.0],
            tool_count: 40,
            ..Default::default()
        };
        let uniforms = FrameUniforms::new(&input);
        assert!((uniforms.eye[1] + 100.0).abs() < 1e-4, "{:?}", uniforms.eye);
        let expected = normalize([0.0, -1.0, 1.2]);
        for i in 0..3 {
            assert!((uniforms.light[i] - expected[i]).abs() < 1e-5);
        }
        assert_eq!(uniforms.tool_count, 16, "clamped to the palette's tools");
    }
}

// SPDX-License-Identifier: AGPL-3.0-only
//! Layer heights (docs/slice.md › Layer heights).

/// One layer's span and where it's cut.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Layer {
    pub index: usize,
    pub bottom: f64,
    pub top: f64,
    pub height: f64,
    /// The plane the mesh is cut at: the middle of the span.
    pub cut: f64,
}

/// Layers for a model `model_height` tall: the first `first` thick, the rest `height`.
pub fn plan(model_height: f64, first: f64, height: f64) -> Vec<Layer> {
    let mut layers = Vec::new();
    if !(model_height > 0.0 && first > 0.0 && height > 0.0) {
        return layers;
    }
    let first_layer = Layer { index: 0, bottom: 0.0, top: first, height: first, cut: first / 2.0 };
    if first_layer.cut >= model_height {
        return layers;
    }
    layers.push(first_layer);
    for index in 1.. {
        let bottom = first + (index - 1) as f64 * height;
        let top = first + index as f64 * height;
        let cut = (bottom + top) / 2.0;
        if cut >= model_height {
            break;
        }
        layers.push(Layer { index, bottom, top, height, cut });
    }
    layers
}

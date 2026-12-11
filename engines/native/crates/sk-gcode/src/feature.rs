// SPDX-License-Identifier: AGPL-3.0-only
//! One set of feature names for every slicer's line-type comments, matching GCodeKit's
//! `Feature` raw values so measurements line up with SlicerKit's preview.

/// Maps a slicer's feature name (`;TYPE:` or `; FEATURE:` value) to a shared name. Unknown names
/// come back lowercased.
pub fn normalise(name: &str) -> String {
    let lowered = name.trim().to_ascii_lowercase();
    let shared = match lowered.as_str() {
        // OrcaSlicer, Bambu Studio, and our engine.
        "outer wall" => "outerWall",
        "inner wall" => "innerWall",
        "overhang wall" => "overhangWall",
        "sparse infill" => "sparseInfill",
        "internal solid infill" => "solidInfill",
        "top surface" => "topSurface",
        "bottom surface" => "bottomSurface",
        "bridge" => "bridge",
        "internal bridge" => "internalBridge",
        "gap infill" => "gapFill",
        "ironing" => "ironing",
        "skirt" => "skirt",
        "brim" => "brim",
        "support" => "support",
        "support interface" => "supportInterface",
        "support transition" => "supportTransition",
        "prime tower" => "primeTower",
        "custom" => "custom",
        // PrusaSlicer.
        "external perimeter" => "outerWall",
        "perimeter" => "innerWall",
        "overhang perimeter" => "overhangWall",
        "internal infill" => "sparseInfill",
        "solid infill" => "solidInfill",
        "top solid infill" => "topSurface",
        "bridge infill" => "bridge",
        "gap fill" => "gapFill",
        "skirt/brim" => "skirt",
        "support material" => "support",
        "support material interface" => "supportInterface",
        "wipe tower" => "primeTower",
        // Cura.
        "wall-outer" => "outerWall",
        "wall-inner" => "innerWall",
        "skin" => "solidInfill",
        "fill" => "sparseInfill",
        "support-interface" | "support-roof" | "support-floor" => "supportInterface",
        "support-infill" => "support",
        "prime-tower" => "primeTower",
        _ => return lowered,
    };
    shared.to_string()
}

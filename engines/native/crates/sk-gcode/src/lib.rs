// SPDX-License-Identifier: AGPL-3.0-only
//! Reads any slicer's G-code: a streaming interpreter ([`parse`]), feature names shared across
//! dialects ([`feature`]), a time model ([`motion`]), measurements ([`measure`]) and the sanity
//! checks that become the G-code guard's first rules ([`check`]).
//!
//! Specs: `engines/native/docs/estimate.md`, `checks.md`, `bench.md`.

pub mod check;
pub mod feature;
pub mod measure;
pub mod motion;
pub mod parse;

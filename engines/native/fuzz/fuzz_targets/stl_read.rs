// SPDX-License-Identifier: AGPL-3.0-only
//! Any bytes either read as an STL or return an error; never a panic (docs/stl.md).
#![no_main]
use libfuzzer_sys::fuzz_target;

fuzz_target!(|data: &[u8]| {
    let _ = sk_native::stl::read(data);
});

//! Kshift Windows client library.
//!
//! The library holds the snapshot model and planner projections. It is
//! platform neutral so the layout rules run under the macOS test suite. The
//! gpui shell lives in the sibling crate `kshift-windows-gpui`.

pub mod editing;
pub mod model;
pub mod planner;
pub mod schedule;
pub mod view_preferences;

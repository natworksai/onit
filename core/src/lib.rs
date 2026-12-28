//! OnIt's fast core. It asks a model for many actions at once and runs each one as soon as its line has arrived,
//! while the rest of the reply is still being written.

pub mod action;
pub mod agent;
pub mod control;
pub mod driver;
pub mod instant;
pub mod model;
pub mod safety;
pub mod screen;

//! Authored scene/media/rhythm command state only. No resource or playback.
use super::super::image::ScriptImage;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MediaKind {
    Opening,
    Ending,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FlowWaitKind {
    Media(MediaKind),
    Rhythm,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FlowWait {
    pub generation: u64,
    pub kind: FlowWaitKind,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FlowCommand {
    Scene(String),
    Opening { id: i64 },
    Ending { variant: u8 },
    ReturnToTitle,
    Rhythm { raw_song_id: i64 },
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FlowRequest {
    pub generation: u64,
    pub command: FlowCommand,
}

/// The host owns scene resolution, media presentation, title navigation
/// and rhythm session execution. Command delivery is not proof of playback.
pub trait FlowHost {
    fn accepts(&self, image: &ScriptImage<'_>, command: &FlowCommand) -> bool;
    fn command(
        &self,
        image: &ScriptImage<'_>,
        state: &FlowState,
        halted: bool,
        request: FlowRequest,
    );
}

#[derive(Debug, PartialEq, Eq)]
pub struct FlowState {
    pub wait: Option<FlowWait>,
    pub pending_song_id: i64,
    pub scene_request: Option<String>,
}

impl FlowState {
    pub(super) fn new() -> Self {
        Self {
            wait: None,
            pending_song_id: -1,
            scene_request: None,
        }
    }
}

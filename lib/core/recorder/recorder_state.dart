/// What the recorder can do right now, in the five states the call screen and the recordings page
/// both read. Nothing else in the app decides "can I record" on its own: it asks for one of these.
enum RecorderState {
  /// The helper is not running: either never armed, or it died (reboot, unplug, killed).
  /// Recording is impossible until the arming command is run again.
  notArmed,

  /// The helper is running and the call is not being recorded. A tap starts one.
  armed,

  /// Audio is being written right now.
  recording,

  /// The call ended (or the user stopped it) and the file is still being finished.
  saving,

  /// Something is broken that the user cannot fix by tapping: no audio source on this phone,
  /// storage refused, the helper answers but captures nothing.
  unavailable,
}

/// One sentence a person can act on, per state, plus whether a tap should do anything.
extension RecorderStateTrait on RecorderState {
  bool get canStart => this == RecorderState.armed;

  bool get isBusy => this == RecorderState.recording || this == RecorderState.saving;
}

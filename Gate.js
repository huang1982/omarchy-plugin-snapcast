.pragma library

// When a Start may run.
//
// The panel starts the service from three places (the toggle row, the "s" key
// and the shortcut handler), all through toggle(). Starting must not race the
// settings write: the service would come up on the previous source, or send
// audio to the previous destination. So the decision is one pure function,
// kept out of the QML so it can be checked without a running shell.
//
//   "wait"     a write is in flight — start when it lands
//   "reapply"  the last write failed — apply the settings again, then start
//   "start"    the settings on disk are the selected ones — start now
//
// Stopping is never gated; it does not go through here.
function startGate(state) {
  if (!state) return "start"
  if (state.running === true) return "wait"
  if (state.dirty === true) return "reapply"
  return "start"
}

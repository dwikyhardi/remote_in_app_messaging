{{flutter_js}}
{{flutter_build_config}}
// Tells the page at once when the phone cannot start, instead of letting it
// wait. Only the dashboard may hold this frame, see the server's headers.
_flutter.loader
  .load({ config: { suppressMultithreadingWarning: true } })
  .catch((error) => parent.postMessage(JSON.stringify({ failed: String(error) }), '*'));

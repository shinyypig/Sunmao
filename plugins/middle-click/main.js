// Middle Click: click the trackpad with three fingers to middle-click at the
// pointer. As with any click in macOS, that means pressing it down, or just
// tapping it if "Tap to click" is on in System Settings > Trackpad. Opens
// links in new tabs, closes tabs, pastes in some terminals.
// The settings choose three or four fingers, the button, and how quick and
// how still a tap has to be.
//
// Two macOS settings use three fingers too and get in the way. Turn them off,
// or choose four fingers in this plugin's settings:
//
// - System Settings > Trackpad > Point & Click > "Look up & data detectors":
//   set it to Off or "Force Click with One Finger". Set to "Tap with Three
//   Fingers", every tap would also open the Look Up panel.
// - System Settings > Accessibility > Pointer Control > Trackpad Options >
//   "Use trackpad for dragging": turn it off, or choose a dragging style
//   other than "Three Finger Drag". It turns three fingers into a drag.
//
// Sunmao needs the Accessibility permission to click.

let unsubscribe = null;

function listen() {
  const previous = unsubscribe;
  const { fingers, button, maxDuration, maxMovement } = sunmao.settings.all();
  // Without `press`, macOS would make a right or a left click of it.
  unsubscribe = sunmao.gesture.onTap({ fingers, maxDuration, maxMovement, press: true }, ({ x, y }) => {
    sunmao.input.click({ button, x, y });
  });
  // Last, so that the trackpad is not released and claimed again.
  if (previous) previous();
}

listen();
sunmao.settings.onChange(listen);

// Middle Click: tap the trackpad with three fingers to middle-click at the
// pointer. Opens links in new tabs, closes tabs, pastes in some terminals.
//
// Two macOS settings use three fingers too and get in the way. Turn them off:
//
// - System Settings > Trackpad > Point & Click > "Look up & data detectors":
//   set it to Off or "Force Click with One Finger". Set to "Tap with Three
//   Fingers", every tap would also open the Look Up panel.
// - System Settings > Accessibility > Pointer Control > Trackpad Options >
//   "Use trackpad for dragging": turn it off, or choose a dragging style
//   other than "Three Finger Drag". It turns three fingers into a drag.
//
// Sunmao needs the Accessibility permission to click.

sunmao.gesture.onTap({ fingers: 3 }, ({ x, y }) => {
  sunmao.input.click({ button: "middle", x, y });
});

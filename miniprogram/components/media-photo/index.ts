// Deep module encapsulating TDesign t-image (lazy loading, full-frame sizing,
// rounded-corner clipping, z-index isolation, and offline-safe local SVG fallback).
// Kept non-virtualHost (matching svg-icon) so caller classes and bindtap/data-url
// attach directly to the real host element.
Component({
  properties: {
    src: {
      type: String,
      value: ""
    },
    mode: {
      type: String,
      value: "aspectFill"
    },
    compact: {
      type: Boolean,
      value: false
    }
  }
});

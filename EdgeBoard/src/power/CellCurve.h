#pragma once
// Discharge curve for a single Li-ion cell under a light load. A linear
// voltage-to-percent map reads badly - it sits at "100%" then falls off a cliff.
static const struct { uint16_t mv; uint8_t pct; } kCurve[] = {
  {4180, 100}, {4100, 95}, {4000, 88}, {3900, 78}, {3820, 68}, {3750, 57},
  {3700, 46}, {3660, 36}, {3620, 26}, {3560, 16}, {3480, 8}, {3400, 3}, {3300, 0},
};

static uint8_t curvePct(uint16_t mv) {
  if (mv >= kCurve[0].mv) return 100;
  const size_t n = sizeof(kCurve) / sizeof(kCurve[0]);
  if (mv <= kCurve[n - 1].mv) return 0;
  for (size_t i = 1; i < n; i++) {
    if (mv >= kCurve[i].mv) {
      float f = (float)(mv - kCurve[i].mv) / (kCurve[i - 1].mv - kCurve[i].mv);
      return (uint8_t)(kCurve[i].pct + f * (kCurve[i - 1].pct - kCurve[i].pct));
    }
  }
  return 0;
}


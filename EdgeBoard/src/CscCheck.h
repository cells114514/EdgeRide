#pragma once
#include "sensors/CscWheel.h"

inline WheelSample referenceRide() {
  CscWheel isolated;
  const uint8_t a[] = {1,0xe8,3,0,0,0,0xfe};
  const uint8_t b[] = {1,0xea,3,0,0,0,2};
  isolated.notify(a,sizeof a,0,2100);
  isolated.notify(b,sizeof b,1000,2100);
  return isolated.take(1000);
}

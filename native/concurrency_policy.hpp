#pragma once
#include <algorithm>
namespace hxjit {
inline unsigned adaptiveCodegenThreads(unsigned hardware, bool completeCache) {
  hardware = std::max(1u, hardware);
  return completeCache ? std::min(hardware, std::max(2u, hardware / 4)) : hardware;
}
}

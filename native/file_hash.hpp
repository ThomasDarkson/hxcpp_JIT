#pragma once
#include "llvm/Support/SHA256.h"
#include "llvm/ADT/StringExtras.h"
#include <array>
#include <filesystem>
#include <fstream>
#include <stdexcept>
#include <string>

namespace hxcache {
inline std::string hashFile(const std::filesystem::path& path) {
  std::ifstream input(path, std::ios::binary);
  if (!input) throw std::runtime_error("Cannot read cache: " + path.string());
  llvm::SHA256 hash;
  std::array<char, 64 * 1024> buffer;
  for (;;) {
    input.read(buffer.data(), static_cast<std::streamsize>(buffer.size()));
    const auto count = input.gcount();
    if (count > 0)
      hash.update(llvm::arrayRefFromStringRef(llvm::StringRef(buffer.data(), static_cast<size_t>(count))));
    if (input.bad() || (input.fail() && !input.eof()))
      throw std::runtime_error("Failed reading cache: " + path.string());
    if (input.eof()) break;
  }
  return llvm::toHex(hash.final(), true);
}
}

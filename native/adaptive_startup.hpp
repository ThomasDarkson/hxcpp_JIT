#pragma once
#include "concurrency_policy.hpp"

static bool validateStartupCache(JitEngine* e, AdaptiveStartup& startup) {
  namespace fs = std::filesystem;
  const auto savedHistory = e->historyKey;
  bool complete = false;
  try {
    e->historyKey = cacheHash(e->historyKey + kPrelude);
    std::vector<fs::path> seen;
    for (const auto& library : startup.libraries) {
      const auto full = fs::canonical(fs::u8path(library));
      if (!fs::is_regular_file(full)) throw std::runtime_error("Invalid shared library");
      if (std::find(seen.begin(), seen.end(), full) != seen.end()) continue;
      seen.push_back(full);
      e->historyKey = cacheHash(e->historyKey + "\nload-library\n" + full.u8string() +
          "\n" + hxcache::hashFile(full));
    }
    startup.identity = hxcache::identity(e, "separate translation units");
    llvm::SmallVector<llvm::StringRef> sources;
    startup.sources.split(sources, '\n', -1, false);
    complete = !sources.empty();
    for (auto source : sources) {
      const auto pathKey = cacheHash(source);
      const auto key = cacheHash(startup.identity + pathKey);
      const auto dir = startup.directory / "sources" / pathKey;
      std::string bitcode, reason;
      if (startup.bitcode.count(key) || !hxcache::load(nullptr, dir, key, bitcode, reason) ||
          !CompilationObjectCache::validatedObject(dir.string(), cacheHash(key + cacheHash(bitcode)))) {
        complete = false;
        break;
      }
      llvm::LLVMContext context;
      auto parsed = llvm::parseBitcodeFile(llvm::MemoryBufferRef(bitcode, source), context);
      if (!parsed) {
        llvm::consumeError(parsed.takeError());
        complete = false;
        break;
      }
      startup.bitcode.emplace(key, std::move(bitcode));
    }
  } catch (...) { complete = false; }
  e->historyKey = savedHistory;
  if (!complete) {
    startup.identity.clear();
    startup.bitcode.clear();
  }
  return complete;
}

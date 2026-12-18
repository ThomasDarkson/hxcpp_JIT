# 0.1.6
## Changes
- Updated LLVM to 23.1.8

# 0.1.5
## Changes
- Updated LLVM to 23.1.7

# 0.1.4
## Additions
- Added the optional `cachedStartup` argument to `Cpp`'s constructor, which loads libraries and runs cached files while the session is created
## Changes
- Libraries, the DLL and cached dependencies are now hashed in chunks instead of being read into memory whole

# 0.1.3
## Additions
- Added `Cpp.evalCachedFiles`, which can compile and cache files simultaneously

## Changes
- Changed default C++ standart to C++23 (`-std=c++23`) from C++20 (`-std=c++20`)
- Updated LLVM to 23.1.6
- The copied binaries are now checked, identical files are not copied

# 0.1.2
## Changes
- Made it so scripts that don't use `<string>` no longer pay the cost of including it anyway, but scripts that do use `std::string` now have to include `<string>` first

## Removals
- `stdString` in `Cpp`'s constructor, `enableStdString()` and `stdStringEnabled` are removed due to recent changes mentioned above

# 0.1.1
## Additions
- Added `Cpp.loadLibrary`, which loads a shared library from the specified path (like `.dll` files on Windows and `.so` files on Linux)

## Fixes
- Clang's error text is now printed as it is produced, so it is no longer lost when Clang crashes while compiling

# 0.1.0
## Changes
- Added LLVM-MinGW support and made it the default on Windows
- Added Linux x86_64 support with glibc 2.28 or newer
- Updated LLVM to 23.1.5

# 0.0.3
## Changes
- Added `Cpp.evalCachedFile`, which compiles a file once and loads it from a cache folder on later launches, and `Cpp.cacheStatus`, which says what the cache did

# 0.0.2
## Changes
- Switched to Visual Studio 2026 from 2022
- Updated hxcpp_JIT_setup to 0.0.2, so it only installs Visual Studio 2026 Build Tools
- Visual C++ v14 Redistributable runtime DLLs are now included with hxcpp_JIT

## Fixes
- `clang-resources` folder is now shipped

# 0.0.1
- This is the initial release. Uses LLVM 23.1.4.
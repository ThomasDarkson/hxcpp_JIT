package hxcpp_jit;

import sys.FileSystem;
import haxe.Resource;
import cpp.ConstCharStar;
import cpp.Star;
import hxcpp_jit.Native;
import sys.io.File;

/**
	[![](https://thomasdarkson.com/assets/stickers/sticker.png)](https://thomasdarkson.com)

	A C++ JIT session (Clang-Repl) with functions for compiling, running, and interacting with C++ code at runtime.

	To get started, create a Cpp instance:

	```haxe
	import hxcpp_jit.Cpp;
	class Main {
		static function main() {
			var cpp = new Cpp();
			cpp.eval('
				int add(int a, int b) {
					return a + b;
				}
			');

			trace(cpp.call("add", [1, 2])); // 3
			cpp.dispose();
		}
	}
	```

	You can also use files!

	```haxe
	import hxcpp_jit.Cpp;
	class Main {
		static function main() {
			var cpp = new Cpp();
			cpp.eval("script.cpp", true);
			trace(cpp.call("add", [1, 2])); // 3
			cpp.dispose();
		}
	}
	```

	**Value mapping**

	| Haxe | C++ |
	|---|---|
	| `Int` | integral types, enums |
	| `Bool` | `bool` |
	| `Float` | `float`, `double` |
	| `String` | `const char*`, `char*`, `std::string` |
	| `CppPointer` | pointers |
	| `null` | `void`, null pointer |

	Anything else (structs, classes, containers) has to be wrapped in a C++ expression
	or function that returns one of the types above.

	**Compilation cache**

	For big C++ files, `evalCachedFile` compiles the file once and loads it from a cache folder on later launches:

	```haxe
	cpp.evalCachedFile("core.cpp", "api.hpp", "cache/core");
	```

	@see `eval`
	@see `loadLibrary`
	@see `evalCachedFile`
	@see `get`
	@see `set`
	@see `call`
	@see `bind`
**/
@:keep
@:keepInit
@:keepSub
@:build(macros.DLL.moveDLL())
class Cpp {
	#if hxcpp_jit_msvc
	static final _boot = @:privateAccess Setup.init();
	#end

	/**
		The LLVM version the library `hxcpp_JIT` is actually built against.

		`hxcpp_JIT 0.1.4` uses LLVM `23.1.6`.
	**/
	public static var LLVM_VERSION(default, never):String = Native.llvmVersion().toString();

	/**
		What the compilation cache did during the last `evalCachedFile` or `evalCachedFiles` call, e.g. `Compiled and cached` or
		`Loaded compiled cache (IR + machine code)`.

		This is an empty string before the first cached evaluation.

		@see `evalCachedFile`
		@throws CppError If the session was disposed.
	**/
	public var cacheStatus(get, never):String;

	var engine:Star<RawEngine>;
	var bound:Map<String, CppFunction> = new Map();
	var functions:Array<CppFunction> = [];

	/**
		Creates a new C++ JIT session.

		Every instance is its own session. Functions and variables from one instance are not visible to another.

		@param args Extra clang flags, e.g. `["-std=c++17", "-O2", "-I/my/include"]`. Default standard is `-std=c++20`.
		@param cachedStartup Optional. Loads `libraries` in order and runs the cached `sources` while the session is created, so `evalCachedFiles` doesn't have to be called afterwards. `sources`, `declarations`, `cacheDirectory`, `maxWorkers` and `compileFirst` are the same as in `evalCachedFiles`. `libraries` is a list of shared library paths and can be empty.
		@throws CppError If the session could not be created, or `std::string` could not be enabled. With `cachedStartup`, also if a library or file could not be found, or the code failed to compile or run.
	**/
	public function new(?args:Array<String>, ?cachedStartup:{libraries:Array<String>, sources:Array<String>, declarations:String, cacheDirectory:String, maxWorkers:Int, ?compileFirst:String}) {
		#if !hxcpp_jit_msvc
        var backend = Native.backend().toString();
        if (backend != "mingw" && backend != "linux")
            throw new CppError("The default backend requires the MinGW DLL on Windows or libhxcpp_JIT.so on Linux. Please rebuild");
		#end
		var compilerArgs = args == null ? "" : args.join("\n");
		if (cachedStartup == null) {
			engine = Native.create(ConstCharStar.fromString(compilerArgs));
		} else {
			var prepared = prepareCachedFiles(cachedStartup.sources, cachedStartup.declarations, cachedStartup.cacheDirectory, cachedStartup.maxWorkers);
			var libraries:Array<String> = [];
			if (cachedStartup.libraries == null) throw new CppError("Choose a library list (an empty list is allowed)");
			for (library in cachedStartup.libraries) {
				if (!isExistingFile(library)) throw new CppError("Shared library not found: " + library);
				var path = FileSystem.fullPath(library);
				if (path.indexOf("\n") != -1) throw new CppError("Library paths cannot contain newlines");
				libraries.push(path);
			}
			var sourceList:String = prepared.sourceList;
			var interfaceCode:String = prepared.interfaceCode;
			var directory:String = prepared.directory;
			var compileFirst:String = cachedStartup.compileFirst;
			engine = Native.createCached(ConstCharStar.fromString(compilerArgs), ConstCharStar.fromString(libraries.join("\n")),
				ConstCharStar.fromString(sourceList), ConstCharStar.fromString(interfaceCode),
				ConstCharStar.fromString(directory), cachedStartup.maxWorkers,
				compileFirst == null ? null : ConstCharStar.fromString(compileFirst));
		}
		if (engine == null)
			throw new CppError("Failed to create JIT: " + Native.lastError(null).toString());
	}

	/**
		Compiles and runs C++.

		`source` can be either C++ code or the path of a file containing C++ code:

		```haxe
		cpp.eval("int x = 3;"); // code
		cpp.eval("script.cpp"); // file, detected automatically because it exists
		cpp.eval("script.cpp", true); // file, always
		```

		@param source C++ code, or a path to a file with C++ code.
		@param isFile If `true`, `source` is always treated as a file path and an exception is thrown if the file does not exist.
		If `false`, `source` is always treated as code.
		If `null` (default), `source` is treated as a file path only if it is a single line and points to an existing file,
		otherwise as code.
		@throws CppError If the file could not be found, or if the code failed to compile or run. The message contains clang's diagnostics.
	**/
	public function eval(source:String, ?isFile:Bool):Void {
		ensureAlive();
		if (isFile == null)
			isFile = isExistingFile(source);

		var code = source;
		if (isFile) {
			if (!isExistingFile(source))
				throw new CppError("File not found: " + source);
			code = File.getContent(source);
		}

		check(Native.eval(engine, ConstCharStar.fromString(code)));
	}

	/**
		Loads a shared library (`.dll` or `.so`) so the C++ code in this session can call its exports.

		Load the library first, then declare the functions you need and use them:

		```haxe
		cpp.loadLibrary("mathlib.dll"); // libmathlib.so on Linux
		cpp.eval('extern "C" int triple(int x);');
		trace(cpp.call("triple", [4])); // 12
		```

		Only the declaration is needed in C++, the function itself comes from the library.
		Relative paths are resolved against the current working directory.
		Loading the same file again does nothing.

		The library stays loaded until the session is disposed.

		The path and contents of every loaded library are part of the compilation cache check,
		so call `loadLibrary` before `evalCachedFile` and in the same order on every launch.

		@param path Path to the shared library.
		@see `eval`
		@see `evalCachedFile`
		@throws CppError If `path` is empty, the file could not be found, or the library or one of its dependencies could not be loaded.
	**/
	public function loadLibrary(path:String):Void {
		ensureAlive();
		if (path == null || StringTools.trim(path) == "")
			throw new CppError("Choose a shared library file");
		check(Native.loadLibrary(engine, ConstCharStar.fromString(path)));
	}

	/**
		Compiles a file once and saves the result in a cache folder, so later launches load it instead of compiling it again.

		This is meant for big, self-contained C++ files. `source` holds the function bodies, private globals and initialization.
		`declarations` is a header with the types, macros and function declarations that `call`, `bind`, `get` and `set` use afterwards:

		```haxe
		var cpp = new Cpp(["-std=c++17", "-O2"]);
		trace(cpp.evalCachedFile("core.cpp", "api.hpp", "cache/core")); // Compiled and cached
		trace(cpp.call("add", [2, 3])); // 5
		```

		`core.cpp`:

		```cpp
		#include "api.hpp"
		int add(int a, int b) { return a + b; }
		```

		`api.hpp`:

		```cpp
		#pragma once
		int add(int a, int b);
		```

		Only code is cached. Constructors and static initializers run again on every launch, and no pointers or other memory are saved.
		The cache is thrown away and the file is compiled again when a file it was made from, the compiler flags, the code `eval`'d before it,
		the CPU or the LLVM version changes. Files are compared by their contents.
		
		@param source Path to the C++ file to cache.
		@param declarations Path to a header with the declarations. It must not contain statements or non-inline definitions.
		@param cacheDirectory The folder the cache is saved in. It is created if it doesn't exist. Every file needs its own folder.
		@return The same message is in `cacheStatus`. A cache that can't be saved doesn't stop anything, the file is just compiled without it.
		@see `cacheStatus`
		@throws CppError If a file could not be found, `cacheDirectory` is empty, the code failed to compile or run, or the cache could not be run.
		In the last case `cacheStatus` is `Cache load failed; removed cached code`. The bad cache is deleted, but start a new session before trying again.
	**/
	public function evalCachedFile(source:String, declarations:String, cacheDirectory:String):String {
		ensureAlive();
		if (!isExistingFile(source)) throw new CppError("File not found: " + source);
		if (!isExistingFile(declarations)) throw new CppError("Declarations not found: " + declarations);
		if (cacheDirectory == null || StringTools.trim(cacheDirectory) == "") throw new CppError("Choose a cache directory");
		var sourceCode = "#include " + haxe.Json.stringify(FileSystem.fullPath(source).split("\\").join("/"));
		var interfaceCode = "#include " + haxe.Json.stringify(FileSystem.fullPath(declarations).split("\\").join("/"));
		check(Native.evalCached(engine, ConstCharStar.fromString(sourceCode), ConstCharStar.fromString(interfaceCode),
			ConstCharStar.fromString(haxe.io.Path.normalize(haxe.io.Path.isAbsolute(cacheDirectory) ? cacheDirectory : haxe.io.Path.join([Sys.getCwd(), cacheDirectory])))));
		return Native.cacheStatus(engine).toString();
	}

	/**
		Compiles multiple files and caches them.

		Unlike `evalCachedFile`, this won't recompile every file if any edits are made to the source or the files it includes. 

		Caches are reused for the files unaffected by an edit. This comes with the cost of more memory and CPU usage.

		```haxe
		var cpp = new Cpp(["-std=c++23", "-O2"]);
		trace(cpp.evalCachedFiles(["addon.cpp", "core.cpp"], "api.hpp", "cache/core", 1, "core.cpp,addon.cpp")); // core.cpp is compiled first
		trace(cpp.call("add", [2, 3])); // 5
		trace(cpp.call("subtract", [2, 3])); // -1

		```

		`api.hpp`:

		```cpp
		#pragma once
		int add(int a, int b);
		int subtract(int a, int b);
		```

		`core.cpp`:

		```cpp
		#include "api.hpp"
		int add(int a, int b) { return a + b; }
		```

		`addon.cpp`:

		```cpp
		#include "api.hpp"
		int subtract(int a, int b) { return a - b; }
		```

		# Workers
		You can use workers in parallel to compile files simultaneously. Worker number is capped by cache misses and the CPU's thread count.

		Using more workers speeds up compilation, especially when there are many files but slightly increases CPU and memory usage. 

		However, more workers doesn't always mean faster compilation. Beyond a certain point, extra workers may sit idle and cause unnecessary CPU and memory overhead.

		General rule for choosing a worker count: 
		
		If the CPU has 8 or more cores and the thread count is at least double the core count, use the core count.
		
		If the CPU has fewer than 8 cores, or the thread count is equal to the core count, use the thread count.

		@param sources Path to the C++ files to cache.
		@param declarations Path to a header with the declarations. It must not contain statements or non-inline definitions.
		@param cacheDirectory The folder the cache is saved in. It is created if it doesn't exist.
		@param maxWorkers How many workers should work in parallel to compile files. Check out the `Workers` section for more information.
		@param compileFirst Optional list of files to compile first. The list must be comma separated, e.g., `a.cpp,b.cpp,c.cpp`.
		@return The same message is in `cacheStatus`. A cache that can't be saved doesn't stop anything, the file is just compiled without it.
		@see `cacheStatus`
		@throws CppError If a file could not be found, `cacheDirectory` is empty, the code failed to compile or run, or the cache could not be run.
		In the last case `cacheStatus` is `Cache load failed; removed cached code`. The bad cache is deleted, but start a new session before trying again.
	**/
	public function evalCachedFiles(sources:Array<String>, declarations:String, cacheDirectory:String, maxWorkers:Int = 2, ?compileFirst:String):String {
		ensureAlive();
		var prepared = prepareCachedFiles(sources, declarations, cacheDirectory, maxWorkers);
		var sourceList:String = prepared.sourceList;
		var interfaceCode:String = prepared.interfaceCode;
		var directory:String = prepared.directory;
		var status = compileFirst == null
			? Native.evalCachedFiles(engine, ConstCharStar.fromString(sourceList), ConstCharStar.fromString(interfaceCode),
				ConstCharStar.fromString(directory), maxWorkers)
			: Native.evalCachedFilesWithPriority(engine, ConstCharStar.fromString(sourceList), ConstCharStar.fromString(interfaceCode),
				ConstCharStar.fromString(directory), maxWorkers, ConstCharStar.fromString(compileFirst));
		check(status);
		return Native.cacheStatus(engine).toString();
	}

	static function prepareCachedFiles(sources:Array<String>, declarations:String, cacheDirectory:String, maxWorkers:Int):{sourceList:String, interfaceCode:String, directory:String} {
		if (maxWorkers < 1) throw new CppError("Compile worker limit must be at least 1");
		if (sources == null || sources.length == 0) throw new CppError("Choose at least one C++ source file");
		if (!isExistingFile(declarations)) throw new CppError("Declarations not found: " + declarations);
		if (cacheDirectory == null || StringTools.trim(cacheDirectory) == "") throw new CppError("Choose a cache directory");
		var paths = [];
		for (source in sources) {
			if (!isExistingFile(source)) throw new CppError("File not found: " + source);
			var path = FileSystem.fullPath(source).split("\\").join("/");
			if (path.indexOf("\n") != -1) throw new CppError("Source paths cannot contain newlines");
			paths.push(path);
		}
		var interfaceCode = "#include " + haxe.Json.stringify(FileSystem.fullPath(declarations).split("\\").join("/"));
		var directory = haxe.io.Path.normalize(haxe.io.Path.isAbsolute(cacheDirectory) ? cacheDirectory : haxe.io.Path.join([Sys.getCwd(), cacheDirectory]));
		return {sourceList: paths.join("\n"), interfaceCode: interfaceCode, directory: directory};
	}

	/**
		Evaluates a C++ expression and returns its value.
		Any C++ expression works:

		```haxe
		cpp.eval("int counter = 41;");
		trace(cpp.get("counter")); // 42
		trace(cpp.get("counter + 1")); // 42
		```

		Everything the expression uses must be declared first with `eval`.
		There is no way to check if a name exists, so `get` on an undeclared name throws.

		@param expr The C++ expression.
		@return `Int`, `Float`, `Bool`, `String`, `CppPointer`, or `null` for `void`.
		@throws CppError If the expression is invalid or its type is not supported.
	**/
	public function get(expr:String):Dynamic {
		ensureAlive();
		var v = Native.valueNew(1);
		try {
			check(Native.get(engine, ConstCharStar.fromString(expr), v));
			var r = Cpp.read(v);
			Native.valueFree(v);
			return r;
		} catch (e:Dynamic) {
			Native.valueFree(v);
			throw e;
		}
	}

	/**
		Assigns a value to a C++ lvalue.

		The variable must be declared first, and then it can be declared with any value.
		Setting a variable that was not declared throws an exception.

		```haxe
		cpp.set("counter", 3);
		cpp.set("point.x", 1.5);
		cpp.set("arr[2]", 7);
		```

		@param lvalue The C++ variable, field or array element to assign to.
		@param value The value to assign. `Int`, `Bool`, `Float`, `String`, `CppPointer` or `null`.
		@throws CppError If `lvalue` is not assignable, or `value` has an unsupported type.
	**/
	public function set(lvalue:String, value:Dynamic):Void {
		ensureAlive();
		var v = Native.valueNew(1);
		try {
			Cpp.write(v, value);
			check(Native.set(engine, ConstCharStar.fromString(lvalue), v));
			Native.valueFree(v);
		} catch (e:Dynamic) {
			Native.valueFree(v);
			throw e;
		}
	}

	/**
		Binds a C++ function, lambda or functor by name for repeated fast calls.

		The signature is deduced unless `ret` and `argTypes` are given.
		They are needed for overloaded functions:

		```haxe
		var area = cpp.bind("area", "double", ["double", "double"]);
		trace(area.call([2.0, 3.0])); // 6
		```

		The returned function can be disposed with `CppFunction.dispose` when it is no longer needed.
		Disposing the session also disposes all its bound functions.

		@param name Name of the C++ function.
		@param ret C++ return type. Leave blank to deduce the signature.
		@param argTypes C++ argument types. Leave blank to deduce the signature.
		@return The bound function.
		@throws CppError If the function does not exist, or the signature is ambiguous.
		@see `call`
	**/
	public function bind(name:String, ?ret:String, ?argTypes:Array<String>):CppFunction {
		ensureAlive();
		var f = Native.bind(engine, ConstCharStar.fromString(name), ret == null ? null : ConstCharStar.fromString(ret),
			ConstCharStar.fromString(argTypes == null ? "" : argTypes.join("\n")));
		if (f == null)
			throw new CppError(lastError());
		var result = new CppFunction().init(f, this);
		functions.push(result);
		return result;
	}

	/**
		Calls a C++ function by name.

		The function must be declared with `eval` before calling it.

		```haxe
		cpp.eval("int add(int a, int b) { return a + b; }");

		trace(cpp.call("add", [1, 2])); // 3

		try {
			cpp.call("missing");
		} catch (e:CppError) {
			trace(e.message);
		}
		```

		The signature is deduced and the binding is cached after the first call,
		so later calls to the same function are fast. Overloaded functions can't be deduced,
		so use `bind` with explicit types for them.

		Arguments are converted to the parameter types of the function, like a C++ call would.
		The argument count and value kinds are checked before execution; mismatches throw CppError.
		Pass exactly as many arguments as the function takes.
		Default arguments of the C++ function can't be used, all of the arguments must be passed.

		`std::string` parameters get their own copy of the value.
		A `const char*` parameter only points to the string while the call is running,
		so a function that stores the pointer somewhere will end up with a dangling pointer. Copy it into a `std::string` instead.

		@param name Name of the C++ function.
		@param args Arguments to call the function with.
		@return The function's return value, or `null` for `void`. `bool` results are returned as `Bool`.
		@throws CppError If the function does not exist, or an argument or the return type is not supported.
		@see `bind`
	**/
	public function call(name:String, ?args:Array<Dynamic>):Dynamic {
		ensureAlive();
		var f = bound.get(name);
		if (f == null) {
			f = bind(name);
			bound.set(name, f);
		}
		return f.call(args);
	}

	/**
		Returns the address of a symbol.

		The name is the IR name. Only `extern "C"` variables and functions have a plain name; other C++ symbols
		are mangled by the compiler (on Windows, `int x;` is `?x@@3HA`). 
		
		To get the address of any variable, use `get("&x")`.

		@param name Name of the symbol.
		@return The symbol's address.
		@throws CppError If the symbol could not be found.
	**/
	public function address(name:String):CppPointer {
		ensureAlive();
		var p:Star<cpp.Void> = Native.symbol(engine, ConstCharStar.fromString(name));
		if (p == null)
			throw new CppError(lastError());
		return new CppPointer(untyped __cpp__("(double)(unsigned long long){0}", p));
	}

	/**
		Destroys this session and frees everything it owns, including every function bound with `call` or `bind`.

		The instance can't be used afterwards.
	**/
	public function dispose():Void {
		for (f in functions.copy())
			f.dispose();
		functions = [];
		bound = new Map();
		if (engine != null) {
			Native.destroy(engine);
			engine = null;
		}
	}

	@:allow(hxcpp_jit) function ensureAlive():Void {
		if (engine == null)
			throw new CppError("C++ JIT session has been disposed");
	}

	@:allow(hxcpp_jit) function releaseFunction(f:CppFunction):Void {
		functions.remove(f);
		var names = [for (name => value in bound) if (value == f) name];
		for (name in names)
			bound.remove(name);
	}

	function lastError():String
		return Native.lastError(engine).toString();

	function check(rc:Int):Void {
		if (rc != 0)
			throw new CppError(lastError());
	}

	static function isExistingFile(path:String):Bool {
		if (path == null || path.length == 0)
			return false;
		try {
			return FileSystem.exists(path) && !FileSystem.isDirectory(path);
		} catch (e:Dynamic) {
			return false;
		}
	}

	@:allow(hxcpp_jit) static function read(v:Star<RawValue>):Dynamic {
		return switch (Native.kind(v)) {
			case 1:
				var f:Float = untyped __cpp__("(double){0}", Native.getInt(v));
				(f >= -2147483648.0 && f <= 2147483647.0) ? Std.int(f) : f;
			case 2: Native.getDouble(v);
			case 5:
				var b:Float = untyped __cpp__("(double){0}", Native.getInt(v));
				b != 0;
			case 3: new CppPointer(Native.getAddr(v));
			case 4: Native.getString(v).toString();
			case -1: throw new CppError("Unsupported C++ type (use int/float/pointer/const char*/std::string)");
			default: null;
		}
	}

	@:allow(hxcpp_jit) static function write(v:Star<RawValue>, x:Dynamic):Void {
		if (x == null)
			Native.setAddr(v, 0);
		else if (Std.isOfType(x, Bool))
			Native.setInt(v, (x : Bool) ? 1 : 0);
		else if (Std.isOfType(x, Int))
			Native.setInt(v, (x : Int));
		else if (Std.isOfType(x, Float))
			Native.setDouble(v, (x : Float));
		else if (Std.isOfType(x, String))
			Native.setString(v, ConstCharStar.fromString((x : String)));
		else if (Std.isOfType(x, CppPointer))
			Native.setAddr(v, (x : CppPointer).address);
		else
			throw new CppError("Unsupported argument type: " + Type.getClassName(Type.getClass(x)));
	}

	function get_cacheStatus():String {
		ensureAlive();
		return Native.cacheStatus(engine).toString();
	}
}
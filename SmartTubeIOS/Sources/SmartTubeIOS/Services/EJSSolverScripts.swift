import Foundation

/// yt-dlp's EJS solver for YouTube's `n` and signature challenges, bundled as
/// `yt.solver.lib.min.js` (the meriyah parser and astring code generator) and
/// `yt.solver.core.min.js` (the solver).
///
/// Since ejs 0.9.0 the core loads its libraries with `require` and exports the solver as
/// `jsc.default`. `script(lib:core:)` hands the core a `require` of its own and defines a
/// global `jsc(input)` function. Every solver caller (JavaScriptCore, the web view and the
/// simulator's Deno path) loads it through `bundled()`.
enum EJSSolverScripts {

    /// The bundled solver as one script that defines a global `jsc` function, or `nil` if the
    /// files are missing.
    static func bundled() -> String? {
        guard let libURL = Bundle.module.url(forResource: "yt.solver.lib.min", withExtension: "js"),
            let coreURL = Bundle.module.url(forResource: "yt.solver.core.min", withExtension: "js"),
            let lib = try? String(contentsOf: libURL, encoding: .utf8),
            let core = try? String(contentsOf: coreURL, encoding: .utf8)
        else { return nil }
        return script(lib: lib, core: core)
    }

    /// Joins an ejs `lib` and `core` script into one that defines a global `jsc` function.
    ///
    /// `lib` defines a global `lib`. The core runs inside a function, so the `require` it is
    /// given stays out of the global scope (a web page the script is injected into keeps
    /// seeing no `require`). Needs ejs 0.9.0 or later.
    ///
    /// ejs 0.9.0's meriyah (7.x) copies identifiers with `structuredClone`, which a plain
    /// JavaScriptCore context (`JSContext`, used on tvOS) doesn't have, so every player failed
    /// to preprocess there. The script adds a plain deep copy when it's missing; web views and
    /// Deno keep their own.
    static func script(lib: String, core: String) -> String {
        """
        if (typeof globalThis.structuredClone !== 'function') {
          globalThis.structuredClone = function structuredClone(value) {
            if (value === null || typeof value !== 'object') { return value; }
            if (Array.isArray(value)) { return value.map(structuredClone); }
            if (value instanceof RegExp) { return new RegExp(value.source, value.flags); }
            var copy = {};
            for (var key in value) {
              if (Object.prototype.hasOwnProperty.call(value, key)) { copy[key] = structuredClone(value[key]); }
            }
            return copy;
          };
        }
        \(lib)
        ;(function () {
          var libs = (typeof lib !== 'undefined' && (lib.lib || lib)) || {};
          var require = function (name) {
            if (!(name in libs)) { throw new Error('Missing library: ' + name); }
            return libs[name];
          };
        \(core)
          globalThis.jsc = jsc.default;
        })();
        """
    }
}

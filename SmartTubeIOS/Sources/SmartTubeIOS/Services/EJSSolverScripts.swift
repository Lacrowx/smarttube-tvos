import Foundation

/// yt-dlp's EJS solver for YouTube's `n` and signature challenges, bundled as
/// `yt.solver.lib.min.js` (the meriyah parser and astring code generator) and
/// `yt.solver.core.min.js` (the solver).
///
/// Since ejs 0.9.0 the core loads its libraries with `require` and exports the solver as
/// `jsc.default`. `script(lib:core:)` hands the core a `require` of its own and defines a
/// global `jsc(input)` function, so callers don't depend on the ejs version.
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
    /// `lib` defines a global `lib`. The core runs inside a function, so the `require`,
    /// `meriyah` and `astring` it is given stay out of the global scope (a web page the script
    /// is injected into keeps seeing no `require`). Cores before 0.9.0 read `meriyah` and
    /// `astring`; 0.9.0 and later call `require`.
    static func script(lib: String, core: String) -> String {
        """
        \(lib)
        ;(function () {
          var libs = (typeof lib !== 'undefined' && (lib.lib || lib)) || {};
          var require = function (name) {
            if (!(name in libs)) { throw new Error('Missing library: ' + name); }
            return libs[name];
          };
          var meriyah = libs.meriyah, astring = libs.astring;
        \(core)
          globalThis.jsc = typeof jsc === 'function' ? jsc : jsc.default;
        })();
        """
    }
}

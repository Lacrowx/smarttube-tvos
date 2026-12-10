import Foundation
import JavaScriptCore
import Testing

@testable import SmartTubeIOS

// MARK: - EJS solver loading
//
// ejs 0.9.0 changed how its core finds meriyah/astring (`require`) and exports the solver
// (`jsc.default`). These tests load the bundled scripts the way NChallengeSolver does.

@Suite("EJS solver scripts")
struct EJSSolverScriptsTests {

    private func loadedContext() throws -> JSContext {
        let solver = try #require(EJSSolverScripts.bundled())
        let context = try #require(JSContext())
        context.evaluateScript(solver)
        #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
        return context
    }

    @Test("Bundled solver defines a global jsc function and no global require")
    func definesJscOnly() throws {
        let context = try loadedContext()
        #expect(context.evaluateScript("typeof jsc").toString() == "function")
        #expect(context.evaluateScript("typeof require").toString() == "undefined")
        #expect(context.evaluateScript("typeof meriyah").toString() == "undefined")
    }

    @Test("jsc answers a preprocessed-player request")
    func solvesPreprocessedPlayer() throws {
        let context = try loadedContext()
        let player = "_result.n = function (x) { return x.split('').reverse().join(''); };"
        context.setObject(player, forKeyedSubscript: "__player" as NSString)
        let request = "{type:'preprocessed',preprocessed_player:__player,requests:[{type:'n',challenges:['abc']}]}"
        let json = try #require(context.evaluateScript("JSON.stringify(jsc(\(request)))").toString())
        let solutions = try NChallengeSolver.solutions(fromJSON: json)
        #expect(solutions == ["abc": "cba"])
    }
}

// MARK: - structuredClone

@Suite("EJS solver in a bare JavaScriptCore context")
struct EJSSolverStructuredCloneTests {

    @Test("A plain JSContext has no structuredClone, so the solver must bring one")
    func parsesShorthandPropertiesWithoutStructuredClone() throws {
        let solver = try #require(EJSSolverScripts.bundled())
        let context = try #require(JSContext())
        context.evaluateScript(solver)
        #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
        // meriyah 7 clones identifiers with structuredClone while parsing shorthand properties.
        let parsed = context.evaluateScript(
            "var L = lib.lib || lib; JSON.stringify(L.meriyah.parse('x = {a, b}').body.length)")
        #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
        #expect(parsed?.toString() == "1")
    }
}

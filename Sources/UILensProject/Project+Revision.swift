#if os(macOS)
import Foundation
import UILensWatch

extension Project {
    /// The commit the project is at, with `-dirty` when it has changes on top; nil without git. Ask
    /// for every run: it changes while the project is open.
    public func revision() async -> String? {
        // Without the optional lock this never gets in the way of a git command the person runs.
        let answer = await Command.run(["git", "--no-optional-locks", "describe", "--always", "--dirty", "--abbrev=12", "--exclude=*"], in: root)
        guard answer.succeeded else { return nil }
        // Warnings share the output.
        return answer.output.split(separator: "\n").map(String.init).last { $0.wholeMatch(of: /[0-9a-f]{7,64}(-dirty)?/) != nil }
    }
}
#endif

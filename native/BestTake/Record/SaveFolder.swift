#if os(iOS)
import Foundation

/// In BestTake, sending a take imports a copy into your BestTake projects.
enum SaveFolder {
    static func store(_ url: URL) throws {}
    static func resolve() -> URL? { Library.shared.root }
    static func copy(_ file: URL, named name: String) throws {
        try Library.shared.importRecording(file, named: name)
    }
}
#endif

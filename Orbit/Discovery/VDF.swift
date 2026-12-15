import Foundation

/// Reader for Valve's text key/value format. Keys are matched without regard to case.
struct VDF {
    var values: [String: String] = [:]
    var children: [String: VDF] = [:]

    subscript(_ path: String...) -> VDF {
        path.reduce(self) { $0.children[$1.lowercased()] ?? VDF() }
    }

    func string(_ key: String) -> String? { values[key.lowercased()] }

    init() {}

    init(text: String) {
        var index = text.unicodeScalars.startIndex
        let scalars = text.unicodeScalars

        func token() -> (String, isBrace: Bool)? {
            while index < scalars.endIndex {
                let c = scalars[index]
                if c == "{" || c == "}" {
                    index = scalars.index(after: index)
                    return (String(c), true)
                }
                if c == "\"" {
                    index = scalars.index(after: index)
                    var result = String.UnicodeScalarView()
                    while index < scalars.endIndex && scalars[index] != "\"" {
                        if scalars[index] == "\\" { index = scalars.index(after: index) }
                        guard index < scalars.endIndex else { break }
                        result.append(scalars[index])
                        index = scalars.index(after: index)
                    }
                    if index < scalars.endIndex { index = scalars.index(after: index) }
                    return (String(result), false)
                }
                index = scalars.index(after: index)
            }
            return nil
        }

        func parse() -> VDF {
            var node = VDF()
            var key: String?
            while let (value, isBrace) = token() {
                if isBrace {
                    if value == "}" { break }
                    let child = parse()
                    if let key { node.children[key.lowercased()] = child }
                    key = nil
                } else if let pending = key {
                    node.values[pending.lowercased()] = value
                    key = nil
                } else {
                    key = value
                }
            }
            return node
        }
        self = parse()
    }

    init?(contentsOf url: URL) {
        guard let data = try? Data(contentsOf: url) else { return nil }
        self.init(text: String(decoding: data, as: UTF8.self))
    }
}

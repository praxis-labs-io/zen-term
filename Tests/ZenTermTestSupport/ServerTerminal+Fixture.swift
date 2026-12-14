import Foundation
import ServerKit

extension ServerTerminal {
    package static func fixture(_ fields: [String: Any]) throws -> ServerTerminal {
        let base: [String: Any] = [
            "address": "t7", "state": "live", "pid": 41, "argv": ["/bin/zsh", "-l"], "cwd": "/launch",
            "labels": [:], "cols": 80, "rows": 24, "title": "",
        ]
        let json = try JSONSerialization.data(withJSONObject: base.merging(fields) { $1 })
        return try JSONDecoder().decode(ServerTerminal.self, from: json)
    }
}

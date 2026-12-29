#if canImport(ZenTermCore)
    import Foundation
    import ZenTermCore

    extension LayoutDocument {
        static func coreUnreadable(_ error: LayoutUnreadableError) -> Unreadable {
            switch error {
            case .Schema(let schema): return .schema(schema.map(Int.init))
            case .Newer(let schema): return .newer(Int(schema))
            case .Damaged(let message): return .damaged(message)
            }
        }

        static func coreDecode(_ data: Data) throws -> LayoutDocument {
            let canonical: Data
            do {
                canonical = try layoutDecode(json: data)
            } catch let error as LayoutUnreadableError {
                throw coreUnreadable(error)
            } catch {
                throw Unreadable.damaged(String(describing: error))
            }
            do {
                return try JSONDecoder().decode(LayoutDocument.self, from: canonical)
            } catch {
                throw Unreadable.damaged(String(describing: error))
            }
        }

        func coreEncode() throws -> Data {
            let raw = try JSONEncoder().encode(self)
            do {
                return try layoutEncode(json: raw)
            } catch let error as LayoutUnreadableError {
                throw Self.coreUnreadable(error)
            }
        }

        func coreTransform(_ transform: (Data) throws -> Data) -> LayoutDocument {
            guard let raw = try? JSONEncoder().encode(self),
                let updated = try? transform(raw),
                let decoded = try? JSONDecoder().decode(LayoutDocument.self, from: updated)
            else { return self }
            return decoded
        }

        func coreOptionalTransform(_ transform: (Data) throws -> Data?) -> LayoutDocument? {
            guard let raw = try? JSONEncoder().encode(self),
                let data = try? transform(raw)
            else { return nil }
            return try? JSONDecoder().decode(LayoutDocument.self, from: data)
        }
    }

    /// Three-way layout merge backed by `zenterm-core`.
    public enum LayoutMerge {
        /// Reapplies `mine`'s changes since `base` onto `stored`, preserving pane moves and concurrent edits.
        public static func merged(base: LayoutDocument, mine: LayoutDocument, stored: LayoutDocument) -> LayoutDocument
        {
            let encoder = JSONEncoder()
            guard let baseJSON = try? encoder.encode(base),
                let mineJSON = try? encoder.encode(mine),
                let storedJSON = try? encoder.encode(stored),
                let mergedJSON = try? layoutMerge(baseJson: baseJSON, mineJson: mineJSON, storedJson: storedJSON),
                let decoded = try? JSONDecoder().decode(LayoutDocument.self, from: mergedJSON)
            else { return mine }
            return decoded
        }
    }
#endif

import Foundation

/// How many ideas the board shows in all and in each status, as
/// `GET /api/widget/ideas` sends them in `counts`: the same for every page,
/// status filter and order asked for. The board's status tabs carry these
/// numbers.
///
/// Wire shape:
/// ```json
/// "counts": { "all": 12, "open": 5, "under_consideration": 0, "planned": 3, … }
/// ```
///
/// Each status key decodes the way ``IdeaStatus`` does, so a status this SDK
/// does not know yet keeps its count under ``IdeaStatus/unknown(_:)``. A server
/// that sends no `counts` leaves ``IdeasResponse/counts`` `nil`, and the tabs
/// show no numbers.
public struct IdeaCounts: Codable, Sendable, Hashable {
    /// Every idea the board shows, whatever its status.
    public let all: Int
    /// The ideas in each status the server sent a number for.
    public let byStatus: [IdeaStatus: Int]

    public init(all: Int, byStatus: [IdeaStatus: Int]) {
        self.all = all
        self.byStatus = byStatus
    }

    /// The ideas in `status`, or `nil` when the server sent no number for it.
    public func count(for status: IdeaStatus) -> Int? {
        byStatus[status]
    }

    /// These counts with one more idea in `status`: an idea just sent that is
    /// public at once.
    func adding(_ status: IdeaStatus) -> IdeaCounts {
        var byStatus = byStatus
        byStatus[status, default: 0] += 1
        return IdeaCounts(all: all + 1, byStatus: byStatus)
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }

        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }

        static let all = Key(stringValue: "all")
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        all = try container.decode(Int.self, forKey: .all)
        var byStatus: [IdeaStatus: Int] = [:]
        for key in container.allKeys where key.stringValue != Key.all.stringValue {
            guard let count = try? container.decode(Int.self, forKey: key) else { continue }
            byStatus[IdeaStatus(rawValue: Self.snakeCased(key.stringValue))] = count
        }
        self.byStatus = byStatus
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(all, forKey: .all)
        for (status, count) in byStatus {
            try container.encode(count, forKey: Key(stringValue: status.rawValue))
        }
    }

    /// The SDK decodes with `.convertFromSnakeCase`, which turns these keys
    /// into camelCase too (`under_consideration` arrives as
    /// `underConsideration`). Status keys are lowercase snake_case on the wire,
    /// so this puts the underscores back; a key that already has them is kept.
    static func snakeCased(_ key: String) -> String {
        var result = ""
        for character in key {
            if character.isUppercase {
                result += "_" + character.lowercased()
            } else {
                result.append(character)
            }
        }
        return result
    }
}

/// The order of the board's ideas, sent to `GET /api/widget/ideas` as `sort`.
public enum IdeaSort: String, Sendable, CaseIterable {
    /// The most voted first: the server's order when no `sort` is sent.
    case top
    /// The most recently sent first (`sort=recent`).
    case recent
}

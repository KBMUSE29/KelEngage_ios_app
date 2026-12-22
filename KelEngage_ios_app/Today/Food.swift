import Foundation

/// The digits the Companion's lookup needs, from what the scanner reads.
enum Barcode {
    /// 8–14 digits, or nil. UPC-E (the short code on small packages) is written out as the full UPC-A, which is
    /// how the food databases list it.
    static func digits(_ payload: String, isUPCE: Bool = false) -> String? {
        let digits = payload.filter(\.isASCIIDigit)
        if isUPCE, let full = expandUPCE(digits) { return full }
        return (8...14).contains(digits.count) ? digits : nil
    }

    /// 8 digits (number system, 6 digits, check digit) → 12, or nil when it isn't a valid UPC-E.
    static func expandUPCE(_ code: String) -> String? {
        let d = Array(code)
        guard d.count == 8, d[0] == "0" || d[0] == "1" else { return nil }
        let m = Array(d[1...6])
        let body: String
        switch m[5] {
        case "0", "1", "2": body = String([m[0], m[1], m[5], "0", "0", "0", "0", m[2], m[3], m[4]])
        case "3": body = String([m[0], m[1], m[2], "0", "0", "0", "0", "0", m[3], m[4]])
        case "4": body = String([m[0], m[1], m[2], m[3], "0", "0", "0", "0", "0", m[4]])
        default: body = String([m[0], m[1], m[2], m[3], m[4], "0", "0", "0", "0", m[5]])
        }
        let full = String(d[0]) + body + String(d[7])
        return hasValidCheckDigit(full) ? full : nil
    }

    /// The check digit every EAN and UPC ends with; catches a mistyped number before it is looked up.
    static func hasValidCheckDigit(_ code: String) -> Bool {
        let values = code.compactMap(\.wholeNumberValue)
        guard values.count == code.count, values.count >= 8, let check = values.last else { return false }
        let sum = values.dropLast().reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
        return (10 - sum % 10) % 10 == check
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

/// `GET /api/food/<digits>`: the same answer as the web app's `food_lookup`.
struct FoodAnswer: Decodable {
    let ok: Bool
    let data: Food?
    let reason: String?

    struct Food: Decodable, Equatable {
        struct Item: Decodable, Equatable {
            let name: String
            let quantity: String?
        }
        let items: [Item]
        /// For one serving (or 100 g when the product lists no serving; `quantity` says which).
        let calories: Double
        let protein: Double
        let carbs: Double
        let fat: Double

        var name: String { items.first?.name ?? "Food" }
        var quantity: String? { items.first?.quantity }

        /// What gets logged for this many servings: totals, rounded as the web app rounds them.
        func logged(barcode: String, servings: Double, date: String) -> ScannedFood {
            let tenth = { (value: Double) in (value * servings * 10).rounded() / 10 }
            return ScannedFood(
                barcode: barcode, name: name, quantity: quantity, servings: servings,
                calories: (calories * servings).rounded(), protein: tenth(protein), carbs: tenth(carbs), fat: tenth(fat), date: date)
        }
    }
}

enum FoodLookup: Equatable {
    case found(FoodAnswer.Food)
    /// Not in the databases, or listed without calories.
    case notFound
}

extension CompanionAPI {
    func food(_ digits: String) async throws -> FoodLookup {
        do {
            let answer = try JSONDecoder().decode(FoodAnswer.self, from: try await send("api/food/\(digits)", method: "GET"))
            return answer.data.map(FoodLookup.found) ?? .notFound
        } catch APIError.rejected(404, let body) where body.contains("reason") {
            return .notFound
        } catch APIError.rejected(400, _) {
            return .notFound
        } catch APIError.rejected(404, _) {
            throw APIError.temporary("The Companion doesn't have the food lookup yet.")
        } catch is DecodingError {
            throw APIError.temporary("Couldn't read the food lookup's answer.")
        }
    }
}

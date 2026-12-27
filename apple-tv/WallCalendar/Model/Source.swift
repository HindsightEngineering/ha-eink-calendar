import Foundation
import UIKit

/// Where the pages come from: Home Assistant, or the samples in the app.
protocol PageSource: Sendable {
    func page(start: Day?) async throws -> PageData
    func recipe(meal: String) async throws -> Recipe
    func putAway(recipe: String) async throws
    func gone(leftover: String) async throws
    func photoIDs() async throws -> [String]
    func photo(_ id: String, width: Int, height: Int) async throws -> Data
    func recipePage(_ recipe: String, _ page: Int) async throws -> Data
}

enum SourceError: LocalizedError, Equatable {
    case unreachable, refused, noRecipe, unexpected(Int)

    var errorDescription: String? {
        switch self {
        case .unreachable: "Can’t reach Home Assistant. Check that it’s running and that this Apple TV is on the same network."
        case .refused: "Home Assistant doesn’t recognize this link. Its token may have been replaced: copy the link again."
        case .noRecipe: "That recipe isn’t there. If none of them open, update the calendar in Home Assistant to 0.8.0."
        case .unexpected(let code): "Home Assistant gave an answer this app doesn’t understand (\(code))."
        }
    }
}

struct HomeAssistantSource: PageSource {
    let link: CalendarLink

    /// Nothing cached on disk: the calendar is private, and always fresh.
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        settings.waitsForConnectivity = false
        return URLSession(configuration: settings)
    }()

    private func call(_ path: String, _ query: [String: String] = [:], method: String = "GET") async throws -> Data {
        var url = URLComponents(url: link.base.appendingPathComponent("api/eink_calendar/\(link.device)/\(path)"),
                                resolvingAgainstBaseURL: false)
        if !query.isEmpty { url?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let address = url?.url else { throw SourceError.unreachable }
        var request = URLRequest(url: address)
        request.httpMethod = method
        // In a header, so the token doesn't end up in anyone's log of addresses.
        request.setValue(link.token, forHTTPHeaderField: "X-Eink-Token")
        let data: Data, response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw SourceError.unreachable
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return data
        case 401, 403, 404: throw SourceError.refused   // the calendar answers 404 to a wrong token
        case let code: throw SourceError.unexpected(code)
        }
    }

    func page(start: Day?) async throws -> PageData {
        let data = try await call("data", start.map { ["start": $0.key] } ?? [:])
        do { return try JSONDecoder().decode(PageData.self, from: data) } catch { throw SourceError.unexpected(200) }
    }

    func recipe(meal: String) async throws -> Recipe {
        do {
            return try JSONDecoder().decode(Recipe.self, from: try await call("meal/\(meal)"))
        } catch SourceError.refused {
            // The page works with this link, so it's not the token.
            throw SourceError.noRecipe
        }
    }

    func putAway(recipe: String) async throws { _ = try await call("recipe/\(recipe)/done", method: "POST") }
    func gone(leftover: String) async throws { _ = try await call("leftover/\(leftover)/gone", method: "POST") }
    func photoIDs() async throws -> [String] { try JSONDecoder().decode([String].self, from: try await call("photos")) }
    func photo(_ id: String, width: Int, height: Int) async throws -> Data {
        try await call("photo/\(id)", ["w": "\(width)", "h": "\(height)"])
    }
    func recipePage(_ recipe: String, _ page: Int) async throws -> Data { try await call("recipe/\(recipe)/\(page)") }
}

/// A made-up family, moved to the current week. For trying the app before
/// connecting it, and for the automated tests.
actor SampleSource: PageSource {
    private var finished: Set<String> = []

    /// Every date in the sample moves by the same number of days.
    static func shifted(_ text: String, to today: Day) -> String {
        guard let from = text.firstMatch(of: #/"today":\s*"(\d{4}-\d\d-\d\d)"/#).map({ Day(String($0.1)) }) else { return text }
        let days = from.days(to: today)
        return text.replacing(#/\d{4}-\d\d-\d\d/#) { Day(String($0.output)).adding(days).key }
    }

    static func load(today: Day = Day(Date())) throws -> PageData {
        guard let url = Bundle.main.url(forResource: "sample", withExtension: "json") else { throw SourceError.unreachable }
        let text = shifted(try String(contentsOf: url, encoding: .utf8), to: today)
        return try JSONDecoder().decode(PageData.self, from: Data(text.utf8))
    }

    func page(start: Day?) async throws -> PageData {
        var page = try Self.load()
        page.photos = 3
        page.kitchen?.leftovers.removeAll { finished.contains($0.id) }
        if let start { page.start = start }
        return page
    }

    func recipe(meal: String) async throws -> Recipe {
        let text = """
        {"id": "sample", "title": "Weeknight turkey chili", "note": "Serves 6, 40 minutes",
         "ingredients": ["1 lb ground turkey", "1 onion, chopped", "3 cloves garlic, minced", "2 tbsp chili powder",
                         "1 can black beans, drained", "1 can diced tomatoes", "1 cup water"],
         "steps": ["Heat the oil in a large pot over medium-high heat.",
                   "Brown the turkey for 6 minutes, breaking it up with a spoon.",
                   "Add the onion and garlic. Cook 4 minutes, until soft.",
                   "Stir in the chili powder and cook 1 minute.",
                   "Add the beans, tomatoes and water. Simmer 25 minutes, stirring now and then.",
                   "Taste, add salt, and serve with your favorite toppings."],
         "tips": [{"kind": "temp", "title": "Turkey", "temp": "165°F", "text": "Check the thickest part, away from the bone."},
                  {"kind": "safety", "title": "Leftovers", "text": "In the fridge within 2 hours. Eat within 4 days, reheated to 165°F."},
                  {"kind": "cook", "title": "Watch the garlic", "text": "It burns quickly and turns bitter. Thirty seconds to a minute is plenty."}]}
        """
        return try JSONDecoder().decode(Recipe.self, from: Data(text.utf8))
    }

    func putAway(recipe: String) async throws {}
    func gone(leftover: String) async throws { finished.insert(leftover) }
    func photoIDs() async throws -> [String] { ["dawn", "meadow", "dusk"] }

    /// Painted hills, so the slideshow can be seen without anyone's photos.
    func photo(_ id: String, width: Int, height: Int) async throws -> Data {
        let hues: [CGFloat] = ["dawn": [0.06, 0.95, 0.72], "meadow": [0.55, 0.32, 0.4], "dusk": [0.72, 0.85, 0.65]][id] ?? [0.6, 0.6, 0.6]
        let size = CGSize(width: 1440, height: 1080)
        return UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.9) { context in
            let sky = CGGradient(colorsSpace: nil, colors: [
                UIColor(hue: hues[0], saturation: 0.45, brightness: 0.95, alpha: 1).cgColor,
                UIColor(hue: hues[1], saturation: 0.25, brightness: 1, alpha: 1).cgColor] as CFArray, locations: nil)!
            context.cgContext.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            UIColor(white: 1, alpha: 0.85).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 960, y: 230, width: 150, height: 150))
            for layer in 0..<4 {
                let n = CGFloat(layer), hill = UIBezierPath()
                hill.move(to: CGPoint(x: 0, y: size.height))
                for x in stride(from: CGFloat(0), through: size.width, by: 8) {
                    let y = 560 + n * 130 + sin(x / (240 - n * 30) + n * 2.1) * (70 - n * 8) + sin(x / 97 + n) * 14
                    hill.addLine(to: CGPoint(x: x, y: y))
                }
                hill.addLine(to: CGPoint(x: size.width, y: size.height))
                UIColor(hue: hues[2], saturation: 0.35 + n * 0.1, brightness: 0.75 - n * 0.16, alpha: 1).setFill()
                hill.fill()
            }
        }
    }

    static func leavingSoon(at now: Date) -> CalendarEvent {
        let start = now.addingTimeInterval(40 * 60), day = Day(start).key
        func text(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
        let json = """
        {"summary": "Soccer practice", "start": "\(text(start))", "end": "\(text(start.addingTimeInterval(3600)))",
         "first": "\(day)", "last": "\(day)", "location": "Brengle Terrace Park, Vista",
         "leave": {"at": "\(text(now.addingTimeInterval(12 * 60)))", "minutes": 18}}
        """
        return try! JSONDecoder().decode(CalendarEvent.self, from: Data(json.utf8))
    }
    func recipePage(_ recipe: String, _ page: Int) async throws -> Data { throw SourceError.unreachable }
}

import FlightCore
import SwiftUI

/// A photograph of each destination: the lead picture of the city's Wikipedia article.
/// Only the city name and airport position are sent, and the answer is remembered on disk.
@MainActor
final class Photos: ObservableObject {
    static let shared = Photos()
    @Published var urls: [String: URL] = [:]
    private var asked: Set<String> = []
    private var saved: [String: String] = UserDefaults.standard.dictionary(forKey: "photos") as? [String: String] ?? [:]

    func load(_ a: Airport) async {
        guard urls[a.code] == nil, !asked.contains(a.code) else { return }
        asked.insert(a.code)
        if let s = saved[a.code] { urls[a.code] = URL(string: s); return }
        func photo(_ p: [String: Any]) -> String? {
            guard let s = (p["thumbnail"] as? [String: Any])?["source"] as? String, s.lowercased().contains(".jp") else { return nil }
            return s
        }
        func title(_ p: [String: Any]) -> String { p["title"] as? String ?? "" }
        // first the city's own article; a village with no picture falls back to the best-known place around the airport
        let named = await search("intitle:\"\(a.city.replacingOccurrences(of: "\"", with: ""))\" nearcoord:60km,\(a.lat),\(a.lon)")
        let exact = named.first { (title($0) == a.city || title($0).hasPrefix(a.city + ",")) && photo($0) != nil }
        var pick = exact ?? named.first { title($0).hasPrefix(a.city) && !title($0).contains("Airport") && photo($0) != nil }
        if pick == nil {
            let around = await search("nearcoord:40km,\(a.lat),\(a.lon)")
            pick = around.first { !title($0).contains("Airport") && photo($0) != nil } ?? around.first { photo($0) != nil }
        }
        guard let s = pick.flatMap(photo), let url = URL(string: s) else { asked.remove(a.code); return }
        saved[a.code] = s
        UserDefaults.standard.set(saved, forKey: "photos")
        withAnimation(.easeOut(duration: 0.4)) { urls[a.code] = url }
    }

    /// Wikipedia articles matching a search, best first, each with its lead picture if it has one.
    private func search(_ words: String) async -> [[String: Any]] {
        var c = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        c.queryItems = [("action", "query"), ("format", "json"), ("generator", "search"), ("gsrlimit", "12"), ("prop", "pageimages"), ("pithumbsize", "640"),
                        ("gsrsearch", words)].map { URLQueryItem(name: $0.0, value: $0.1) }
        var req = URLRequest(url: c.url!)
        req.setValue("WheelsUp/0.1 (personal desktop app)", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = ((json["query"] as? [String: Any])?["pages"] as? [String: [String: Any]])?.values else { return [] }
        return pages.sorted { ($0["index"] as? Int ?? 99) < ($1["index"] as? Int ?? 99) }
    }
}

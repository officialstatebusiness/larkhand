import AppKit

/// Opening websites, searching, and (only when asked, and only when allowed) fetching small bits of data.
@MainActor
enum Web {
    /// "apple dot com", "www.example.org/news", "example" → a URL. Nil if it can't be a web address.
    static func address(from spoken: String) -> URL? {
        var s = spoken.lowercased()
        for (word, mark) in [(" dot ", "."), (" slash ", "/"), (" colon ", ":"), (" dash ", "-"), (" hyphen ", "-")] {
            s = s.replacingOccurrences(of: word, with: mark)
        }
        s = s.replacingOccurrences(of: "dot com", with: ".com")
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
        for prefix in ["the website ", "website ", "the site ", "site ", "the page "] where s.hasPrefix(prefix) {
            s.removeFirst(prefix.count)
        }
        s = s.replacingOccurrences(of: " ", with: "")
        guard !s.isEmpty else { return nil }
        if !s.contains(".") { s += ".com" }
        if !s.hasPrefix("http://") && !s.hasPrefix("https://") { s = "https://" + s }
        guard let url = URL(string: s), let host = url.host, host.contains("."),
              host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        return url
    }

    static func open(_ url: URL) throws {
        guard NSWorkspace.shared.open(url) else { throw LarkhandError.cannotDo("I couldn't open \(url.host ?? "that page").") }
        Extras.shared.remember(url)
    }

    /// Online fetches happen only if the person has allowed them in Settings, or says yes now.
    static func permitFetch(_ ctx: ActionContext, from host: String) async throws {
        if ctx.settings.allowInternetFetch { return }
        let yes = await ctx.confirmer.confirm("Go online to \(host)?",
            detail: "Larkhand only uses the internet when you ask. You can allow this permanently in Settings › Safety.")
        if !yes { throw LarkhandError.declined }
    }

    static func get(_ url: URL) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("Larkhand/1.0 (personal assistant)", forHTTPHeaderField: "User-Agent")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw LarkhandError.network("That site sent back something I can't read.") }
            guard (200..<400).contains(http.statusCode) else {
                throw LarkhandError.network("The site answered with error \(http.statusCode).")
            }
            return (data, http)
        } catch let e as URLError {
            throw LarkhandError.network(WebDescriptions.describe(e))
        }
    }

    // MARK: Page summary

    struct PageGist {
        var title: String
        var description: String?
        var paragraphs: [String]

        var spoken: String {
            var parts = [title]
            if let d = description { parts.append(d) }
            parts.append(contentsOf: paragraphs)
            return parts.joined(separator: "\n\n")
        }
    }

    static func gist(of url: URL) async throws -> PageGist {
        let (data, http) = try await get(url)
        guard (http.mimeType ?? "text/html").contains("html") else {
            throw LarkhandError.cannotDo("That address isn't a web page I can read aloud.")
        }
        let html = String(decoding: data.prefix(2_000_000), as: UTF8.self)
        return HTMLGist.extract(html, fallbackTitle: url.host ?? "The page")
    }

    // MARK: Weather (Open-Meteo, free, no account; data CC BY 4.0)

    private struct Places: Decodable {
        struct Place: Decodable { let name: String; let latitude: Double; let longitude: Double; let country: String?; let admin1: String? }
        let results: [Place]?
    }

    private struct Forecast: Decodable {
        struct Current: Decodable { let temperature_2m: Double; let weather_code: Int; let wind_speed_10m: Double }
        struct Daily: Decodable { let temperature_2m_max: [Double]; let temperature_2m_min: [Double]; let precipitation_probability_max: [Int?]? }
        let current: Current
        let daily: Daily
    }

    static func weather(at place: String) async throws -> String {
        var find = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        find.queryItems = [URLQueryItem(name: "name", value: place), URLQueryItem(name: "count", value: "1"),
                           URLQueryItem(name: "language", value: "en")]
        let (placeData, _) = try await get(find.url!)
        guard let spot = (try? JSONDecoder().decode(Places.self, from: placeData))?.results?.first else {
            throw LarkhandError.notFound("I couldn't find a place called \(place).")
        }
        let usUnits = Locale.current.measurementSystem == .us
        var ask = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        ask.queryItems = [
            URLQueryItem(name: "latitude", value: String(spot.latitude)),
            URLQueryItem(name: "longitude", value: String(spot.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,wind_speed_10m"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            URLQueryItem(name: "forecast_days", value: "1"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "temperature_unit", value: usUnits ? "fahrenheit" : "celsius"),
            URLQueryItem(name: "wind_speed_unit", value: usUnits ? "mph" : "kmh"),
        ]
        let (data, _) = try await get(ask.url!)
        guard let f = try? JSONDecoder().decode(Forecast.self, from: data) else {
            throw LarkhandError.network("The weather service sent back something I couldn't read.")
        }
        let unit = usUnits ? "°F" : "°C"
        let where_ = [spot.name, spot.admin1].compactMap { $0 }.joined(separator: ", ")
        var line = "In \(where_) it's \(Int(f.current.temperature_2m.rounded()))\(unit) and \(sky(f.current.weather_code))"
        if let hi = f.daily.temperature_2m_max.first, let lo = f.daily.temperature_2m_min.first {
            line += ". Today: high \(Int(hi.rounded()))\(unit), low \(Int(lo.rounded()))\(unit)"
        }
        if let rain = f.daily.precipitation_probability_max?.first ?? nil, rain >= 20 {
            line += ", \(rain)% chance of rain"
        }
        return line + ". (Weather data: Open-Meteo.com)"
    }

    /// WMO weather code → words.
    static func sky(_ code: Int) -> String {
        switch code {
        case 0: return "clear"
        case 1: return "mostly clear"
        case 2: return "partly cloudy"
        case 3: return "overcast"
        case 45, 48: return "foggy"
        case 51, 53, 55, 56, 57: return "drizzling"
        case 61, 63, 65, 66, 67: return "raining"
        case 71, 73, 75, 77: return "snowing"
        case 80, 81, 82: return "showery"
        case 85, 86: return "snow showers"
        case 95, 96, 99: return "stormy"
        default: return "unsettled"
        }
    }
}

/// A deliberately small HTML reader: title, description, and the first real paragraphs.
enum HTMLGist {
    static func extract(_ html: String, fallbackTitle: String) -> Web.PageGist {
        let title = firstMatch(#"<title[^>]*>(.*?)</title>"#, in: html).map(clean) ?? fallbackTitle
        let description = firstMatch(#"<meta[^>]+name=["']description["'][^>]+content=["']([^"']+)["']"#, in: html).map(clean)
            ?? firstMatch(#"<meta[^>]+property=["']og:description["'][^>]+content=["']([^"']+)["']"#, in: html).map(clean)
        var body = html
        for tag in ["script", "style", "noscript", "nav", "header", "footer", "svg", "form"] {
            body = body.replacingOccurrences(of: "<\(tag)\\b[^>]*>.*?</\(tag)>", with: " ",
                                             options: [.regularExpression, .caseInsensitive])
        }
        var paragraphs: [String] = []
        for p in allMatches(#"<p\b[^>]*>(.*?)</p>"#, in: body) {
            let text = clean(p)
            if text.count >= 60, !paragraphs.contains(text) { paragraphs.append(text) }
            if paragraphs.count == 3 { break }
        }
        return Web.PageGist(title: title, description: description, paragraphs: paragraphs)
    }

    static func clean(_ fragment: String) -> String {
        var s = fragment.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'",
                        "&nbsp;": " ", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…", "&rsquo;": "’", "&lsquo;": "‘",
                        "&ldquo;": "“", "&rdquo;": "”"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        s = s.replacingOccurrences(of: "&#(\\d+);", with: "", options: .regularExpression)
        return s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    private static func firstMatch(_ pattern: String, in s: String) -> String? {
        allMatches(pattern, in: s).first
    }

    private static func allMatches(_ pattern: String, in s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).compactMap {
            $0.numberOfRanges > 1 ? ns.substring(with: $0.range(at: 1)) : nil
        }
    }
}

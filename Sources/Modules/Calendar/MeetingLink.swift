import Foundation

/// Toplantı hizmeti — "Katıl" düğmesinin erişilebilirlik etiketi ve satır ipucu için.
nonisolated public enum MeetingService: String, Sendable, CaseIterable {
    case zoom
    case googleMeet
    case teams
    case webex
    case faceTime
    /// Tanınmayan ama olayın kendi URL'sinde ya da konumunda duran https bağlantısı.
    case web

    /// Kullanıcıya gösterilen ad.
    public var displayName: String {
        switch self {
        case .zoom: "Zoom"
        case .googleMeet: "Google Meet"
        case .teams: "Microsoft Teams"
        case .webex: "Webex"
        case .faceTime: "FaceTime"
        case .web: String(localized: "link")
        }
    }
}

/// Bir takvim olayından çıkarılmış katılma bağlantısı.
///
/// Saf ve yan etkisiz: EventKit'i tanımaz, yalnız olayın `url`, `location` ve
/// `notes` alanlarını okur. Test edilebilirlik için bilinçli olarak böyle.
nonisolated public struct MeetingLink: Equatable, Hashable, Sendable {
    public let url: URL
    public let service: MeetingService

    public init(url: URL, service: MeetingService) {
        self.url = url
        self.service = service
    }

    /// Katılma bağlantısını bulur.
    ///
    /// Öncelik:
    /// 1. Tanınan bir hizmet (Zoom, Meet, Teams, Webex, FaceTime) — sırasıyla
    ///    `url`, `location`, `notes` alanlarında aranır; ilk bulunan kazanır.
    /// 2. Genel https yedeği — yalnız `url` ve `location` alanlarından. Notlardaki
    ///    rastgele bağlantılar (belge, gündem) "Katıl" olarak sunulmaz.
    public static func extract(url: URL?, location: String?, notes: String?) -> MeetingLink? {
        let fromURL = url.map { [$0] } ?? []
        let fromLocation = links(in: location)
        let fromNotes = links(in: notes)

        for candidate in fromURL + fromLocation + fromNotes {
            if let service = knownService(for: candidate) {
                return MeetingLink(url: candidate, service: service)
            }
        }
        for candidate in fromURL + fromLocation where isGenericFallback(candidate) {
            return MeetingLink(url: candidate, service: .web)
        }
        return nil
    }

    // MARK: - Tanıma

    /// Bağlantı tanınan bir toplantı hizmetine mi ait?
    static func knownService(for url: URL) -> MeetingService? {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "zoommtg" || scheme == "zoomus" { return .zoom }
        if scheme == "msteams" { return .teams }
        guard scheme == "https" || scheme == "http",
              let host = url.host(percentEncoded: false)?.lowercased()
        else { return nil }
        let path = url.path(percentEncoded: false).lowercased()

        if host.matches(domain: "zoom.us") || host.matches(domain: "zoomgov.com") {
            let joinPrefixes = ["/j/", "/my/", "/w/", "/s/", "/wc/join/"]
            return joinPrefixes.contains(where: path.hasPrefix) ? .zoom : nil
        }
        if host == "meet.google.com" {
            // Kök ya da yardım sayfası değil, bir oda kodu olmalı.
            let code = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return !code.isEmpty && !code.hasPrefix("_") ? .googleMeet : nil
        }
        if host == "teams.microsoft.com" || host == "teams.live.com" {
            return path.hasPrefix("/l/meetup-join") || path.hasPrefix("/meet/") ? .teams : nil
        }
        if host.matches(domain: "webex.com") {
            let markers = ["/meet/", "/join/", "j.php", "/wbxmjs/joinservice", "/m/"]
            return markers.contains(where: path.contains) ? .webex : nil
        }
        if host == "facetime.apple.com" {
            return path.hasPrefix("/join") ? .faceTime : nil
        }
        return nil
    }

    /// Genel yedek olarak kabul edilir mi: yalnız https ve takvim/yardım sayfası değil.
    static func isGenericFallback(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty
        else { return false }
        let excluded = ["calendar.google.com", "accounts.google.com", "support.google.com", "aka.ms"]
        return !excluded.contains(where: { host.matches(domain: $0) })
    }

    // MARK: - Metinden bağlantı çıkarma

    /// Serbest metindeki bağlantılar, geçtikleri sırayla. Outlook'un `<https://…>`
    /// sarmalı ve satır sonu noktalaması `NSDataDetector` tarafından ayıklanır.
    static func links(in text: String?) -> [URL] {
        guard let text, !text.isEmpty,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, options: [], range: range).compactMap { match in
            guard let url = match.url else { return nil }
            // `mailto:` ve `tel:` katılma bağlantısı değildir.
            let scheme = url.scheme?.lowercased() ?? ""
            return ["https", "http", "zoommtg", "zoomus", "msteams"].contains(scheme) ? url : nil
        }
    }
}

private extension String {
    /// `host` bu alan adı ya da onun bir alt alanı mı? (`us02web.zoom.us` → `zoom.us`)
    nonisolated func matches(domain: String) -> Bool {
        self == domain || hasSuffix("." + domain)
    }
}

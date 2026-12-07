import Foundation

/// Reads schedules from Planning Center Services and phone numbers from Planning Center People.
/// Uses a Personal Access Token (Application ID + Secret) from api.planningcenteronline.com/oauth/applications.
struct PlanningCenterClient {
    var appID: String
    var secret: String

    struct ServiceType: Identifiable, Hashable {
        var id: String
        var name: String
    }

    enum PCOError: LocalizedError {
        case missingCredentials
        case http(Int, String)
        case noServiceType
        case noPlan(String)

        var errorDescription: String? {
            switch self {
            case .missingCredentials:
                return "Add your Planning Center Application ID and Secret in Settings."
            case .http(let code, let detail):
                if code == 401 { return "Planning Center didn't accept the Application ID or Secret." }
                return "Planning Center returned an error (\(code)). \(detail)"
            case .noServiceType:
                return "Choose a service type in Settings."
            case .noPlan(let when):
                return "No plan in Planning Center has a service time during \(when)."
            }
        }
    }

    private static let base = URL(string: "https://api.planningcenteronline.com")!

    // MARK: Public

    func serviceTypes() async throws -> [ServiceType] {
        let items = try await getAll("/services/v2/service_types", query: ["order": "sequence"])
        return items.compactMap { item in
            guard let id = item["id"] as? String,
                  let attrs = item["attributes"] as? [String: Any],
                  let name = attrs["name"] as? String else { return nil }
            return ServiceType(id: id, name: name)
        }
    }

    /// Finds the plan whose service time falls in this window occurrence and returns
    /// everyone scheduled on it who hasn't declined, with their mobile numbers.
    func roster(serviceTypeID: String, occurrence: ServiceClock.Occurrence) async throws -> Roster {
        guard !appID.isEmpty, !secret.isEmpty else { throw PCOError.missingCredentials }
        guard !serviceTypeID.isEmpty else { throw PCOError.noServiceType }

        let plansPath = "/services/v2/service_types/\(serviceTypeID)/plans"
        var candidates = (try? await getPage(plansPath, query: ["filter": "future", "order": "sort_date", "per_page": "6"]).data) ?? []
        let recent = (try? await getPage(plansPath, query: ["filter": "past", "order": "-sort_date", "per_page": "3"]).data) ?? []
        candidates.append(contentsOf: recent)

        // A service time counts if it starts up to an hour before the window opens, or any time inside it.
        let earliest = occurrence.start.addingTimeInterval(-3600)
        var match: (planID: String, title: String, start: Date)?

        for plan in candidates {
            guard let planID = plan["id"] as? String else { continue }
            let times = try await getAll("\(plansPath)/\(planID)/plan_times", query: [:])
            for t in times {
                guard let attrs = t["attributes"] as? [String: Any],
                      (attrs["time_type"] as? String ?? "service") == "service",
                      let startString = attrs["starts_at"] as? String,
                      let start = Self.parseDate(startString),
                      start >= earliest, start < occurrence.end else { continue }
                if match == nil || start < match!.start {
                    let attrs = plan["attributes"] as? [String: Any]
                    let title = (attrs?["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                        ?? (attrs?["dates"] as? String) ?? "Plan"
                    match = (planID, title, start)
                }
            }
            if match != nil { break }
        }

        guard let plan = match else {
            throw PCOError.noPlan(ServiceClock.describe(occurrence.window))
        }

        let membersPage = try await getAllWithIncluded("\(plansPath)/\(plan.planID)/team_members",
                                                       query: ["include": "team", "per_page": "100"])
        var teamNames: [String: String] = [:]
        for inc in membersPage.included where (inc["type"] as? String) == "Team" {
            if let id = inc["id"] as? String,
               let name = (inc["attributes"] as? [String: Any])?["name"] as? String {
                teamNames[id] = name
            }
        }

        var people: [RosterPerson] = []
        for m in membersPage.data {
            guard let attrs = m["attributes"] as? [String: Any] else { continue }
            let rawStatus = (attrs["status"] as? String ?? "U").lowercased()
            if rawStatus.hasPrefix("d") { continue }              // declined
            let status: ScheduleStatus = rawStatus.hasPrefix("c") ? .confirmed : .pending
            let rels = m["relationships"] as? [String: Any]
            let personID = ((rels?["person"] as? [String: Any])?["data"] as? [String: Any])?["id"] as? String
            let teamID = ((rels?["team"] as? [String: Any])?["data"] as? [String: Any])?["id"] as? String
            let name = attrs["name"] as? String ?? "Unknown"
            people.append(RosterPerson(
                id: personID ?? (m["id"] as? String ?? UUID().uuidString),
                name: name,
                team: teamID.flatMap { teamNames[$0] } ?? "Team",
                position: attrs["team_position_name"] as? String ?? "",
                status: status,
                phone: nil))
        }

        // One person can hold two positions; look each person up once.
        var phoneCache: [String: String?] = [:]
        for i in people.indices {
            let pid = people[i].id
            if phoneCache[pid] == nil {
                phoneCache[pid] = .some(try? await mobileNumber(personID: pid))
            }
            people[i].phone = phoneCache[pid] ?? nil
        }

        return Roster(windowID: occurrence.window.id, windowStart: occurrence.start,
                      planTitle: plan.title, people: people, fetchedAt: Date())
    }

    // MARK: People

    private func mobileNumber(personID: String) async throws -> String? {
        let numbers = try await getAll("/people/v2/people/\(personID)/phone_numbers", query: [:])
        let parsed: [(number: String, location: String, primary: Bool)] = numbers.compactMap { n in
            guard let a = n["attributes"] as? [String: Any], let number = a["number"] as? String else { return nil }
            return (number, (a["location"] as? String ?? "").lowercased(), a["primary"] as? Bool ?? false)
        }
        let pick = parsed.first { $0.location == "mobile" }
            ?? parsed.first { $0.primary }
            ?? parsed.first
        return pick.flatMap { PhoneNumber.e164($0.number) }
    }

    // MARK: HTTP

    private struct Page {
        var data: [[String: Any]]
        var included: [[String: Any]]
        var next: URL?
    }

    private func getPage(_ path: String, query: [String: String]) async throws -> Page {
        var comps = URLComponents(url: Self.base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return try await fetch(comps.url!)
    }

    private func fetch(_ url: URL) async throws -> Page {
        guard !appID.isEmpty, !secret.isEmpty else { throw PCOError.missingCredentials }
        var request = URLRequest(url: url, timeoutInterval: 15)
        let token = Data("\(appID):\(secret)".utf8).base64EncodedString()
        request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(code) else {
            let detail = ((json["errors"] as? [[String: Any]])?.first?["detail"] as? String) ?? ""
            throw PCOError.http(code, detail)
        }
        let items: [[String: Any]]
        if let list = json["data"] as? [[String: Any]] { items = list }
        else if let one = json["data"] as? [String: Any] { items = [one] }
        else { items = [] }
        let next = ((json["links"] as? [String: Any])?["next"] as? String).flatMap(URL.init(string:))
        return Page(data: items, included: json["included"] as? [[String: Any]] ?? [], next: next)
    }

    private func getAll(_ path: String, query: [String: String]) async throws -> [[String: Any]] {
        try await getAllWithIncluded(path, query: query).data
    }

    private func getAllWithIncluded(_ path: String, query: [String: String]) async throws -> Page {
        var page = try await getPage(path, query: query)
        var all = page
        var hops = 0
        while let next = page.next, hops < 8 {
            page = try await fetch(next)
            all.data += page.data
            all.included += page.included
            hops += 1
        }
        all.next = nil
        return all
    }

    static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}

/// A made-up roster so the window has something to show before Planning Center is connected.
enum DemoRoster {
    static func make(for occurrence: ServiceClock.Occurrence) -> Roster {
        let people: [RosterPerson] = [
            .init(id: "d1", name: "Jordan Ellis", team: "Band", position: "Drums", status: .confirmed, phone: "+15555550101"),
            .init(id: "d2", name: "Priya Nair", team: "Band", position: "Keys", status: .confirmed, phone: "+15555550102"),
            .init(id: "d3", name: "Marcus Webb", team: "Band", position: "Bass", status: .pending, phone: "+15555550103"),
            .init(id: "d4", name: "Tessa Moreno", team: "Band", position: "Electric guitar", status: .confirmed, phone: "+15555550104"),
            .init(id: "d5", name: "Hannah Cole", team: "Vocals", position: "Lead vocal", status: .confirmed, phone: "+15555550105"),
            .init(id: "d6", name: "Eli Brooks", team: "Vocals", position: "Harmony", status: .pending, phone: nil),
            .init(id: "d7", name: "Grace Kim", team: "Vocals", position: "Harmony", status: .confirmed, phone: "+15555550107"),
            .init(id: "d8", name: "Sam Ortiz", team: "Tech", position: "ProPresenter", status: .confirmed, phone: "+15555550108")
        ]
        return Roster(windowID: occurrence.window.id, windowStart: occurrence.start,
                      planTitle: "Sample plan", people: people, fetchedAt: Date())
    }
}

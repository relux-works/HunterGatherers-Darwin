import Foundation

struct CampSiteChoice: Identifiable {
    let id: String
    let role: String
    let title: String
    let enabled: Bool
    var selected = false
}

/// A pending chooser belongs to the turn that opened it. Opening and cancellation never choose a role.
struct CampSiteChoices<Context: Equatable> {
    private(set) var openedFor: Context?
    private(set) var site: String?

    mutating func activate(
        _ options: [CampSiteChoice], site id: String, in context: Context, current: Bool
    ) -> String? {
        guard current, let first = options.first else { return nil }
        if site != nil {
            if openedFor == context { cancel() }
            return nil
        }
        if options.count == 1 { return first.enabled ? first.id : nil }
        openedFor = context
        site = id
        return nil
    }

    mutating func select(
        _ id: String, from options: [CampSiteChoice], site source: String, in context: Context,
        current: Bool
    ) -> String? {
        guard site == source, openedFor == context else { return nil }
        guard current else {
            cancel()
            return nil
        }
        guard options.contains(where: { $0.id == id && $0.enabled }) else { return nil }
        cancel()
        return id
    }

    mutating func cancel() {
        openedFor = nil
        site = nil
    }
}

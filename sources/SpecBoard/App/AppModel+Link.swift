import Foundation

/// A place in a project as a link names it: `specboard://<plan>/<section>:<card>` — a field after the
/// card's name as a path goes on into it, a section alone or the project alone; `?branch=<name>` the
/// tree it opens in; what follows `#` (a heading's number or words) kept, not yet read. The app is
/// the scheme's (`Info.plist`), so a comment in the code that names a document of the project opens
/// it where an editor takes the link.
nonisolated struct AppLink: Equatable {
    static let scheme = "specboard"

    var project: String
    /// The section or the card, as the tools name it (percent-decoded: a name quoted in it as a path
    /// quotes it); empty for the project alone.
    var path: String
    var branch: String?
    var anchor: String?

    /// None for a URL of another scheme, or one naming no project.
    init?(_ url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let project = (parts.percentEncodedHost?.removingPercentEncoding ?? parts.host), !project.isEmpty else { return nil }
        self.project = project
        path = String(parts.path.drop { $0 == "/" })
        branch = parts.queryItems?.first { $0.name == "branch" }?.value.flatMap { $0.isEmpty ? nil : $0 }
        anchor = parts.fragment
    }
}

extension AppModel {
    /// The project a link names: by its id, its name, its slug, then its name in any case.
    func project(named named: String) -> ProjectSummary? {
        projects.first(where: { $0.id == named }) ?? projects.first(where: { $0.name == named })
            ?? projects.first(where: { $0.slug == named })
            ?? projects.first(where: { $0.name.lowercased() == named.lowercased() })
    }

    /// A link opened (`AppLink`): the project, off the project list, in the tree it names, and there the
    /// card in its editor or the section's diagram — shown, nothing written, as a link may come from
    /// anywhere. A link that came while the app was starting is opened once it has. False, with why
    /// said, where it leads nowhere.
    @discardableResult
    func openLink(_ url: URL) -> Bool {
        guard let link = AppLink(url) else {
            tell(error: { L10n.text(.Lines.linkCantOpen(url.absoluteString), in: $0) })
            return false
        }
        guard case .ready = phase else {
            shared.hold(url)
            return true
        }
        let named = link.project
        guard let project = project(named: named) else {
            tell(error: { L10n.text(.Lines.linkNoProject(named), in: $0) })
            return false
        }
        if detail?.project.id != project.id {
            lastError = nil
            select(project.id)
        }
        // Not opened (its agent does not answer, or it could not be read): nothing of the project
        // before is opened in its place, and why it was not, when it was said, is said with it.
        guard detail?.project.id == project.id else {
            let why = lastError
            tell(error: { language in
                why.map { L10n.text(.Lines.linkCantOpenProjectWhy(project.name, $0), in: language) }
                    ?? L10n.text(.Lines.linkCantOpenProject(project.name), in: language)
            })
            return false
        }
        if let branch = link.branch {
            switch branch.lowercased() {
            case SchemaDirectory.mainWord: openBranch(nil)
            case Board.word: openBoard()
            default:
                guard let found = branches.first(where: { $0.name.lowercased() == branch.lowercased() }) else {
                    tell(error: { L10n.text(.Lines.linkNoBranch(branch), in: $0) })
                    return false
                }
                openBranch(found.id)
            }
        }
        atHome = false
        lastError = nil
        guard !link.path.isEmpty else { return true }
        if !PathText.hasSection(link.path), let detail, let section = detail.directory.section(named: link.path) {
            selectSection(section.id)
            showCards()
            return true
        }
        guard open(path: link.path) else {
            tell(error: { L10n.text(.Lines.linkNoPlace(link.path), in: $0) })
            return false
        }
        return true
    }
}

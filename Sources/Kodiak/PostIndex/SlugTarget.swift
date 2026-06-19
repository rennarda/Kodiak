import Foundation

/// A wiki-link target the renderer can resolve. Posts and pages share the
/// title-keyed map but live at different URL paths, so the kind needs to
/// travel with the slug to build the right href.
public struct SlugTarget: Equatable, Sendable {
    public enum Kind: Sendable {
        case post
        case page
    }

    public let slug: String
    public let kind: Kind

    public init(slug: String, kind: Kind) {
        self.slug = slug
        self.kind = kind
    }
}

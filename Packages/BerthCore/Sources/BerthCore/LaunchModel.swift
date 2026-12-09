import Foundation

public struct LaunchModel: Sendable, Hashable {
    public let slug: String
    public let title: String
    public let efforts: [String]

    public init(slug: String, title: String, efforts: [String] = []) {
        self.slug = slug
        self.title = title
        self.efforts = efforts
    }
}

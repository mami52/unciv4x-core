// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
/// One line of Unciv civilopediaText (FormattedLine as read from json): `{"text": …}` plus the attributes that decide
/// where the generated lines go (ICivilopediaText.assembleCivilopediaText: isEmpty, linkType) and how it is drawn.
struct CivilopediaLine: Decodable {
    let text: String
    let link: String?
    let extraImage: String?
    /// FormattedLine.icon / separator / starred / indent / header.
    let icon: String?
    let separator: Bool
    let starred: Bool
    let indent: Int
    let header: Int
    /// FormattedLine.imageSize / size / padding / color / centered / iconCrossed - read for the mod checker's
    /// FormattedLine.unsupportedReasons (nil: not given - Float.NaN / Int.MIN_VALUE there)
    let imageSize: Double?
    let size: Int?
    let padding: Double?
    let color: String
    let centered: Bool
    let iconCrossed: Bool
    private enum CodingKeys: String, CodingKey { case text, link, extraImage, icon, separator, starred, indent, header, imageSize, size, padding, color, centered, iconCrossed }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        link = try c.decodeIfPresent(String.self, forKey: .link)
        extraImage = try c.decodeIfPresent(String.self, forKey: .extraImage)
        icon = try? c.decodeIfPresent(String.self, forKey: .icon)
        separator = (try? c.decodeIfPresent(Bool.self, forKey: .separator)) ?? false
        starred = (try? c.decodeIfPresent(Bool.self, forKey: .starred)) ?? false
        indent = (try? c.decodeIfPresent(Int.self, forKey: .indent)) ?? 0
        header = (try? c.decodeIfPresent(Int.self, forKey: .header)) ?? 0
        imageSize = try? c.decodeIfPresent(Double.self, forKey: .imageSize)
        size = try? c.decodeIfPresent(Int.self, forKey: .size)
        padding = try? c.decodeIfPresent(Double.self, forKey: .padding)
        color = (try? c.decodeIfPresent(String.self, forKey: .color)) ?? ""
        centered = (try? c.decodeIfPresent(Bool.self, forKey: .centered)) ?? false
        iconCrossed = (try? c.decodeIfPresent(Bool.self, forKey: .iconCrossed)) ?? false
    }
    /// FormattedLine.isEmpty: nothing to display - no text, image, star, icon, link or separator.
    var isEmpty: Bool { text.isEmpty && (extraImage ?? "").isEmpty && !starred && (icon ?? "").isEmpty && (link ?? "").isEmpty && !separator }
    /// FormattedLine.linkType != None.
    var hasLink: Bool { !(link ?? "").isEmpty }
}

import SwiftUI

/// The spacing scale of the front end, so that controls sit at the same
/// distances everywhere: buttons in a row, stacked buttons, and the inset
/// of a row of actions under a picture.
enum Spacing {
    /// Between controls that sit side by side in one row.
    static let controls: CGFloat = 12
    /// Between buttons stacked in a column.
    static let stacked: CGFloat = 10
    /// Between a picture and the row of controls under it.
    static let underPicture: CGFloat = 10
    /// Vertical inset of a row of actions inside a form or bar.
    static let rowInset: CGFloat = 6
    /// Horizontal and vertical padding of a bar along a window edge.
    static let bar: CGFloat = 16
}

import SwiftUI

/// One type scale and spacing for the whole app, so everything lines up.
enum Theme {
    // macOS text styles (HIG): Body 13, Callout 12, Subheadline 11. Nothing below 10.
    static let body = Font.body                                   // 13
    static let bodyMedium = Font.body.weight(.medium)
    static let table = Font.callout                               // 12: dense data rows
    static let small = Font.subheadline                           // 11
    static let smallBold = Font.subheadline.weight(.semibold)
    static let title = Font.headline                              // 13 bold
    static let code = Font.system(size: 12, design: .monospaced)
    static let codeBold = Font.system(size: 12, weight: .semibold, design: .monospaced)

    static let pad: CGFloat = 12       // horizontal padding of every pane
    static let barHeight: CGFloat = 30 // filter bar, pane headers, status bar
}

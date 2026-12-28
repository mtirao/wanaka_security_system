import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension Color {
    static var secondarySystemBackground: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color(uiColor: .secondarySystemBackground)
        #endif
    }

    static var cardSurface: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color(uiColor: .secondarySystemGroupedBackground)
        #endif
    }

    static var secondaryFill: Color {
        #if os(macOS)
        Color(nsColor: .quaternaryLabelColor).opacity(0.35)
        #else
        Color(uiColor: .secondarySystemFill)
        #endif
    }
}

extension ToolbarItemPlacement {
    static var trailingAction: ToolbarItemPlacement {
        #if os(macOS)
        .primaryAction
        #else
        .topBarTrailing
        #endif
    }

    static var leadingAction: ToolbarItemPlacement {
        #if os(macOS)
        .navigation
        #else
        .topBarLeading
        #endif
    }
}

enum PlatformKeyboard {
    case defaultKeyboard
    case url
    case email
    case phone
}

extension View {
    @ViewBuilder
    func insetGroupedList() -> some View {
        #if os(macOS)
        self.listStyle(.inset)
        #else
        self.listStyle(.insetGrouped)
        #endif
    }

    @ViewBuilder
    func inlineNavigationTitle() -> some View {
        #if os(macOS)
        self
        #else
        self.navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder
    func noAutocapitalization() -> some View {
        #if os(macOS)
        self.autocorrectionDisabled(true)
        #else
        self.textInputAutocapitalization(.never)
            .autocorrectionDisabled(true)
        #endif
    }

    @ViewBuilder
    func keyboard(_ kind: PlatformKeyboard) -> some View {
        #if os(macOS)
        self
        #else
        switch kind {
        case .defaultKeyboard:
            self.keyboardType(.default)
        case .url:
            self.keyboardType(.URL)
        case .email:
            self.keyboardType(.emailAddress)
        case .phone:
            self.keyboardType(.phonePad)
        }
        #endif
    }

    @ViewBuilder
    func macOSSheetFrame(minWidth: CGFloat = 460, idealWidth: CGFloat = 520, minHeight: CGFloat = 480, idealHeight: CGFloat = 620) -> some View {
        #if os(macOS)
        self.frame(minWidth: minWidth, idealWidth: idealWidth, minHeight: minHeight, idealHeight: idealHeight)
        #else
        self
        #endif
    }
}

enum PlatformClipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

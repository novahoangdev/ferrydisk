// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Ferrydisk contributors

import Foundation

/// UI language. "auto" follows the macOS language list (Vietnamese if it comes
/// before English there, otherwise English). Switching applies immediately because
/// the menu is rebuilt every time it opens.
enum Language: String, CaseIterable {
    case auto, en, vi

    private static let key = "language"

    static var setting: Language {
        get { Language(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .auto }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// The language actually used for text.
    static var current: Language {
        switch setting {
        case .en, .vi: return setting
        case .auto:
            for code in Locale.preferredLanguages {
                if code.hasPrefix("vi") { return .vi }
                if code.hasPrefix("en") { return .en }
            }
            return .en
        }
    }
}

/// Pick the English or Vietnamese text for the current language.
func tr(_ en: String, _ vi: String) -> String {
    Language.current == .vi ? vi : en
}

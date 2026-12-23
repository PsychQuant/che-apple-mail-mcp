import Foundation

/// Text from outside (a path) shown on one line of a report (#817, #772).
public enum DisplayText {
    /// Control characters, U+0085, U+2028 and U+2029 (and the backslash, so the result is unambiguous)
    /// written as `\u{XXXX}`, so the text never breaks into extra lines.
    public static func escaped(_ text: String) -> String {
        var shown = ""
        for scalar in text.unicodeScalars {
            if scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value) || scalar.value == 0x2028
                || scalar.value == 0x2029 || scalar == "\\" {
                shown += String(format: "\\u{%04X}", scalar.value)
            } else {
                shown.unicodeScalars.append(scalar)
            }
        }
        return shown
    }
}

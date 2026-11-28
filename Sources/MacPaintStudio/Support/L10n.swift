import Foundation

/// Localized string lookup. Keys are the French source strings (development language);
/// translations live in Resources/<lang>.lproj/Localizable.strings.
func tr(_ key: String) -> String {
    NSLocalizedString(key, bundle: .module, comment: "")
}

/// Localized format string.
func trf(_ key: String, _ args: CVarArg...) -> String {
    String(format: tr(key), arguments: args)
}

/// Localized string for a French word that has several English meanings ("Annuler" = Undo / Cancel).
/// Looks up "context|key" first; falls back to the plain key (so French shows the key itself).
func trc(_ key: String, _ context: String) -> String {
    let k = "\(context)|\(key)"
    let v = NSLocalizedString(k, bundle: .module, comment: "")
    return v == k ? tr(key) : v
}

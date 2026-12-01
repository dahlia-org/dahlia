enum SettingsInfoPresentation {
    case hidden
    case hover
    case activated

    mutating func updateHover(_ isHovering: Bool) {
        guard self != .activated else { return }
        self = isHovering ? .hover : .hidden
    }
}

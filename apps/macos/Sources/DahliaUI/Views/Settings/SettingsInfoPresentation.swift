package enum SettingsInfoPresentation {
    case hidden
    case hover
    case activated

    package mutating func updateHover(_ isHovering: Bool) {
        guard self != .activated else { return }
        self = isHovering ? .hover : .hidden
    }
}

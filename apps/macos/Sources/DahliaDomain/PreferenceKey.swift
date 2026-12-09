/// The value type is part of a preference's identity at every read, write, and UI binding.
package struct PreferenceKey<Value>: Sendable {
    package let name: String

    package init(_ name: String) { self.name = name }
}

// Intentionally empty.
//
// An app extension is entered at `NSExtensionMain` (see the linker flag in
// Package.swift), which instantiates `NSExtensionPrincipalClass` from the appex
// Info.plist. SwiftPM still wants an entry file in an executable target.

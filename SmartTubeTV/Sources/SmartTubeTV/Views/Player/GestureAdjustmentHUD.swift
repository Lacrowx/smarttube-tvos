import SwiftUI

// MARK: - GestureAdjustmentHUD (#19)
//
// Transient icon + fill-bar shown while the user drags to adjust brightness
// (left half) or volume (right half) — same visual language as iOS Control
// Center's own brightness/volume sliders, so it reads as a system-level
// adjustment rather than an app-specific control.
//
// Not #if os(iOS)-gated: nothing here is iOS-specific (only its call site in
// TOSPlayerView.swift is), and keeping it cross-platform lets `adjustedValue`'s
// pure math run under `swift test`, which always builds for the macOS host —
// an iOS-gated file would never be compiled or tested by that command at all.

struct GestureAdjustmentInfo: Equatable {
    enum Kind: Equatable {
        case brightness
        case volume
    }
    let kind: Kind
    let value: Float  // 0...1

}

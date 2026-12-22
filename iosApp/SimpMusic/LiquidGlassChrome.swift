/*
 * SimpMusic - https://github.com/maxrave-dev/SimpMusic
 * Copyright (C) 2023-present maxrave-dev and contributors
 *
 * Licensed under the GNU General Public License v3.0 with additional terms
 * under section 7 (see the LICENSE file). In short:
 * - Do not use this code in closed-source or non-GPL software. Any software
 *   that includes it and is distributed must be released, with its full
 *   source code, under the GPL v3.
 * - Keep this notice intact and show "Based on SimpMusic by maxrave-dev"
 *   in the app's About or Credits screen.
 * - Give modified versions a different name, application ID and icon, and do
 *   not use the SimpMusic name or logo.
 * - Do not use this code to train, fine-tune or evaluate AI models.
 *
 * Violations will be reported, including DMCA takedown notices to the
 * hosting service or app store.
 */

import Combine
import ComposeApp
import Foundation
import SwiftUI

/// Fixed tab IDs matching `NativeChromeTabId` in `IosNativeChrome.kt`.
enum NativeChromeTab: Int32, CaseIterable, Identifiable {
    case home = 0
    case mixForYou = 1
    case analytics = 2
    case library = 3
    case search = 4

    var id: Int32 { rawValue }

    var mask: Int32 { 1 << rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .mixForYou: return "Mix"
        case .analytics: return "Stats"
        case .library: return "Library"
        case .search: return "Search"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .mixForYou: return "sparkles"
        case .analytics: return "chart.bar.fill"
        case .library: return "books.vertical.fill"
        case .search: return "magnifyingglass"
        }
    }
}

/// Lightweight MainActor observable state driving the native iOS 26+ Liquid Glass chrome.
/// Using `ObservableObject` keeps the model cleanly usable from iOS 16+ while the view
/// itself is gated behind `@available(iOS 26.0, *)`.
final class NativeChromeModel: ObservableObject {
    static let shared = NativeChromeModel()

    @Published var isVisible: Bool = false
    @Published var isExpanded: Bool = true
    @Published var selectedTab: NativeChromeTab = .home
    @Published var availableTabsMask: Int32 = NativeChromeTab.home.mask | NativeChromeTab.library.mask | NativeChromeTab.search.mask
    @Published var showMiniPlayer: Bool = false
    @Published var title: String = ""
    @Published var artist: String = ""
    @Published var artworkUrl: String = ""
    @Published var isPlaying: Bool = false
    @Published var progress: Double = 0
    @Published var isDarkTheme: Bool = true

    var barTabs: [NativeChromeTab] {
        [NativeChromeTab.home, .mixForYou, .analytics, .library].filter {
            (availableTabsMask & $0.mask) != 0
        }
    }

    func apply(
        isVisible: Bool,
        isExpanded: Bool,
        selectedTabId: Int32,
        availableTabsMask: Int32,
        showMiniPlayer: Bool,
        title: String,
        artist: String,
        artworkUrl: String,
        isPlaying: Bool,
        progress: Double,
        isDarkTheme: Bool
    ) {
        let clampedProgress = max(0, min(1, progress))
        let nextTab = NativeChromeTab(rawValue: selectedTabId) ?? .home

        if self.isVisible != isVisible || self.isExpanded != isExpanded || self.showMiniPlayer != showMiniPlayer {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                self.isVisible = isVisible
                self.isExpanded = isExpanded
                self.showMiniPlayer = showMiniPlayer
            }
        }
        if self.selectedTab != nextTab {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                self.selectedTab = nextTab
            }
        }
        if self.availableTabsMask != availableTabsMask { self.availableTabsMask = availableTabsMask }
        if self.title != title { self.title = title }
        if self.artist != artist { self.artist = artist }
        if self.artworkUrl != artworkUrl { self.artworkUrl = artworkUrl }
        if self.isPlaying != isPlaying { self.isPlaying = isPlaying }
        if abs(self.progress - clampedProgress) > 0.002 { self.progress = clampedProgress }
        if self.isDarkTheme != isDarkTheme { self.isDarkTheme = isDarkTheme }
    }
}

/// Bridges Kotlin state updates to `NativeChromeModel` on the main actor.
/// Marked `nonisolated` so Swift 6 accepts calls from any Kotlin thread safely.
nonisolated final class NativeChromeBridgeImpl: NSObject, NativeChromeBridge {
    static let shared = NativeChromeBridgeImpl()

    @MainActor
    static func register() {
        IosAppHooksKt.iosSetNativeChromeBridge(bridge: shared)
    }

    func updateState(
        isVisible: Bool,
        isExpanded: Bool,
        selectedTabId: Int32,
        availableTabsMask: Int32,
        showMiniPlayer: Bool,
        title: String,
        artist: String,
        artworkUrl: String,
        isPlaying: Bool,
        progress: Double,
        isDarkTheme: Bool
    ) {
        Task { @MainActor in
            NativeChromeModel.shared.apply(
                isVisible: isVisible,
                isExpanded: isExpanded,
                selectedTabId: selectedTabId,
                availableTabsMask: availableTabsMask,
                showMiniPlayer: showMiniPlayer,
                title: title,
                artist: artist,
                artworkUrl: artworkUrl,
                isPlaying: isPlaying,
                progress: progress,
                isDarkTheme: isDarkTheme
            )
        }
    }
}

/// Real Apple iOS 26+ Liquid Glass host shell floating over the Compose canvas.
/// Renders zero Compose blur/backdrop sampling overhead on the tab bar & mini-player.
@available(iOS 26.0, *)
struct NativeLiquidGlassOverlay: View {
    @ObservedObject var model: NativeChromeModel
    @Namespace private var glassNamespace
    @State private var miniDragOffset: CGFloat = 0

    var body: some View {
        if model.isVisible {
            GlassEffectContainer(spacing: 12) {
                VStack(spacing: 10) {
                    if model.isExpanded {
                        if model.showMiniPlayer {
                            miniPlayerCapsule
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        expandedToolbarRow
                            .transition(.scale(scale: 0.92, anchor: .bottomLeading).combined(with: .opacity))
                    } else {
                        collapsedToolbarRow
                            .transition(.scale(scale: 0.92, anchor: .bottomLeading).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .environment(\.colorScheme, model.isDarkTheme ? .dark : .light)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .allowsHitTesting(true)
        }
    }

    private var expandedToolbarRow: some View {
        HStack(spacing: 12) {
            tabBarCapsule
            searchCircleButton
        }
    }

    private var collapsedToolbarRow: some View {
        HStack(spacing: 10) {
            Button {
                IosAppHooksKt.iosNativeExpandBar()
            } label: {
                Image(systemName: model.selectedTab.systemImage)
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 56, height: 56)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .glassEffectID("collapsed-tab", in: glassNamespace)
            .accessibilityLabel("Expand navigation bar")

            if model.showMiniPlayer {
                miniPlayerCapsule
            } else {
                Spacer(minLength: 0)
            }
        }
    }

    private var tabBarCapsule: some View {
        HStack(spacing: 2) {
            ForEach(model.barTabs) { tab in
                let isSelected = model.selectedTab == tab
                Button {
                    IosAppHooksKt.iosNativeSelectTab(tabId: tab.rawValue)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 17, weight: isSelected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.8))
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.primary.opacity(model.isDarkTheme ? 0.14 : 0.08))
                                .matchedGeometryEffect(id: "active-tab-pill", in: glassNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(height: 64)
        .glassEffect(.regular.interactive(), in: .capsule)
        .glassEffectID("tab-bar", in: glassNamespace)
    }

    private var searchCircleButton: some View {
        let isSelected = model.selectedTab == .search
        return Button {
            IosAppHooksKt.iosNativeSelectTab(tabId: NativeChromeTab.search.rawValue)
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: isSelected ? .bold : .semibold))
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                .frame(width: 56, height: 56)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .glassEffectID("search-fab", in: glassNamespace)
        .accessibilityLabel("Search")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var miniPlayerCapsule: some View {
        HStack(spacing: 10) {
            artworkView
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title.isEmpty ? "Not Playing" : model.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !model.artist.isEmpty {
                    Text(model.artist)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                IosAppHooksKt.iosNativeTogglePlayPause()
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")

            Button {
                IosAppHooksKt.iosNativeNextTrack()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next track")
        }
        .padding(.leading, 8)
        .padding(.trailing, 8)
        .frame(height: 56)
        .overlay(alignment: .bottom) {
            GeometryReader { proxy in
                Rectangle()
                    .fill(Color.primary.opacity(0.45))
                    .frame(width: max(0, proxy.size.width * model.progress), height: 2)
            }
            .frame(height: 2)
            .padding(.horizontal, 18)
            .padding(.bottom, 1)
            .allowsHitTesting(false)
        }
        .contentShape(Capsule())
        .onTapGesture {
            IosAppHooksKt.iosNativeOpenNowPlaying()
        }
        .offset(x: miniDragOffset * 0.25)
        .gesture(
            DragGesture(minimumDistance: 16)
                .onChanged { value in
                    if abs(value.translation.width) > abs(value.translation.height) {
                        miniDragOffset = value.translation.width
                    }
                }
                .onEnded { value in
                    let dx = value.translation.width
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                        miniDragOffset = 0
                    }
                    if dx > 72 {
                        IosAppHooksKt.iosNativePreviousTrack()
                    } else if dx < -72 {
                        IosAppHooksKt.iosNativeNextTrack()
                    }
                }
        )
        .glassEffect(.regular.interactive(), in: .capsule)
        .glassEffectID("mini-player", in: glassNamespace)
    }

    @ViewBuilder
    private var artworkView: some View {
        if let url = URL(string: model.artworkUrl), !model.artworkUrl.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                default:
                    artworkPlaceholder
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(Circle())
        } else {
            artworkPlaceholder
                .frame(width: 40, height: 40)
                .clipShape(Circle())
        }
    }

    private var artworkPlaceholder: some View {
        ZStack {
            Color.primary.opacity(0.12)
            Image(systemName: "music.note")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }
}

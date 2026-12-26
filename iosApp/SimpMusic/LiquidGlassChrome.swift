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
import UIKit

/// Fixed tab IDs matching `NativeChromeTabId` in `IosNativeChrome.kt`.
nonisolated enum NativeChromeTab: Int32, CaseIterable, Identifiable {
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

/// Isolated progress observable so audio progress ticks only transform the 2pt progress bar
/// on the GPU without invalidating the tab bar, Search FAB, or GlassEffectContainer.
final class MiniProgressModel: ObservableObject {
    static let shared = MiniProgressModel()
    @Published var progress: Double = 0
}

/// Lightweight in-memory artwork cache so mini-player thumbnails appear instantly with zero
/// re-downloads or flicker during bar collapse/expand transitions.
private final class ArtworkMemoryCache: @unchecked Sendable {
    static let shared = ArtworkMemoryCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 40
    }

    func image(for url: String) -> UIImage? {
        cache.object(forKey: url as NSString)
    }

    func set(_ image: UIImage, for url: String) {
        cache.setObject(image, forKey: url as NSString)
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
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                self.isVisible = isVisible
                self.isExpanded = isExpanded
                self.showMiniPlayer = showMiniPlayer
            }
        }
        if self.selectedTab != nextTab {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                self.selectedTab = nextTab
            }
        }
        if self.availableTabsMask != availableTabsMask { self.availableTabsMask = availableTabsMask }
        if self.title != title { self.title = title }
        if self.artist != artist { self.artist = artist }
        if self.artworkUrl != artworkUrl { self.artworkUrl = artworkUrl }
        if self.isPlaying != isPlaying { self.isPlaying = isPlaying }
        if self.isDarkTheme != isDarkTheme { self.isDarkTheme = isDarkTheme }

        if abs(MiniProgressModel.shared.progress - clampedProgress) > 0.004 {
            MiniProgressModel.shared.progress = clampedProgress
        }
    }
}

/// Bridges Kotlin state updates to `NativeChromeModel` on the main actor.
/// Marked `nonisolated` so Swift 6 accepts calls from any Kotlin thread safely.
nonisolated final class NativeChromeBridgeImpl: NSObject, NativeChromeBridge {
    @MainActor
    static func register() {
        IosAppHooksKt.iosSetNativeChromeBridge(bridge: NativeChromeBridgeImpl())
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
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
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
}

/// Real Apple iOS 26+ Liquid Glass host shell floating over the Compose canvas.
/// All optical refraction, specular edges, morphing, and haptics run natively in Core Animation / Metal.
@available(iOS 26.0, *)
struct NativeLiquidGlassOverlay: View {
    @ObservedObject var model: NativeChromeModel
    @ObservedObject var progressModel: MiniProgressModel
    @Namespace private var glassNamespace
    @State private var miniDragOffset: CGSize = .zero

    var body: some View {
        if model.isVisible {
            GlassEffectContainer(spacing: 10) {
                VStack(spacing: 10) {
                    if model.isExpanded {
                        if model.showMiniPlayer {
                            miniPlayerCapsule
                        }
                        expandedToolbarRow
                    } else {
                        collapsedToolbarRow
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 2)
            }
            .environment(\.colorScheme, model.isDarkTheme ? .dark : .light)
            .sensoryFeedback(.selection, trigger: model.selectedTab)
            .sensoryFeedback(.impact(weight: .light), trigger: model.isPlaying)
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
                    .foregroundStyle(.primary)
                    .frame(width: 56, height: 56)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Circle())
            .glassEffectID("tab-morph", in: glassNamespace)
            .glassEffectTransition(.matchedGeometry)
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
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.62))
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.primary.opacity(model.isDarkTheme ? 0.16 : 0.10))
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
        .glassEffect(.regular.interactive(), in: Capsule())
        .glassEffectID("tab-morph", in: glassNamespace)
        .glassEffectTransition(.matchedGeometry)
    }

    private var searchCircleButton: some View {
        let isSelected = model.selectedTab == .search
        return Button {
            IosAppHooksKt.iosNativeSelectTab(tabId: NativeChromeTab.search.rawValue)
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: isSelected ? .bold : .semibold))
                .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.85))
                .frame(width: 56, height: 56)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .glassEffectID("search-fab", in: glassNamespace)
        .glassEffectTransition(.materialize)
        .accessibilityLabel("Search")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var miniPlayerCapsule: some View {
        HStack(spacing: 10) {
            CachedArtworkView(urlString: model.artworkUrl)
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
        .padding(.horizontal, 8)
        .frame(height: 56)
        .overlay(alignment: .bottom) {
            MiniProgressBar(progressModel: progressModel)
        }
        .contentShape(Capsule())
        .onTapGesture {
            IosAppHooksKt.iosNativeOpenNowPlaying()
        }
        .offset(x: miniDragOffset.width * 0.25, y: max(0, miniDragOffset.height * 0.35))
        .gesture(
            DragGesture(minimumDistance: 16)
                .onChanged { value in
                    miniDragOffset = value.translation
                }
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        miniDragOffset = .zero
                    }
                    if dy > 64 && abs(dy) > abs(dx) {
                        IosAppHooksKt.iosNativeStopPlayer()
                    } else if dx > 72 && abs(dx) > abs(dy) {
                        IosAppHooksKt.iosNativePreviousTrack()
                    } else if dx < -72 && abs(dx) > abs(dy) {
                        IosAppHooksKt.iosNativeNextTrack()
                    }
                }
        )
        .glassEffect(.regular.interactive(), in: Capsule())
        .glassEffectID("mini-player", in: glassNamespace)
        .glassEffectTransition(.materialize)
    }
}

/// GPU-only progress line: only this leaf view updates on audio ticks.
@available(iOS 26.0, *)
private struct MiniProgressBar: View {
    @ObservedObject var progressModel: MiniProgressModel

    var body: some View {
        Capsule()
            .fill(Color.primary.opacity(0.45))
            .frame(height: 2)
            .scaleEffect(x: max(0.001, CGFloat(progressModel.progress)), y: 1, anchor: .leading)
            .padding(.horizontal, 18)
            .padding(.bottom, 2)
            .allowsHitTesting(false)
    }
}

/// Memory-cached thumbnail view avoiding repeat network fetches and flicker during glass transitions.
private struct CachedArtworkView: View {
    let urlString: String
    @State private var uiImage: UIImage?

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.primary.opacity(0.12)
                    Image(systemName: "music.note")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(Circle())
        .task(id: urlString) {
            guard !urlString.isEmpty, let url = URL(string: urlString) else {
                uiImage = nil
                return
            }
            if let cached = ArtworkMemoryCache.shared.image(for: urlString) {
                uiImage = cached
                return
            }
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                if let decoded = UIImage(data: data) {
                    ArtworkMemoryCache.shared.set(decoded, for: urlString)
                    if !Task.isCancelled {
                        uiImage = decoded
                    }
                }
            } catch {
                // Keep placeholder quietly on transient network/cancellation errors.
            }
        }
    }
}

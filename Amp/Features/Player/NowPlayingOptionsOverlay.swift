import SwiftUI
import UIKit

/// Floating native iOS 26 / iOS 27 Liquid Glass track card presented when tapping the 3-dots (`⋯`)
/// button in Now Playing. Sized intrinsically (`fixedSize(vertical: true)`), kept strictly inside
/// safe areas, and using the exact existing icons across the app.
struct NowPlayingOptionsOverlay: View {
    let song: Song
    /// Global frame of the ⋯ button the card morphs out of.
    let sourceFrame: CGRect
    let onQueue: () -> Void
    let onPlaylist: () -> Void
    let onVisualizer: () -> Void
    let onInfoTags: () -> Void
    let onLyrics: () -> Void
    let onEqualizer: () -> Void
    let onSleepTimer: () -> Void
    let onArtist: () -> Void
    let onAlbum: () -> Void
    let onShare: () -> Void
    let onDelete: () -> Void
    let onDismiss: () -> Void

    @Environment(PlayerController.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.playerReduceMotion) private var reduceMotion

    @State private var appeared = false
    @State private var cardFrame: CGRect = .zero

    /// Unit-point of the ⋯ button inside the card, so the card grows out of (and back into) it.
    private var morphAnchor: UnitPoint {
        guard cardFrame.width > 1, cardFrame.height > 1, sourceFrame != .zero else { return UnitPoint(x: 0.5, y: 1.0) }
        let x = (sourceFrame.midX - cardFrame.minX) / cardFrame.width
        let y = (sourceFrame.midY - cardFrame.minY) / cardFrame.height
        return UnitPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1.4))
    }

    private var liveSong: Song {
        library.songs.first(where: { $0.id == song.id }) ?? song
    }

    private var primaryInk: Color {
        colorScheme == .light ? Color.black.opacity(0.88) : Color.white.opacity(0.95)
    }

    private var secondaryInk: Color {
        colorScheme == .light ? Color.black.opacity(0.55) : Color.white.opacity(0.62)
    }

    private var separatorInk: Color {
        colorScheme == .light ? Color.black.opacity(0.10) : Color.white.opacity(0.14)
    }

    private var destructiveInk: Color {
        colorScheme == .light ? Color(red: 0.86, green: 0.18, blue: 0.18) : Color(red: 1.0, green: 0.42, blue: 0.38)
    }

    private var trackSummary: String {
        var parts: [String] = []
        if liveSong.durationMs > 0 {
            parts.append(formatDuration(liveSong.durationMs))
        }
        let format = (liveSong.codec ?? liveSong.url.pathExtension).uppercased()
        if !format.isEmpty {
            parts.append(format)
        }
        if liveSong.bitrate > 0 {
            parts.append("\(liveSong.bitrate / 1000) kbps")
        } else if liveSong.sampleRate > 0 {
            parts.append(String(format: "%.1f kHz", Double(liveSong.sampleRate) / 1000))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ZStack {
            Color.black.opacity(appeared ? 0.18 : 0.0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { dismissAnimated() }

            glassCard
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 44)
                .padding(.top, 56)
                .padding(.bottom, 40)
                .background(GeometryReader { proxy in
                    Color.clear
                        .onAppear { cardFrame = proxy.frame(in: .global) }
                        .onChange(of: proxy.frame(in: .global)) { _, new in cardFrame = new }
                })
                // Native menu morph: starts at the size of the ⋯ button, anchored on it, and
                // expands with a springy overshoot while the content blurs/fades in.
                .scaleEffect(appeared || reduceMotion ? 1.0 : 0.16, anchor: morphAnchor)
                .blur(radius: appeared || reduceMotion ? 0 : 10)
                .opacity(appeared ? 1.0 : 0.0)
        }
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.spring(response: 0.46, dampingFraction: 0.74)) {
                    appeared = true
                }
            }
        }
    }

    private var glassCard: some View {
        let current = liveSong
        let subtitle = [current.artist, current.album]
            .map { $0.trimmed }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        return VStack(alignment: .leading, spacing: 8) {
            // Header: Cover + Metadata + Existing AppleMusicFavoriteButton
            HStack(alignment: .center, spacing: 11) {
                SongArtworkView(song: current, maxPixels: 280)
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(current.title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(primaryInk)
                        .lineLimit(1)

                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(primaryInk.opacity(0.84))
                            .lineLimit(1)
                    }

                    if !trackSummary.isEmpty {
                        Text(trackSummary)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }

                    AppleMusicFavoriteButton(
                        itemID: current.id,
                        isFavorite: current.isFavorite,
                        iconSize: 17,
                        hitSize: 30,
                        ink: primaryInk,
                        activeInk: primaryInk,
                        reduceMotion: reduceMotion
                    ) {
                        actions.toggleFavorite(current)
                    }
                    .offset(x: -6)
                }

                Spacer(minLength: 0)

                // Share, top-right corner (same symbol as the library song menu).
                VStack {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                        runAndDismiss(onShare)
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(primaryInk)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(FloatingControlPressStyle())
                    .accessibilityLabel(L("Share"))
                    Spacer(minLength: 0)
                }
                .frame(height: 60)
            }

            Rectangle()
                .fill(separatorInk)
                .frame(height: 0.75)

            // Primary 2-column actions using exact existing app symbols
            VStack(spacing: 2) {
                HStack(spacing: 8) {
                    actionItem(title: L("Queue"), icon: "list.bullet", action: { runAndDismiss(onQueue) })
                    actionItem(title: L("Add to playlist"), icon: "text.badge.plus", action: { runAndDismiss(onPlaylist) })
                }
                HStack(spacing: 8) {
                    actionItem(title: L("Visualizer"), icon: "waveform", action: { runAndDismiss(onVisualizer) })
                    actionItem(title: L("Lyrics"), icon: "quote.bubble", action: { runAndDismiss(onLyrics) })
                }
                HStack(spacing: 8) {
                    actionItem(title: L("Info & tags"), icon: "info.circle", action: { runAndDismiss(onInfoTags) })
                    actionItem(
                        title: player.sleepTimerActive ? L("Sleep timer (on)") : L("Sleep timer"),
                        icon: player.sleepTimerActive ? "moon.zzz.fill" : "moon.zzz",
                        action: { runAndDismiss(onSleepTimer) }
                    )
                }
                HStack(spacing: 8) {
                    actionItem(title: L("Equalizer"), icon: "slider.vertical.3", action: { runAndDismiss(onEqualizer) })
                    actionItem(title: L("Go to artist"), icon: "music.mic", action: { runAndDismiss(onArtist) })
                }
            }

            Rectangle()
                .fill(separatorInk)
                .frame(height: 0.75)

            // Navigation row
            actionItem(title: L("Go to album"), icon: "square.stack", action: { runAndDismiss(onAlbum) })

            Rectangle()
                .fill(separatorInk)
                .frame(height: 0.75)

            // Destructive row at bottom
            actionItem(title: L("Delete from device"), icon: "trash", tint: destructiveInk, action: { runAndDismiss(onDelete) })
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassSurface(cornerRadius: 30, enabled: settings.glassEnabled, interactive: false)
        .shadow(color: .black.opacity(colorScheme == .light ? 0.14 : 0.34), radius: 28, y: 12)
    }

    private func actionItem(title: String, icon: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        let color = tint ?? primaryInk
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
            action()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(color)
                    .frame(width: 22, alignment: .center)

                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(FloatingControlPressStyle())
    }

    private func runAndDismiss(_ callback: @escaping () -> Void) {
        dismissAnimated(then: callback)
    }

    private func dismissAnimated(then completion: (() -> Void)? = nil) {
        if reduceMotion {
            appeared = false
            onDismiss()
            completion?()
        } else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.95)) {
                appeared = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                onDismiss()
                completion?()
            }
        }
    }
}

import SwiftUI
import UIKit

/// Floating native iOS 26 / iOS 27 Liquid Glass track card presented when tapping the 3-dots (`⋯`)
/// button in Now Playing. Features cover header + favorite button and clean borderless 2-column rows.
struct NowPlayingOptionsOverlay: View {
    let song: Song
    let onQueue: () -> Void
    let onPlaylist: () -> Void
    let onVisualizer: () -> Void
    let onInfoTags: () -> Void
    let onLyrics: () -> Void
    let onSleepTimer: () -> Void
    let onArtist: () -> Void
    let onAlbum: () -> Void
    let onDelete: () -> Void
    let onDismiss: () -> Void

    @Environment(PlayerController.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.playerReduceMotion) private var reduceMotion

    @State private var appeared = false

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
        GeometryReader { geo in
            let height = geo.size.height
            let bottomClearance = max(height * 0.25, 180)

            ZStack(alignment: .bottom) {
                Color.black.opacity(appeared ? 0.16 : 0.0)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { dismissAnimated() }

                glassCard
                    .padding(.horizontal, 22)
                    .padding(.bottom, bottomClearance)
                    .scaleEffect(appeared || reduceMotion ? 1.0 : 0.92, anchor: .bottom)
                    .opacity(appeared ? 1.0 : 0.0)
                    .offset(y: appeared || reduceMotion ? 0 : 12)
            }
        }
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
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

        return VStack(alignment: .leading, spacing: 14) {
            // Header: Cover + Metadata + Favorite button
            HStack(alignment: .top, spacing: 14) {
                SongArtworkView(song: current, maxPixels: 280)
                    .frame(width: 82, height: 82)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(current.title)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(primaryInk)
                        .lineLimit(1)

                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(primaryInk.opacity(0.84))
                            .lineLimit(1)
                    }

                    if !trackSummary.isEmpty {
                        Text(trackSummary)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                        actions.toggleFavorite(current)
                    } label: {
                        Image(systemName: current.isFavorite ? "star.fill" : "star")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(current.isFavorite ? Color.yellow : primaryInk)
                            .frame(width: 34, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(colorScheme == .light ? Color.black.opacity(0.06) : Color.white.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                    .accessibilityLabel(L("Favorite"))
                }

                Spacer(minLength: 0)
            }

            Rectangle()
                .fill(separatorInk)
                .frame(height: 0.75)

            // Primary 2-column actions directly on glass
            VStack(spacing: 4) {
                HStack(spacing: 12) {
                    actionItem(title: L("Delete"), icon: "trash", tint: destructiveInk, action: { runAndDismiss(onDelete) })
                    actionItem(title: L("Queue"), icon: "list.bullet", action: { runAndDismiss(onQueue) })
                }
                HStack(spacing: 12) {
                    actionItem(title: L("Playlist"), icon: "plus", action: { runAndDismiss(onPlaylist) })
                    actionItem(title: L("Visualizer"), icon: "waveform", action: { runAndDismiss(onVisualizer) })
                }
                HStack(spacing: 12) {
                    actionItem(title: L("Info / Tags"), icon: "info.circle", action: { runAndDismiss(onInfoTags) })
                    actionItem(title: L("Lyrics"), icon: "quote.bubble", action: { runAndDismiss(onLyrics) })
                }
                HStack(spacing: 12) {
                    actionItem(
                        title: player.sleepTimerActive ? L("Sleep timer (on)") : L("Sleep timer"),
                        icon: player.sleepTimerActive ? "moon.zzz.fill" : "moon.zzz",
                        action: { runAndDismiss(onSleepTimer) }
                    )
                    Color.clear.frame(maxWidth: .infinity, minHeight: 42)
                }
            }

            Rectangle()
                .fill(separatorInk)
                .frame(height: 0.75)

            // Navigation 2-column row (Artist & Album only)
            HStack(spacing: 12) {
                actionItem(title: L("Artist"), icon: "music.mic", action: { runAndDismiss(onArtist) })
                actionItem(title: L("Album"), icon: "opticaldisc", action: { runAndDismiss(onAlbum) })
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .glassSurface(cornerRadius: 30, enabled: settings.glassEnabled, interactive: false)
        .shadow(color: .black.opacity(colorScheme == .light ? 0.14 : 0.34), radius: 28, y: 12)
    }

    private func actionItem(title: String, icon: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        let color = tint ?? primaryInk
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(color)
                    .frame(width: 24, alignment: .center)

                Text(title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)

                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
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
            withAnimation(.easeOut(duration: 0.16)) {
                appeared = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                onDismiss()
                completion?()
            }
        }
    }
}

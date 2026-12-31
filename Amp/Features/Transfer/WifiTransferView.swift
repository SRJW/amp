import CoreImage.CIFilterBuiltins
import SwiftUI

struct WifiTransferView: View {
    @Environment(WifiTransferStore.self) private var transfer
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var copied = false
    @State private var showQR = false
    @State private var showHelp = false
    @State private var showDetails = false

    var body: some View {
        ZStack {
            palette.background.ignoresSafeArea()
            stageAmbientBackdrop
                .ignoresSafeArea()

            GeometryReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        Spacer(minLength: Spacing.md)
                        stageContent
                            .frame(maxWidth: 460)
                        Spacer(minLength: Spacing.xl)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: max(proxy.size.height - AppNavigationMetrics.reservedHeight, 0))
                    .padding(.horizontal, Spacing.gutter)
                    .padding(.bottom, AppNavigationMetrics.reservedHeight)
                }
            }
        }
        .navigationTitle(L("Wi-Fi Transfer"))
        .modifier(ToolPageAppearance())
        .toolbar {
            if case .running = transfer.state {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !transfer.items.isEmpty {
                        Button {
                            showDetails = true
                        } label: {
                            Image(systemName: "checklist")
                        }
                        .accessibilityLabel(L("Transfer summary"))
                    }
                    Button {
                        transfer.stop(.user)
                    } label: {
                        Image(systemName: "stop.circle")
                    }
                    .accessibilityLabel(L("Stop transfer"))
                }
            }
        }
        .onAppear {
            if case .stopped(let reason) = transfer.state, reason != .user {
                transfer.start()
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.86), value: transfer.state)
        .animation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.86), value: transfer.stage)
        .sheet(isPresented: $showQR) { qrSheet }
        .sheet(isPresented: $showHelp) { helpSheet }
        .sheet(isPresented: $showDetails) { summarySheet }
    }

    // MARK: - Ambient Backdrop

    @ViewBuilder
    private var stageAmbientBackdrop: some View {
        switch transfer.state {
        case .running:
            switch transfer.stage {
            case .receiving(_, _, _, _, let coverURL):
                ambientCoverGlow(coverURL: coverURL, heightFactor: 0.56, intensity: 0.34)
            case .completed(_, _, let coverURLs, _, _):
                ambientCoverGlow(coverURL: coverURLs.first, heightFactor: 0.62, intensity: 0.42)
            case .waitingForComputer, .computerConnected:
                RadialGradient(
                    colors: [palette.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), .clear],
                    center: .top,
                    startRadius: 20,
                    endRadius: 420
                )
            }
        case .starting, .stopped:
            RadialGradient(
                colors: [palette.primary.opacity(colorScheme == .dark ? 0.07 : 0.04), .clear],
                center: .top,
                startRadius: 20,
                endRadius: 380
            )
        }
    }

    private func ambientCoverGlow(coverURL: URL?, heightFactor: CGFloat, intensity: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                if let coverURL {
                    SongArtworkView(url: coverURL, maxPixels: 320, placeholder: "music.note")
                        .frame(width: proxy.size.width, height: proxy.size.height * heightFactor)
                        .blur(radius: 64)
                        .scaleEffect(1.18)
                        .opacity(intensity)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .white, location: 0),
                                    .init(color: .white.opacity(0.65), location: 0.55),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                } else {
                    RadialGradient(
                        colors: [palette.primary.opacity(0.16), .clear],
                        center: .top,
                        startRadius: 10,
                        endRadius: 380
                    )
                }
            }
        }
    }

    // MARK: - Stage Router

    @ViewBuilder
    private var stageContent: some View {
        switch transfer.state {
        case .stopped(let reason):
            stoppedView(reason: reason)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))

        case .starting:
            startingView
                .transition(.opacity.combined(with: .scale(scale: 0.97)))

        case .running(let address, let pairingUrl, let pairingCode):
            switch transfer.stage {
            case .waitingForComputer:
                waitingStageView(address: address, pairingCode: pairingCode)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96)), removal: .opacity))

            case .computerConnected(let paired):
                connectedStageView(address: address, pairingUrl: pairingUrl, pairingCode: pairingCode, paired: paired)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96)), removal: .opacity))

            case .receiving(let receivedCount, let totalCount, let progress, let currentName, let coverURL):
                receivingStageView(
                    receivedCount: receivedCount,
                    totalCount: totalCount,
                    progress: progress,
                    currentName: currentName,
                    coverURL: coverURL
                )
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96)), removal: .opacity))

            case .completed(let savedCount, let duplicateCount, let coverURLs, let highlightTitle, let highlightSubtitle):
                completedStageView(
                    savedCount: savedCount,
                    duplicateCount: duplicateCount,
                    coverURLs: coverURLs,
                    highlightTitle: highlightTitle,
                    highlightSubtitle: highlightSubtitle
                )
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.95)), removal: .opacity))
            }
        }
    }

    // MARK: - Stage Views

    private var startingView: some View {
        VStack(spacing: Spacing.xl) {
            LaptopTransferMockup(
                mode: .waiting(address: "amp.local"),
                reduceMotion: reduceMotion
            )

            VStack(spacing: Spacing.sm) {
                Text(L("Starting Wi-Fi Transfer..."))
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.onSurface)
                Text(L("Preparing a local address for your computer."))
                    .font(.subheadline)
                    .foregroundStyle(palette.onSurfaceVariant)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: Spacing.sm) {
                ProgressView()
                    .controlSize(.small)
                    .tint(palette.onSurfaceVariant)
                Text(L("Starting server..."))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.onSurfaceVariant)
            }
            .padding(.top, Spacing.sm)
        }
    }

    private func stoppedView(reason: StopReason?) -> some View {
        VStack(spacing: Spacing.xl) {
            ZStack {
                Circle()
                    .fill(palette.surface)
                    .frame(width: 96, height: 96)
                    .overlay(Circle().strokeBorder(palette.outline.opacity(0.22), lineWidth: 1))
                Image(systemName: stoppedIcon(reason))
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(palette.primary)
            }

            VStack(spacing: Spacing.sm) {
                Text(stoppedTitle(reason))
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.onSurface)
                    .multilineTextAlignment(.center)

                Text(stoppedMessage(reason))
                    .font(.subheadline)
                    .foregroundStyle(palette.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: Spacing.md) {
                Button {
                    transfer.start()
                } label: {
                    Label(L("Start Wi-Fi Transfer"), systemImage: "wifi")
                        .font(.headline)
                        .foregroundStyle(palette.onFilledButton)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(palette.filledButton, in: Capsule())
                }
                .pressable()

                Button {
                    showHelp = true
                } label: {
                    Text(L("Page Not Opening?"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.onSurfaceVariant)
                }
            }
            .padding(.top, Spacing.xs)
        }
    }

    private func waitingStageView(address: String, pairingCode: String) -> some View {
        let displayHost = address.replacingOccurrences(of: "http://", with: "")
        return VStack(spacing: Spacing.xl) {
            LaptopTransferMockup(
                mode: .waiting(address: displayHost),
                reduceMotion: reduceMotion
            )

            VStack(spacing: Spacing.sm) {
                Text(displayHost)
                    .font(.system(size: 31, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(palette.onSurface)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .textSelection(.enabled)

                Text(L("Type the address into a browser on a Mac or PC on the same Wi-Fi."))
                    .font(.subheadline)
                    .foregroundStyle(palette.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.sm)
            }

            GlassGroup(spacing: Spacing.sm, enabled: settings.glassEnabled) {
                HStack(spacing: Spacing.sm) {
                    Button {
                        copyAddress(address)
                    } label: {
                        Label(copied ? L("Copied") : L("Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.onSurface)
                            .padding(.horizontal, Spacing.lg)
                            .padding(.vertical, 11)
                            .glassCapsule(enabled: settings.glassEnabled, interactive: true)
                    }
                    .pressable()

                    if let url = URL(string: address) {
                        ShareLink(item: url) {
                            Label(L("Share"), systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.onSurface)
                                .padding(.horizontal, Spacing.lg)
                                .padding(.vertical, 11)
                                .glassCapsule(enabled: settings.glassEnabled, interactive: true)
                        }
                        .pressable()
                    }
                }
            }

            HStack(spacing: Spacing.sm) {
                HStack(spacing: 6) {
                    Text(L("Code"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.onSurfaceVariant)
                    Text(pairingCode)
                        .font(.system(.subheadline, design: .monospaced).weight(.bold))
                        .foregroundStyle(palette.onSurface)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(palette.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.outline.opacity(0.22), lineWidth: 1))

                Button {
                    showQR = true
                } label: {
                    Label(L("QR Code"), systemImage: "qrcode")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.onSurface)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(palette.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.outline.opacity(0.22), lineWidth: 1))
                }
                .pressable()
            }

            VStack(spacing: Spacing.md) {
                HStack(spacing: Spacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(palette.onSurfaceVariant)
                    Text(L("Waiting for your computer..."))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.onSurfaceVariant)
                }

                Button {
                    showHelp = true
                } label: {
                    Text(L("Page Not Opening?"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.primary)
                }
            }
            .padding(.top, Spacing.xs)
        }
    }

    private func connectedStageView(
        address: String,
        pairingUrl: String,
        pairingCode: String,
        paired: Bool
    ) -> some View {
        let displayHost = address.replacingOccurrences(of: "http://", with: "")
        return VStack(spacing: Spacing.xl) {
            LaptopTransferMockup(
                mode: .connected(address: displayHost, paired: paired),
                reduceMotion: reduceMotion
            )

            VStack(spacing: Spacing.sm) {
                Text(L("Your computer is connected"))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.onSurface)
                    .multilineTextAlignment(.center)

                if paired {
                    Text(L("Drag songs or album folders onto the page. They bring their cover art and lyrics."))
                        .font(.subheadline)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Spacing.sm)
                } else {
                    Text(L("Enter this pairing code on your computer to start uploading."))
                        .font(.subheadline)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !paired {
                VStack(spacing: Spacing.xs) {
                    Text(L("Pairing code"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.onSurfaceVariant)
                        .textCase(.uppercase)
                    Text(pairingCode)
                        .font(.system(size: 32, weight: .bold, design: .monospaced))
                        .tracking(4)
                        .foregroundStyle(palette.onSurface)
                        .padding(.horizontal, Spacing.xl)
                        .padding(.vertical, Spacing.md)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.large, style: .continuous)
                                .strokeBorder(palette.primary.opacity(0.35), lineWidth: 1)
                        )
                }
            }

            VStack(spacing: Spacing.md) {
                HStack(spacing: Spacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(palette.primary)
                    Text(paired ? L("Waiting for the first song...") : L("Waiting to pair..."))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.onSurfaceVariant)
                }

                if !paired, !pairingUrl.isEmpty {
                    Button {
                        showQR = true
                    } label: {
                        Label(L("Scan QR Code Instead"), systemImage: "qrcode")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.primary)
                    }
                }
            }
            .padding(.top, Spacing.xs)
        }
    }

    private func receivingStageView(
        receivedCount: Int,
        totalCount: Int,
        progress: Double,
        currentName: String?,
        coverURL: URL?
    ) -> some View {
        let clampedProgress = min(max(progress, 0.04), 1.0)
        return VStack(spacing: Spacing.xl) {
            ZStack {
                if let coverURL {
                    SongArtworkView(url: coverURL, maxPixels: 640, placeholder: "music.note")
                        .frame(width: 172, height: 172)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.18), radius: 22, y: 12)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                } else {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(palette.surface)
                        .frame(width: 172, height: 172)
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(palette.outline.opacity(0.24), lineWidth: 1)
                        )
                        .overlay {
                            VStack(spacing: Spacing.sm) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 46, weight: .semibold))
                                    .foregroundStyle(palette.primary)
                                Image("AmpLogo")
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 24, height: 24)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .opacity(0.85)
                            }
                        }
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 18, y: 10)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.84), value: coverURL)

            VStack(spacing: Spacing.sm) {
                Text(L("Receiving your music"))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.onSurface)
                    .multilineTextAlignment(.center)

                Text(receivingCountText(received: receivedCount, total: totalCount))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(palette.onSurface)
                    .contentTransition(.numericText())
            }

            VStack(spacing: Spacing.md) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(palette.surfaceVariant.opacity(0.75))
                        Capsule()
                            .fill(palette.filledButton)
                            .frame(width: max(geo.size.width * clampedProgress, 12))
                            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: clampedProgress)
                    }
                }
                .frame(height: 10)
                .frame(maxWidth: 280)

                if let currentName, !currentName.isEmpty {
                    Text(currentName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.onSurface)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, 6)
                        .background(palette.surface.opacity(0.85), in: Capsule())
                }

                Text(L("Keep this screen open until everything has arrived."))
                    .font(.subheadline)
                    .foregroundStyle(palette.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .padding(.top, Spacing.xs)
            }
        }
    }

    private func completedStageView(
        savedCount: Int,
        duplicateCount: Int,
        coverURLs: [URL],
        highlightTitle: String?,
        highlightSubtitle: String?
    ) -> some View {
        VStack(spacing: Spacing.xl) {
            completedArtworkHero(coverURLs: coverURLs)

            VStack(spacing: Spacing.sm) {
                Text(L("Your music is here"))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.onSurface)
                    .multilineTextAlignment(.center)

                Text(completedSummaryText(savedCount: savedCount, duplicateCount: duplicateCount))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.onSurfaceVariant)
                    .multilineTextAlignment(.center)

                if let highlightTitle, !highlightTitle.isEmpty {
                    VStack(spacing: 2) {
                        Text(highlightTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.onSurface)
                            .lineLimit(1)
                        if let highlightSubtitle, !highlightSubtitle.isEmpty {
                            Text(highlightSubtitle)
                                .font(.caption)
                                .foregroundStyle(palette.onSurfaceVariant)
                                .lineLimit(1)
                        }
                    }
                    .padding(.top, Spacing.xs)
                }
            }

            VStack(spacing: Spacing.md) {
                Button {
                    router.activate(.home)
                } label: {
                    Text(L("Take Me to Home"))
                        .font(.headline)
                        .foregroundStyle(palette.onFilledButton)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(palette.filledButton, in: Capsule())
                }
                .pressable()

                Button {
                    transfer.resetForMoreMusic()
                } label: {
                    Text(L("Add More Music"))
                        .font(.headline)
                        .foregroundStyle(palette.onSurface)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .glassCapsule(enabled: settings.glassEnabled, interactive: true)
                }
                .pressable()
            }
            .padding(.horizontal, Spacing.sm)
            .padding(.top, Spacing.xs)
        }
    }

    @ViewBuilder
    private func completedArtworkHero(coverURLs: [URL]) -> some View {
        let size: CGFloat = 208
        let corner: CGFloat = 28
        if coverURLs.count >= 4 {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                ForEach(0..<4, id: \.self) { index in
                    SongArtworkView(url: coverURLs[index], maxPixels: 320, placeholder: "music.note")
                        .frame(width: (size - 4) / 2, height: (size - 4) / 2)
                        .clipped()
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.2), radius: 26, y: 14)
        } else if let first = coverURLs.first {
            SongArtworkView(url: first, maxPixels: 640, placeholder: "music.note")
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.2), radius: 26, y: 14)
        } else {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(palette.surface)
                .frame(width: size, height: size)
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(palette.outline.opacity(0.24), lineWidth: 1)
                )
                .overlay {
                    VStack(spacing: Spacing.md) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 56, weight: .semibold))
                            .foregroundStyle(palette.primary)
                        Image("AmpLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.14), radius: 22, y: 12)
        }
    }

    // MARK: - Sheets

    private var qrSheet: some View {
        NavigationStack {
            VStack(spacing: Spacing.lg) {
                if case .running(let address, let pairingUrl, let pairingCode) = transfer.state {
                    if let qr = QRCode.image(pairingUrl) {
                        Image(uiImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 220, height: 220)
                            .padding(Spacing.md)
                            .background(.white, in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
                    }

                    VStack(spacing: Spacing.xs) {
                        Text(address.replacingOccurrences(of: "http://", with: ""))
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(palette.onSurface)
                        Text("\(L("Pairing code")): \(pairingCode)")
                            .font(.system(.title3, design: .monospaced).weight(.bold))
                            .foregroundStyle(palette.primary)
                    }

                    Text(L("Scan with another device on the same Wi-Fi to open amp and pair automatically."))
                        .font(.subheadline)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(Spacing.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(L("QR Code"))
            .modifier(ToolPageAppearance())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { showQR = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var helpSheet: some View {
        NavigationStack {
            List {
                Section {
                    Label(L("Make sure your Mac or PC is on the exact same Wi-Fi network as this iPhone."), systemImage: "wifi")
                        .toolSectionAppearance()
                    Label(L("Type http:// at the start if your browser searches the web instead of opening the page."), systemImage: "globe")
                        .toolSectionAppearance()
                    Label(L("Temporarily pause any VPN or iCloud Private Relay if the local address cannot be reached."), systemImage: "shield.slash")
                        .toolSectionAppearance()
                    Label(L("Keep amp open on screen while transferring albums for the fastest speed."), systemImage: "bolt.fill")
                        .toolSectionAppearance()
                }
            }
            .navigationTitle(L("Page Not Opening?"))
            .modifier(ToolPageAppearance())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { showHelp = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var summarySheet: some View {
        NavigationStack {
            let counts = transfer.counts
            List {
                Section {
                    LabeledContent(L("Songs added")) {
                        Text("\(counts.saved)")
                            .monospacedDigit()
                            .foregroundStyle(palette.onSurface)
                    }
                    .toolSectionAppearance()

                    LabeledContent(L("Duplicates skipped")) {
                        Text("\(counts.duplicates)")
                            .monospacedDigit()
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                    .toolSectionAppearance()

                    if counts.failed > 0 {
                        LabeledContent(L("Failed")) {
                            Text("\(counts.failed)")
                                .monospacedDigit()
                                .foregroundStyle(.red)
                        }
                        .toolSectionAppearance()
                    }
                }
            }
            .navigationTitle(L("Transfer summary"))
            .modifier(ToolPageAppearance())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { showDetails = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Helpers

    private func copyAddress(_ address: String) {
        UIPasteboard.general.string = address
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
            copied = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                copied = false
            }
        }
    }

    private func receivingCountText(received: Int, total: Int) -> String {
        if total > 0 {
            let noun = total == 1 ? L("song") : L("songs")
            return "\(received) \(L("of")) \(total) \(noun)"
        }
        let noun = received == 1 ? L("song") : L("songs")
        return "\(received) \(noun)"
    }

    private func completedSummaryText(savedCount: Int, duplicateCount: Int) -> String {
        if savedCount > 0 {
            let noun = savedCount == 1 ? L("song") : L("songs")
            let base = "\(savedCount) \(noun) \(L("added to Home and Library"))"
            if duplicateCount > 0 {
                let dupNoun = duplicateCount == 1 ? L("duplicate skipped") : L("duplicates skipped")
                return "\(base) · \(duplicateCount) \(dupNoun)"
            }
            return base
        }
        if duplicateCount > 0 {
            let dupNoun = duplicateCount == 1 ? L("duplicate skipped") : L("duplicates skipped")
            return "\(duplicateCount) \(dupNoun)"
        }
        return L("Transfer finished")
    }

    private func stoppedIcon(_ reason: StopReason?) -> String {
        switch reason {
        case .noWifi, .wifiLost: "wifi.slash"
        case .failedToStart: "exclamationmark.triangle"
        case .backgrounded, .idleTimeout, .sessionExpired, .user, .none: "wifi"
        }
    }

    private func stoppedTitle(_ reason: StopReason?) -> String {
        switch reason {
        case .noWifi: L("Connect to Wi-Fi")
        case .wifiLost: L("Wi-Fi disconnected")
        case .failedToStart: L("Could not start transfer")
        case .backgrounded: L("Transfer paused")
        case .idleTimeout, .sessionExpired: L("Session ended")
        case .user, .none: L("Wi-Fi Transfer")
        }
    }

    private func stoppedMessage(_ reason: StopReason?) -> String {
        switch reason {
        case .noWifi: L("Connect your iPhone and computer to the same Wi-Fi network to send music wirelessly.")
        case .wifiLost: L("The Wi-Fi connection dropped. Reconnect and start again to resume sending music.")
        case .failedToStart(let detail): detail
        case .idleTimeout: L("No computer connected within the idle window.")
        case .sessionExpired: L("This transfer session reached its limit.")
        case .backgrounded: L("Transfer paused when leaving amp.")
        case .user, .none: L("Send songs and album folders directly from any Mac or PC browser.")
        }
    }
}

// MARK: - Animated Laptop Browser Mockup

private struct LaptopTransferMockup: View {
    enum Mode: Equatable {
        case waiting(address: String)
        case connected(address: String, paired: Bool)
    }

    let mode: Mode
    let reduceMotion: Bool

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var pulse = false
    @State private var dropPhase = false

    private var addressText: String {
        switch mode {
        case .waiting(let address), .connected(let address, _):
            return address
        }
    }

    private var isConnectedMode: Bool {
        if case .connected = mode { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            // Lid / Screen Frame
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(colorScheme == .dark ? Color(white: 0.12) : Color(white: 0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(palette.outline.opacity(0.38), lineWidth: 1.5)
                    )

                // Inner browser viewport
                VStack(spacing: 0) {
                    // Camera notch dot
                    Capsule()
                        .fill(Color.black)
                        .frame(width: 24, height: 5)
                        .padding(.top, 4)

                    // Browser chrome bar
                    HStack(spacing: 5) {
                        HStack(spacing: 3) {
                            Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 4.5, height: 4.5)
                            Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 4.5, height: 4.5)
                            Circle().fill(Color(red: 0.15, green: 0.79, blue: 0.25)).frame(width: 4.5, height: 4.5)
                        }
                        Spacer(minLength: 4)
                        Text(addressText)
                            .font(.system(size: 7, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.surface.opacity(0.95))

                    // Browser page canvas
                    ZStack {
                        palette.background.opacity(0.96)

                        HStack(spacing: 10) {
                            // Left column: amp browser identity
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 5) {
                                    Image("AmpLogo")
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 14, height: 14)
                                        .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                                    Text("amp")
                                        .font(.system(size: 9, weight: .bold, design: .rounded))
                                        .foregroundStyle(palette.onSurface)
                                }
                                Text(L("Add to Library"))
                                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(palette.onSurface)
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(palette.onSurfaceVariant.opacity(0.28))
                                    .frame(width: 58, height: 4)
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(palette.onSurfaceVariant.opacity(0.18))
                                    .frame(width: 42, height: 4)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            // Right column: interactive drop zone
                            dropZonePreview
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(5)
            }
            .frame(width: 244, height: 148)
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.16), radius: 18, y: 10)

            // Laptop metallic base lip
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [Color(white: 0.34), Color(white: 0.22)]
                                : [Color(white: 0.84), Color(white: 0.72)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 282, height: 9)
                Capsule()
                    .fill(Color.black.opacity(0.24))
                    .frame(width: 40, height: 2.5)
                    .offset(y: -2)
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                pulse = true
            }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                dropPhase = true
            }
        }
    }

    private var dropZonePreview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.primary.opacity(isConnectedMode ? (dropPhase ? 0.16 : 0.08) : (pulse ? 0.09 : 0.04)))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isConnectedMode ? palette.primary : palette.outline.opacity(pulse ? 0.65 : 0.35),
                            style: StrokeStyle(lineWidth: isConnectedMode ? 1.5 : 1.2, dash: [4, 3])
                        )
                )

            if isConnectedMode {
                // Animated colorful music folder + cursor hovering into the drop zone
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [palette.primary, palette.primary.opacity(0.75)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 34, height: 26)
                        .overlay(
                            Image(systemName: "music.note")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(palette.onPrimary)
                        )
                        .shadow(color: palette.primary.opacity(0.32), radius: 6, y: 3)

                    Image(systemName: "cursorarrow")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.onSurface)
                        .offset(x: 15, y: 13)
                }
                .scaleEffect(dropPhase ? 0.94 : 1.04)
                .offset(x: dropPhase ? 0 : 12, y: dropPhase ? 1 : -10)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(palette.primary.opacity(pulse ? 1.0 : 0.68))
                        .scaleEffect(pulse ? 1.06 : 0.96)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(palette.onSurfaceVariant.opacity(0.3))
                        .frame(width: 42, height: 3)
                }
            }
        }
        .frame(width: 98, height: 84)
    }
}

enum QRCode {
    private static let context = CIContext()

    static func image(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

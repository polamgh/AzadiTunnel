import SwiftUI

/// Pure decision policy for showing the optional donation prompt before connecting.
enum OutsideIranDonationPolicy {
    /// Returns true only when we have a confirmed non-Iranian 2-letter ISO country code
    /// AND the user is not already an active supporter. Unknown/empty country codes never prompt
    /// so users inside Iran whose geo lookup timed out are never interrupted.
    static func shouldPrompt(
        originCountryCode: String?,
        purchaseState: SupportPurchaseState,
        isUITestMode: Bool = false
    ) -> Bool {
        guard !isUITestMode else { return false }
        if purchaseState == .purchased || purchaseState == .subscribed {
            return false
        }
        let code = (originCountryCode ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard code.count == 2, code.allSatisfy(\.isLetter) else { return false }
        return code != "IR"
    }
}

/// Sleek, branded non-blocking sheet shown to users connecting from outside Iran inviting them
/// to optionally donate to keep AzadiTunnel free for Iranians, while always allowing immediate connect.
struct OutsideIranDonationSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var lang = AppLanguageController.shared

    @State private var showSupportPage = false
    @State private var appeared = false
    @State private var haloRotation: Double = 0

    let onContinueConnect: () -> Void
    let onDismissOnly: () -> Void

    var body: some View {
        Group {
            if showSupportPage {
                NavigationView {
                    SupportAzadiTunnelView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(L10n.t(.cancel)) {
                                    onDismissOnly()
                                }
                            }
                            ToolbarItem(placement: .confirmationAction) {
                                Button(L10n.t(.outsideIranDonateContinueButton)) {
                                    SharedLogger.shared.logRaw("OUTSIDE_IRAN_DONATE_CONNECT_AFTER_SUPPORT")
                                    onContinueConnect()
                                }
                                .font(.body.weight(.semibold))
                                .foregroundStyle(AppTheme.iranGreen)
                            }
                        }
                }
                .navigationViewStyle(StackNavigationViewStyle())
                .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                heroSheet
                    .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.88), value: showSupportPage)
        .id(lang.revision)
        .onAppear {
            SharedLogger.shared.logRaw("OUTSIDE_IRAN_DONATE_PRESENTED")
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
                    appeared = true
                }
                withAnimation(.linear(duration: 18).repeatForever(autoreverses: false)) {
                    haloRotation = 360
                }
            }
        }
    }

    // MARK: - Main Hero Sheet

    private var heroSheet: some View {
        ZStack(alignment: .top) {
            backdrop
                .ignoresSafeArea()

            // Subtle dotted world map behind hero matching SplashView & DashboardView
            VPNWorldMapBackground(
                originCoordinate: nil,
                destinationCoordinate: nil,
                originCountryCode: nil,
                destinationCountryCode: nil,
                isConnected: false
            )
            .frame(height: 240)
            .opacity(colorScheme == .dark ? 0.55 : 0.40)
            .offset(y: -12)
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, 18)
                    .padding(.top, 14)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 20) {
                        brandHero
                            .padding(.top, 4)

                        messageCard

                        actionButtons
                            .padding(.top, 4)
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 28)
                }
            }
        }
    }

    private var backdrop: some View {
        ZStack {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [
                        Color(red: 0.03, green: 0.05, blue: 0.09),
                        Color(red: 0.05, green: 0.08, blue: 0.14),
                        Color(red: 0.04, green: 0.06, blue: 0.11)
                    ]
                    : [
                        Color(red: 0.94, green: 0.96, blue: 0.98),
                        Color(red: 0.97, green: 0.98, blue: 0.99),
                        Color(red: 0.95, green: 0.97, blue: 0.98)
                    ],
                startPoint: .top,
                endPoint: .bottom
            )

            RadialGradient(
                colors: [
                    AppTheme.iranGreenBright.opacity(colorScheme == .dark ? 0.22 : 0.13),
                    .clear
                ],
                center: UnitPoint(x: 0.5, y: 0.22),
                startRadius: 12,
                endRadius: 320
            )

            RadialGradient(
                colors: [
                    AppTheme.iranRed.opacity(colorScheme == .dark ? 0.10 : 0.05),
                    .clear
                ],
                center: UnitPoint(x: 0.85, y: 0.78),
                startRadius: 10,
                endRadius: 260
            )
        }
    }

    private var topBar: some View {
        HStack {
            Spacer()
            Button {
                SharedLogger.shared.logRaw("OUTSIDE_IRAN_DONATE_DISMISSED")
                onDismissOnly()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(AppTheme.secondaryText(for: colorScheme))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(.ultraThinMaterial))
                    .overlay(
                        Circle()
                            .stroke(
                                colorScheme == .dark
                                    ? Color.white.opacity(0.14)
                                    : Color.black.opacity(0.08),
                                lineWidth: 1
                            )
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L10n.t(.cancel)))
            .accessibilityIdentifier("outsideIranDonateCloseButton")
        }
    }

    private var brandHero: some View {
        VStack(spacing: 10) {
            ZStack {
                // Soft emerald aura
                Circle()
                    .fill(AppTheme.iranGreenBright.opacity(colorScheme == .dark ? 0.20 : 0.14))
                    .frame(width: 132, height: 132)
                    .blur(radius: 18)

                // Tricolor Iran-flag halo ring
                Circle()
                    .stroke(
                        AngularGradient(
                            colors: [
                                AppTheme.iranGreenBright,
                                AppTheme.iranWhite,
                                AppTheme.iranRed,
                                AppTheme.iranGreenBright
                            ],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                    )
                    .frame(width: 118, height: 118)
                    .rotationEffect(.degrees(haloRotation - 90))

                AppIconImage(size: 88, shadow: true)
                    .shadow(color: AppTheme.iranGreenBright.opacity(0.35), radius: 18, y: 6)
            }
            .scaleEffect(appeared ? 1 : 0.82)
            .opacity(appeared ? 1 : 0)

            // Signature AzadiTunnel wordmark with animated PeekingLion character
            Text("AzadiTunnel")
                .font(.custom(AppFonts.wordmark, size: 42, relativeTo: .largeTitle))
                .foregroundColor(AppTheme.primaryText(for: colorScheme))
                .padding(.horizontal, 6)
                .background(alignment: .topLeading) {
                    GeometryReader { geometry in
                        PeekingLion(trackWidth: geometry.size.width, startDelay: 0.35, repeats: true, maxSpots: 3)
                            .offset(y: -PeekingLion.windowHeight + PeekingLion.hideLine + 5)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
                .padding(.top, 6)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 8)

            // Green · White · Red tricolor accent rule
            HStack(spacing: 0) {
                AppTheme.iranGreenBright
                AppTheme.iranWhite
                AppTheme.iranRed
            }
            .frame(width: 120, height: 3)
            .clipShape(Capsule())
            .environment(\.layoutDirection, .leftToRight)
            .opacity(appeared ? 1 : 0)
        }
    }

    private var messageCard: some View {
        VStack(spacing: 14) {
            Text(L10n.t(.outsideIranDonateTitle))
                .font(.title3.weight(.bold))
                .multilineTextAlignment(.center)
                .foregroundStyle(AppTheme.primaryText(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)

            Text(L10n.t(.outsideIranDonateBody))
                .font(.subheadline)
                .lineSpacing(4)
                .multilineTextAlignment(.center)
                .foregroundStyle(AppTheme.secondaryText(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.iranGreenBright)
                    .accessibilityHidden(true)
                Text(L10n.t(.outsideIranDonateFreeNote))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText(for: colorScheme).opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(AppTheme.iranGreenBright.opacity(colorScheme == .dark ? 0.14 : 0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(AppTheme.iranGreenBright.opacity(0.28), lineWidth: 1)
            )
            .padding(.top, 2)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color.white.opacity(0.20), Color.white.opacity(0.06)]
                            : [Color.white.opacity(0.90), AppTheme.iranGreen.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.08),
            radius: 20,
            y: 10
        )
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 14)
    }

    private var actionButtons: some View {
        VStack(spacing: 12) {
            Button {
                SharedLogger.shared.logRaw("OUTSIDE_IRAN_DONATE_TAPPED")
                showSupportPage = true
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "heart.fill")
                        .font(.subheadline.weight(.bold))
                    Text(L10n.t(.outsideIranDonateButton))
                        .font(.headline)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [AppTheme.iranGreenBright, AppTheme.iranGreen],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.24), lineWidth: 1)
                )
                .shadow(color: AppTheme.iranGreenBright.opacity(0.40), radius: 14, y: 6)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("outsideIranDonateButton")

            Button {
                SharedLogger.shared.logRaw("OUTSIDE_IRAN_DONATE_SKIPPED_CONNECT")
                onContinueConnect()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.iranGreenBright)
                    Text(L10n.t(.outsideIranDonateContinueButton))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText(for: colorScheme))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(
                            colorScheme == .dark
                                ? Color.white.opacity(0.14)
                                : Color.black.opacity(0.08),
                            lineWidth: 1
                        )
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("outsideIranDonateContinueButton")
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 18)
    }
}

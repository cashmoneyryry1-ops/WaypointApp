import SwiftUI

/// Floating glass side tabs: Point, Trip, Anti-Speed. Plus the disconnect banner.
extension MapSpoofView {
    var sideTabs: some View {
        VStack(spacing: 6) {
            ForEach(RouteTab.allCases) { tab in
                Button {
                    model.setRouteTab(tab)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 16, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(width: 62, height: 52)
                    .foregroundStyle(model.routeTab == tab ? Color.white : Color.primary)
                    .background {
                        if model.routeTab == tab {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color.accentColor)
                        }
                    }
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(.white.opacity(0.28), lineWidth: 0.6)
                    )
                    .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .disabled(model.driveMode != nil || model.simulationSessionID != nil || model.isCellularLaunchRunning)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(model.routeTab == tab ? [.isSelected] : [])
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.22), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
    }

    @ViewBuilder
    var guardBanner: some View {
        if let alert = model.guardAlert {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                Text(alert)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(2)
                Spacer(minLength: 0)
                if model.guardRetrying {
                    ProgressView()
                        .tint(.white)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .foregroundStyle(.white)
            .background(Color.red.opacity(0.92), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 9, y: 4)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

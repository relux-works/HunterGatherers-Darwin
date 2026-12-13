import SwiftUI

struct AppleCampBanner: View {
    var title: LocalizedStringKey = "Tundra Clans"
    var description: LocalizedStringKey?
    var tall = false
    @Environment(\.accessibilityReduceTransparency) private var solid
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 38

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            CampPanorama()
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(CampStyle.heading(tall ? titleSize * 1.2 : titleSize))
                    .accessibilityAddTraits(.isHeader)
                if let description { Text(description).font(.body).fixedSize(horizontal: false, vertical: true) }
            }
            .foregroundStyle(CampStyle.paper)
            .padding(tall ? 24 : 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if solid {
                    CampStyle.night
                } else {
                    LinearGradient(colors: [.clear, CampStyle.night.opacity(0.94)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .frame(minHeight: tall ? 360 : 156)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(CampStyle.line) }
    }
}

struct TablePanel<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14, content: content)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(CampStyle.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(CampStyle.line) }
    }
}

struct TableField<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(CampStyle.muted)
                .accessibilityHidden(true)
            content().textFieldStyle(.plain)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(CampStyle.night, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(CampStyle.line).allowsHitTesting(false) }
        }
    }
}

import SwiftUI

struct AppleCampBanner: View {
    let message: String
    let tall: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CampPanorama()
                .aspectRatio(tall ? 1.65 : 3.0, contentMode: .fit)
            Text(verbatim: message)
                .font(.subheadline).foregroundStyle(CampStyle.paper)
                .fixedSize(horizontal: false, vertical: true)
                .padding(tall ? 18 : 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CampStyle.surface, in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(CampStyle.line) }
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

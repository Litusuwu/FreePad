import SwiftUI

/// Resultados de búsqueda en páginas. El resaltado de vidrio se desliza hasta la selección.
struct SearchResultsView: View {
    let model: LaunchpadModel

    var body: some View {
        let m = model.metrics
        let cap = max(m.capacity, 1)
        let results = model.results
        let pages = max(1, Int(ceil(Double(results.count) / Double(cap))))

        if results.isEmpty {
            Text("Sin resultados")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: m.size.width, height: m.size.height)
                .allowsHitTesting(false)
        } else {
            let sel = min(model.selection, results.count - 1)
            let selCenter = m.center(page: sel / cap, slot: sel % cap)
            ZStack(alignment: .topLeading) {
                Color.clear
                    .frame(width: m.size.width * CGFloat(pages), height: m.size.height)
                    .allowsHitTesting(false)

                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.clear)
                    .frame(width: m.iconSize + 30, height: m.iconSize + 46)
                    .glassEffect(model.settings.glass.tint(.white.opacity(0.12)), in: .rect(cornerRadius: 24, style: .continuous))
                    .position(selCenter)
                    .animation(.spring(response: 0.28, dampingFraction: 0.82), value: sel)
                    .allowsHitTesting(false)

                ForEach(Array(results.enumerated()), id: \.element.id) { i, app in
                    AppIconTile(name: app.name, icon: model.icons[app.id], iconSize: m.iconSize, labelWidth: m.labelWidth)
                        .contentShape(Rectangle())
                        .onTapGesture { model.launch(app) }
                        .position(m.center(page: i / cap, slot: i % cap))
                }
            }
            .modifier(PagerOffset(pager: model.resultsPager, width: m.size.width))
            .frame(width: m.size.width, height: m.size.height, alignment: .topLeading)
        }
    }
}

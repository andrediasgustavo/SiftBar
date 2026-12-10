import SwiftUI

struct IgnoredItemsView: View {
    let items: [IgnoredItem]
    let onRestore: (String) -> Void
    let onRestoreAll: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            Divider()

            if items.isEmpty {
                emptyState
            } else {
                itemList
                Divider()
                footer
            }
        }
        .frame(width: 480, height: 320)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Ignored Items")
                    .font(.title3.weight(.semibold))

                Text("Ignored items stay hidden from counts and alerts until you restore them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button("Done", action: onClose)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("ignored.done")
        }
        .padding(16)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "eye.slash")
                .font(.system(size: 26))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("No ignored items")
                .font(.callout.weight(.medium))

            Text("Items you choose to ignore from any list will appear here.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
        .padding(16)
    }

    private var itemList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(items) { item in
                    IgnoredItemRow(item: item, onRestore: { onRestore(item.key) })
                }
            }
            .padding(16)
        }
    }

    private var footer: some View {
        HStack {
            Text("\(items.count) \(items.count == 1 ? "item" : "items") ignored")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button("Restore All", action: onRestoreAll)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("ignored.restore-all")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct IgnoredItemRow: View {
    let item: IgnoredItem
    let onRestore: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)

                    Text(categoryLabel)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }

                Text("Ignored \(item.ignoredAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button("Restore", action: onRestore)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("ignored.restore.\(item.title)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        )
    }

    private var categoryLabel: String {
        ItemCategory(rawValue: item.category)?.title ?? item.category.capitalized
    }
}

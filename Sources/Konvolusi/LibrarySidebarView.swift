import SwiftUI

/// Searchable, filterable impulse response library rendered in the native
/// macOS sidebar with Favorites, categories, duration badges, and context menus.
struct LibrarySidebarView: View {
    @Bindable var model: AppModel
    @Binding var searchText: String
    @Binding var activeFilter: LibraryFilter

    private var hasCustomItems: Bool {
        model.items.contains { !$0.isBuiltIn }
    }

    private var availableFilters: [LibraryFilter] {
        LibraryFilter.allCases.filter { filter in
            if filter == .custom { return hasCustomItems }
            return true
        }
    }

    private var matchingItems: [ImpulseResponseItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.items.filter { item in
            let matchesFilter: Bool
            switch activeFilter {
            case .all:
                matchesFilter = true
            case .favorites:
                matchesFilter = model.isFavorite(item)
            case .spaces:
                matchesFilter = item.category == .spaces
            case .character:
                matchesFilter = item.category == .character
            case .utility:
                matchesFilter = item.category == .utility
            case .custom:
                matchesFilter = item.category == .custom
            }
            guard matchesFilter else { return false }
            if query.isEmpty { return true }
            return item.name.localizedCaseInsensitiveContains(query)
                || (item.summary?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var pinnedFavorites: [ImpulseResponseItem] {
        guard activeFilter == .all && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        return model.favoriteItems
    }

    private var groupedCategories: [(category: IRCategory, items: [ImpulseResponseItem])] {
        let pinnedIDs = Set(pinnedFavorites.map(\.id))
        let order: [IRCategory] = [.custom, .spaces, .character, .utility]
        return order.compactMap { category in
            let matches = matchingItems.filter { $0.category == category && !pinnedIDs.contains($0.id) }
            return matches.isEmpty ? nil : (category, matches)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterStrip
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 6)

            if model.isPreparingLibrary {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Preparing built-in spaces…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if matchingItems.isEmpty {
                emptyState
            } else {
                List(selection: $model.selectedURL) {
                    if !pinnedFavorites.isEmpty {
                        Section("Favorites") {
                            ForEach(pinnedFavorites) { item in
                                LibraryRow(
                                    item: item,
                                    isFavorite: true,
                                    canRemove: model.canRemove(item),
                                    onToggleFavorite: { model.toggleFavorite(item) },
                                    onReveal: { model.revealInFinder(item) },
                                    onRemove: { model.removeImpulseResponse(item) }
                                )
                                .tag(Optional(item.url))
                            }
                        }
                    }

                    if activeFilter == .all {
                        ForEach(groupedCategories, id: \.category) { group in
                            Section(group.category.rawValue) {
                                ForEach(group.items) { item in
                                    LibraryRow(
                                        item: item,
                                        isFavorite: model.isFavorite(item),
                                        canRemove: model.canRemove(item),
                                        onToggleFavorite: { model.toggleFavorite(item) },
                                        onReveal: { model.revealInFinder(item) },
                                        onRemove: { model.removeImpulseResponse(item) }
                                    )
                                    .tag(Optional(item.url))
                                }
                            }
                        }
                    } else {
                        ForEach(matchingItems) { item in
                            LibraryRow(
                                item: item,
                                isFavorite: model.isFavorite(item),
                                canRemove: model.canRemove(item),
                                onToggleFavorite: { model.toggleFavorite(item) },
                                onReveal: { model.revealInFinder(item) },
                                onRemove: { model.removeImpulseResponse(item) }
                            )
                            .tag(Optional(item.url))
                        }
                    }
                }
                .listStyle(.sidebar)
                .onDeleteCommand {
                    if model.canRemoveSelected {
                        model.removeSelectedImpulseResponse()
                    }
                }
                .accessibilityLabel("Impulse response library")
            }

            Divider()

            sidebarFooter
        }
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(availableFilters) { filter in
                    let isSelected = activeFilter == filter
                    Button {
                        activeFilter = filter
                    } label: {
                        Text(filter.shortLabel)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(
                activeFilter == .favorites ? "No Favorites" : "No Matching Responses",
                systemImage: activeFilter == .favorites ? "star" : "waveform.slash"
            )
        } description: {
            if activeFilter == .favorites {
                Text("Star any impulse response to pin it here and in the menu bar.")
            } else {
                Text("Try another search term or drop .irs / WAV files here to import.")
            }
        } actions: {
            if activeFilter != .all || !searchText.isEmpty {
                Button("Show All") {
                    activeFilter = .all
                    searchText = ""
                }
            } else {
                Button("Add IR…", action: model.addImpulseResponseFiles)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sidebarFooter: some View {
        HStack(spacing: 8) {
            Text("\(model.items.count) responses")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                model.addImpulseResponseFiles()
            } label: {
                Image(systemName: "plus")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .help("Add impulse response files… (⌘I)")
            .accessibilityLabel("Add impulse response files")

            Button {
                model.refreshLibrary()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .help("Refresh library folder (⌘R)")
            .accessibilityLabel("Refresh library")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}

private struct LibraryRow: View {
    let item: ImpulseResponseItem
    let isFavorite: Bool
    let canRemove: Bool
    let onToggleFavorite: () -> Void
    let onReveal: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Text(item.name)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if isHovered || isFavorite {
                Button(action: onToggleFavorite) {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.system(size: 11))
                        .foregroundStyle(isFavorite ? KonvolusiTheme.impulsePrimary : .secondary)
                }
                .buttonStyle(.plain)
                .help(isFavorite ? "Remove from Favorites" : "Add to Favorites")
                .accessibilityLabel(isFavorite ? "Unfavorite \(item.name)" : "Favorite \(item.name)")
            }

            if !item.formattedDuration.isEmpty {
                Text(item.formattedDuration)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 34, alignment: .trailing)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(isFavorite ? "Remove from Favorites" : "Add to Favorites",
                   systemImage: isFavorite ? "star.slash" : "star",
                   action: onToggleFavorite)
            Button("Reveal in Finder", systemImage: "folder", action: onReveal)
            if canRemove {
                Divider()
                Button("Remove from Library", systemImage: "trash", role: .destructive, action: onRemove)
            }
        }
    }
}

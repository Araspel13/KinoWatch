import SwiftUI

struct ExpandableSearchOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var router: AppRouter

    @State private var query: String = ""
    @State private var results: [KinoItem] = []
    @State private var isLoading = false
    @State private var hasSearched = false
    @State private var debounceTask: Task<Void, Never>?
    @FocusState private var isFieldFocused: Bool

    private let columns = [GridItem(.adaptive(minimum: 106), spacing: 12)]
    private let quickTags: [(label: String, icon: String, query: String)] = [
        ("4K", "4k.tv", "4K"),
        ("Новинки", "sparkles", "2026"),
        ("Сериалы", "tv", "сериал"),
        ("Аниме", "wand.and.stars", "аниме")
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Expanded Liquid Glass search bar
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(settings.effectiveAccent(for: colorScheme))

                        TextField("Фильм, сериал, актёр…", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .focused($isFieldFocused)
                            .onSubmit {
                                debounceTask?.cancel()
                                Task { await runSearch(query, saveHistory: true) }
                            }

                        if !query.isEmpty {
                            Button {
                                Haptics.light()
                                query = ""
                                results = []
                                hasSearched = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(AppTheme.glassStroke(colorScheme), lineWidth: 1)
                    )
                    .shadow(color: AppTheme.subtleShadow(colorScheme), radius: 8, y: 3)

                    Button("Отмена") {
                        close()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(settings.effectiveAccent(for: colorScheme))
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 12)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            // Quick discovery chips
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Быстрый поиск")
                                    .font(.kwDisplay(14, weight: .semibold, style: settings.fontStyle))
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 16)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(quickTags, id: \.label) { tag in
                                            Button {
                                                Haptics.selection()
                                                query = tag.query
                                                Task { await runSearch(tag.query, saveHistory: true) }
                                            } label: {
                                                Label(tag.label, systemImage: tag.icon)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundColor(.primary)
                                                    .padding(.horizontal, 13)
                                                    .padding(.vertical, 8)
                                                    .liquidGlass(cornerRadius: 99)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                }
                            }

                            if !settings.recentSearches.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text("Недавние запросы")
                                            .font(.kwDisplay(14, weight: .semibold, style: settings.fontStyle))
                                            .foregroundColor(.secondary)
                                        Spacer()
                                        Button("Очистить") {
                                            Haptics.light()
                                            settings.clearRecentSearches()
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(settings.effectiveAccent(for: colorScheme))
                                    }
                                    .padding(.horizontal, 16)

                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 8) {
                                            ForEach(settings.recentSearches, id: \.self) { term in
                                                HStack(spacing: 6) {
                                                    Button {
                                                        Haptics.light()
                                                        query = term
                                                        Task { await runSearch(term, saveHistory: true) }
                                                    } label: {
                                                        Text(term)
                                                            .font(.caption.weight(.medium))
                                                            .foregroundColor(.primary)
                                                    }
                                                    Button {
                                                        settings.removeRecentSearch(term)
                                                    } label: {
                                                        Image(systemName: "xmark")
                                                            .font(.system(size: 10, weight: .bold))
                                                            .foregroundColor(.secondary)
                                                    }
                                                }
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .liquidGlass(cornerRadius: 99)
                                            }
                                        }
                                        .padding(.horizontal, 16)
                                    }
                                }
                            }
                        }

                        if isLoading {
                            GridSkeletonView()
                        } else if hasSearched && results.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .font(.largeTitle)
                                    .foregroundColor(.secondary.opacity(0.6))
                                Text("По запросу ничего не найдено")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 220)
                        } else if !results.isEmpty {
                            LazyVGrid(columns: columns, spacing: 16) {
                                ForEach(results) { item in
                                    NavigationLink(value: item) {
                                        PosterCardView(item: item, width: nil)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .background(AppTheme.canvas(colorScheme).ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: KinoItem.self) { item in
                DetailView(itemId: item.id, previewItem: item)
            }
            .onAppear {
                let pending = router.pendingSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                if !pending.isEmpty {
                    query = pending
                    router.pendingSearchQuery = ""
                    Task { await runSearch(pending, saveHistory: true) }
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        isFieldFocused = true
                    }
                }
            }
            .onChange(of: query) { newVal in
                debounceTask?.cancel()
                let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    results = []
                    hasSearched = false
                    isLoading = false
                    return
                }
                guard trimmed.count >= 2 else { return }
                debounceTask = Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard !Task.isCancelled else { return }
                    await runSearch(trimmed, saveHistory: false)
                }
            }
            .onChange(of: router.pendingSearchQuery) { newVal in
                let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                query = trimmed
                router.pendingSearchQuery = ""
                Task { await runSearch(trimmed, saveHistory: true) }
            }
        }
    }

    private func close() {
        debounceTask?.cancel()
        isFieldFocused = false
        withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
            router.isSearchExpanded = false
        }
    }

    private func runSearch(_ raw: String, saveHistory: Bool) async {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if saveHistory { settings.addRecentSearch(q) }
        isLoading = true
        hasSearched = true
        do {
            results = try await api.search(query: q, saveHistory: saveHistory)
        } catch {
            if !Task.isCancelled {
                results = []
                router.showToast("Ошибка поиска")
            }
        }
        isLoading = false
    }
}
